# -*- coding: utf-8 -*-
"""干净基线（v5.0.0-Beta8）：split 原样取出，更新启动页、应用名称与 harness。

    python tools/clean_base.py status     # 看 unpacked/splits 里现在是什么
    python tools/clean_base.py extract    # 从基线 apks 原样摊出 5 个 split（含原版 arm.apk）
    python tools/clean_base.py page       # 同步启动页与应用名称到 base.apk（重签）
    python tools/clean_base.py check      # 离线 dry-run：对当前源码跑全部静态校验（不写 split）
    python tools/clean_base.py lua        # 先 check，再把 harness 拼进 arm.apk（重签）

为什么单独一个工具：之前用 build.py 出包，arm.apk 会被「当前源码构建的 harness」
覆盖，于是 beta8 之后加的模组页 / 音频钩子又回来了。这里 arm.apk 的 harness 保持基线
原样，只做受控追加：defaultLua / LAB_PAGE_LUA 两个字面量、GFX 白名单、带
/* GENERATED:… */ 标记的 JS 块；base.apk 仅同步启动页资源和应用显示名。

拼装只有一个纯函数 assemble_harness(base_js, body, page, ...)：不读环境变量、不写文件，
入参相同输出必定相同。check 与 lua 共用它，所以「出包的那份」和「检查的那份」不可能分叉。
页面只经 const LAB_PAGE_LUA 进 VM（由 labUiBoot 作为大厅引导函数参数传入）；
不要再把页面 rawset 进引导体 —— 那是重复内嵌，还会覆盖 adb_dev_page.lua 热更。
"""
import base64
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402  路径只认 tools/paths.py
import game_version
import harness_patches as hp  # noqa: E402  唯一受控的基线 IIFE 局部函数补丁

BASELINE = paths.BASELINE
SPLITS = ('base.apk', 'arm.apk', 'asset.apk', 'en.apk', 'xx.apk')
D = paths.SPLITS
# 同一 chunk 内共享 local，boot_core 必须先声明 Lab。引导体逐段原样拼接。
BOOT_PARTS = tuple(os.path.join(paths.LUA, n) for n in (
    'boot_core.lua', 'boot_gate.lua', 'boot_local.lua', 'boot_equip.lua',
    'boot_page.lua', 'boot_match.lua', 'boot_lobby.lua', 'boot_mw2ui.lua', 'boot_pump.lua'))
PAGE_SRC = paths.PAGE_HTML
PAGE_LUA = paths.PAGE_LUA
PAGE_PARTS = tuple(os.path.join(paths.LUA, n) for n in (
    'part_scroll.lua', 'part_settings.lua', 'part_match.lua',
    'part_br.lua', 'part_lanroom.lua'))


def read_parts(parts):
    """构建、热更和设置白名单都要求清单完整，避免漏掉整页功能。"""
    missing = [p for p in parts if not os.path.isfile(p)]
    if missing:
        die('Lua 源码缺失：' + ', '.join(missing))
    for p in parts:
        with open(p, encoding='utf-8') as f:
            yield p, f.read()


def boot_source():
    if os.path.exists(paths.BODY_LUA):
        die('%s 仍在：引导体已拆成 BOOT_PARTS，请移走旧文件' % paths.BODY_LUA)
    return ''.join(text for _, text in read_parts(BOOT_PARTS))


def page_source():
    parts = read_parts((PAGE_LUA,) + PAGE_PARTS)
    _, src = next(parts)
    k = src.rindex('\nreturn M')
    out = [src[:k]]
    for p, text in parts:
        out.append('\n-- ==================== %s ====================\n' % os.path.basename(p))
        out.append(text)
    out.append('\nreturn M\n')
    return ''.join(out)


PAGE_ENTRY = 'assets/bootstrap/index.html'
# 断网启动的过渡页（splash.html 用 <script src=offline.js> 加载它）。源码 src/web/offline.js。
OFFLINE_ENTRY = 'assets/bootstrap/offline.js'
OFFLINE_SRC = os.path.join(paths.WEB, 'offline.js')
RESOURCES_ENTRY = 'resources.arsc'
BASE_RESOURCES_SHA256 = '9f47737a3bab4a8c921a59a9c7ddc5e2dc098d6f40c9d19fbded1d63d6d5739b'
ARM_ENTRY = 'lib/arm64-v8a/liblab.startup.so'
# 校验/缓存/清单路径。check 只写 CHECK_DIR；lua 才写 unpacked/harness/current.js（外部可能在读）。
CHECK_DIR = paths.CHECK_DIR
CHECK_HARNESS = paths.CHECK_HARNESS
CHECK_MANIFEST = paths.CHECK_MANIFEST
BASE_CACHE = paths.BASE_HARNESS_CACHE
HARNESS_DUMP = paths.HARNESS_SPLICED
HARNESS_MANIFEST = os.path.join(D, '.harness.json')
# 基线 harness 身份（abi/baseline.json 的 apks -> arm.apk -> liblab.startup.so，LAB_VER='d199'）。
# 换基线必须同步这两个值，否则 check 拒绝在未知基线上拼装（宁愿停下，也不要悄悄换个底座）。
BASE_HARNESS_SHA256 = '99c99deb726adf595dc15ac9fca90d96afdb238a5b88dedf05ab0c8d18f6d408'
BASE_HARNESS_BYTES = 336106


def die(m):
    sys.exit('[clean] ' + m)


# ---------------------------------------------------------------------------
# C 源码内联（src/js 里写 C 占位标记，由这里填成 C 正文）。
# C 正文只认 src/native/cmodule/*.c：同一段 C 在 JS 里再存一份，两份必然分叉
# （oldmap 四段就是这么出现「改了 src/js，产物没变」的）。搬家不改行为，所以填回去
# 的文本必须与「C 直接写在 JS 里」逐字节一致：每个文件的容器引号与转义方式都记在
# C_INCLUDES 里，harness 的字节数 / 哈希因此保持不变。
# ---------------------------------------------------------------------------
CMODULE = os.path.join(ROOT, 'src', 'native', 'cmodule')
BS = chr(92)
NL = chr(10)
C_INCLUDE_RE = re.compile('/[*]__C_INCLUDE__:([A-Za-z0-9_.-]+)__[*]/')
# 二进制音频资源（s16 PCM）：构建时 base64 进 JS 字符串，设备上不需要外部文件。
B64_INCLUDE_RE = re.compile('/[*]__B64_INCLUDE__:([A-Za-z0-9_.-]+)__[*]/')
B64_INCLUDES = {
    'kf_mw2023_hit.s16': os.path.join(ROOT, 'src', 'audio', 'kf_mw2023_hit.s16'),
    'kf_mw2023_kill.s16': os.path.join(ROOT, 'src', 'audio', 'kf_mw2023_kill.s16'),
}
# 文件 -> (容器引号, 模式, 去掉文件末尾那一个换行, 允许 ${...} 插值)
#   raw 只留两种历史形态：String.raw 模板（反斜杠本来就是字面量）和 C 里带
#   ${B} / ${refs.length} 的模板（那些是 JS 侧求值的插值，转义掉会改运行行为）。
#   去掉末尾换行只给 br_director.c：它的 C 正文在 JS 里本来就不带结尾换行，
#   文件按「末尾保留一个换行」的约定补了一个，填回去时要去掉。
C_INCLUDES = {
    'alldl.c': ('`', 'raw', False, False),
    'br_director.c': ('`', 'tpl', True, False),
    'gpu_batch.c': ('`', 'raw', False, True),
    'frame_gen.c': ('`', 'raw', False, False),
    'frame_hook.c': ('`', 'raw', False, False),
    'pump_safe.c': ('`', 'raw', False, False),
    'texture_override.c': ('`', 'raw', False, False),
    'scene_gate.c': ('`', 'raw', False, False),
    'pool_fast.c': ('`', 'tpl', False, False),
    'kbm.c': ('"', 'dq', False, False),
    'lan_side_keep.c': ('`', 'raw', False, False),
    'oldmap_install.c': ('`', 'raw', False, False),
    'oldmap_hooks.c': ('`', 'raw', False, True),
    'perf_stats.c': ('`', 'tpl', False, False),
    'offline_start.c': ('`', 'raw', False, False),
    'res_bridge.c': ('`', 'raw', False, False),
    'snd_out.c': ('`', 'raw', False, False),
    'mp_bots.c': ('`', 'raw', False, False),
}


def js_escape(text, quote=chr(39), mode='dq', allow_interp=False):
    # 把 C 文本转成放得进 JS 字符串字面量的内文（不含两端引号）。
    # quote 只认单引号 / 双引号 / 反引号；mode='raw' 原样返回。
    # 默认是单引号字符串的转义：load_c('x.c') 拿到的就是能直接放进 '...' 的文本。
    if mode in ('raw', 'tpl') and quote != '`':
        die('mode=%s 只能配反引号容器（%r）' % (mode, quote))
    if mode == 'raw':
        if '`' in text:
            die('C 文本里有反引号，不能原样放进模板字面量')
        if '${' in text and not allow_interp:
            die('C 文本里有 ${...}：模板字面量会把它当插值求值（确实要插值就在 C_INCLUDES 放开）')
        return text
    if mode == 'tpl':
        return text.replace(BS, BS + BS).replace('`', BS + '`').replace('${', BS + '${')
    if quote not in (chr(39), chr(34)):
        die('未知的 JS 字符串引号: %r' % quote)
    pairs = {BS: BS + BS, quote: BS + quote, NL: BS + 'n', chr(13): BS + 'r',
             chr(9): BS + 't', chr(0x2028): BS + 'u2028', chr(0x2029): BS + 'u2029'}
    out = []
    for ch in text:
        if ch in pairs:
            out.append(pairs[ch])
        elif ord(ch) < 0x20 or ord(ch) == 0x7f:
            out.append(BS + 'x%02x' % ord(ch))
        else:
            out.append(ch)
    return ''.join(out)


def load_c(name, quote=chr(39), mode='dq', strip_eof_newline=False, allow_interp=False):
    # 读 src/native/cmodule/<name>，返回能放进 JS 字面量的转义文本；找不到就 die。
    path = os.path.join(CMODULE, name)
    if not os.path.exists(path):
        die('缺 C 源文件: src/native/cmodule/%s（src/js 里的 __C_INCLUDE__:%s 标记必须有它）'
            % (name, name))
    with open(path, encoding='utf-8', newline='') as f:
        text = f.read()
    if chr(13) in text:
        die('src/native/cmodule/%s 不是 LF 换行（C 源统一 UTF-8 + LF）' % name)
    if not text.strip():
        die('src/native/cmodule/%s 是空的' % name)
    if strip_eof_newline and text.endswith(NL):
        text = text[:-1]
    return js_escape(text, quote=quote, mode=mode, allow_interp=allow_interp)


def expand_c_includes(text):
    # 把 C 占位标记换成对应 .c 的转义文本（幂等：替换后不再有标记）。
    def sub(m):
        name = m.group(1)
        if name not in C_INCLUDES:
            die('未登记的 C 源: %s（在 clean_base.C_INCLUDES 里写清容器引号与转义方式）' % name)
        quote, mode, strip_eof_newline, allow_interp = C_INCLUDES[name]
        if text[m.start() - 1:m.start()] != quote or text[m.end():m.end() + 1] != quote:
            die('%s 的占位标记必须整个包在 %s...%s 里' % (name, quote, quote))
        return load_c(name, quote=quote, mode=mode,
                      strip_eof_newline=strip_eof_newline, allow_interp=allow_interp)
    return C_INCLUDE_RE.sub(sub, text)


def expand_b64_includes(text):
    # 把二进制音频占位标记换成 base64 文本；设备端 JS 解码，不再读 /sdcard。
    def sub(m):
        name = m.group(1)
        if name not in B64_INCLUDES:
            die('未登记的音频源: %s' % name)
        if text[m.start() - 1:m.start()] != chr(39) or text[m.end():m.end() + 1] != chr(39):
            die('%s 的占位标记必须包在单引号里' % name)
        with open(B64_INCLUDES[name], 'rb') as f:
            return base64.b64encode(f.read()).decode('ascii')
    return B64_INCLUDE_RE.sub(sub, text)


def js_src(*parts):
    # 读 src/js 里的块，并把里面的 C 占位标记填好（所有块都走这里）。
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return expand_b64_includes(expand_c_includes(f.read()))


def baseline():
    p = json.load(open(BASELINE, encoding='utf-8')).get('apks', '')
    if not p or not os.path.exists(p):
        die('基线包不存在: %s（改 %s）' % (p, BASELINE))
    return p


def cmd_status():
    p = baseline()
    print('[clean] 基线: %s' % p)
    for n in SPLITS:
        f = os.path.join(D, n)
        if not os.path.exists(f):
            print('  %-10s 缺失' % n)
            continue
        with zipfile.ZipFile(f) as z:
            extra = ''
            if n == 'arm.apk' and ARM_ENTRY in z.namelist():
                d = z.read(ARM_ENTRY)
                extra = '  harness=%s' % format(len(d), ',')
            if n == 'base.apk' and PAGE_ENTRY in z.namelist():
                extra = '  page=%s' % format(len(z.read(PAGE_ENTRY)), ',')
        print('  %-10s %s%s' % (n, format(os.path.getsize(f), ','), extra))


def cmd_extract():
    p = baseline()
    os.makedirs(D, exist_ok=True)
    tmp = os.path.join(paths.TMP, 'clean_splits')
    os.makedirs(tmp, exist_ok=True)
    with zipfile.ZipFile(p) as z:
        names = set(z.namelist())
        lost = [n for n in SPLITS if n not in names]
        if lost:
            die('基线缺少 split: ' + ', '.join(lost))
        for n in SPLITS:
            dst = os.path.join(D, n)
            with z.open(n) as s, open(dst + '.tmp', 'wb') as o:
                while True:
                    b = s.read(1 << 22)
                    if not b:
                        break
                    o.write(b)
            os.replace(dst + '.tmp', dst)
            print('  = %-10s %s' % (n, format(os.path.getsize(dst), ',')))
    open(os.path.join(D, '.base'), 'w', encoding='utf-8').write(os.path.abspath(p) + '\n')
    shutil_rm(tmp)
    print('[clean] split 就绪（arm.apk 为基线原版 harness）')


def shutil_rm(p):
    import shutil
    shutil.rmtree(p, ignore_errors=True)


def rename_base_label(resources):
    # aapt: base.apk 的 application/MainActivity 都引用 string/app_name (0x7f0e001c)。
    # 基线资源池的 0x109 项从 0x1493 开始。保留槽位长度，后续字符串索引不变。
    offset = 0x1493
    old_label = b'\x0c\x0cWZM3.10 Next\0'
    new_label = b'\x08\x08WZM Next\0'.ljust(len(old_label), b'\0')
    end = offset + len(old_label)
    if resources[offset:end] not in (old_label, new_label):
        die('base.apk 的 app_name 不符合基线')
    before, after = resources[:offset], resources[end:]
    if hashlib.sha256(before + old_label + after).hexdigest() != BASE_RESOURCES_SHA256:
        die('base.apk 的 resources.arsc 不符合基线')
    return before + new_label + after


def cmd_page():
    import repack_harness as rh
    if not os.path.exists(PAGE_SRC):
        die('缺 %s' % PAGE_SRC)
    with open(PAGE_SRC, 'rb') as source:
        html = game_version.render(source.read())
    # 断网启动的过渡页（splash.html 里 <script src=offline.js>）：原 d23 版本会在离线时
    # 1.4 s 提前发 passPreloginFence，正好是我们自己 index.html 文档里禁止的那件事
    # （提前放行 -> 引擎转去自己的更新检查 -> 卡在「正在连接更新服务器」）。
    # 这里连同 base.apk 一起替换；src/web/offline.js 是唯一来源。
    offline = open(OFFLINE_SRC, 'rb').read()
    patches = {PAGE_ENTRY: html, OFFLINE_ENTRY: offline}
    baseline()
    base = os.path.join(D, 'base.apk')
    if not os.path.exists(base):
        die('先 extract')
    os.makedirs(paths.TMP, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=paths.TMP, prefix='base-') as tmp:
        unsigned = os.path.join(tmp, 'base-unsigned.apk')
        signed = os.path.join(tmp, 'base.apk')
        with zipfile.ZipFile(base) as src:
            patches[RESOURCES_ENTRY] = rename_base_label(src.read(RESOURCES_ENTRY))
            changed = [name for name, data in patches.items() if src.read(name) != data]
            if not changed:
                print('[clean] base.apk 已同步启动页与应用名称')
                return
            with zipfile.ZipFile(unsigned, 'w') as zo:
                for info in src.infolist():
                    if info.filename.startswith('META-INF/'):
                        continue
                    data = patches[info.filename] if info.filename in patches else src.read(info.filename)
                    # Android 11+ 要求 resources.arsc 不压缩且 4 字节对齐。
                    if info.compress_type == zipfile.ZIP_STORED:
                        zi = rh.aligned_info(zo, info.filename, info.date_time, rh.ALIGN_REST)
                    else:
                        zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                        zi.compress_type = info.compress_type
                    zi.external_attr = info.external_attr
                    zo.writestr(zi, data)
        rh.sign(unsigned, signed, True)
        os.replace(signed, base)
    print('[clean] base.apk 已同步 ' + ', '.join(changed))


def js_string_end(src, start):
    """start 指向开头的双引号，返回结尾双引号的下一位置（跳过转义）。"""
    p = start + 1
    n = len(src)
    while p < n:
        c = src[p]
        if c == '\\':
            p += 2
            continue
        if c == '"':
            return p + 1
        p += 1
    die('harness 里的 Lua 字面量没有结束引号')


def splice(src, decl, lua_text):
    """把 harness 里 const <decl>="..." 的字符串换成 lua_text（JSON 转义，和原文同构）。"""
    i = src.find('const ' + decl + '=')
    if i < 0:
        die('harness 里找不到 const ' + decl + '=')
    q = src.find('"', i + len(decl) + 6)
    if q < 0:
        die('const ' + decl + ' 后面不是字符串')
    end = js_string_end(src, q)
    lit = json.dumps(lua_text, ensure_ascii=False)
    return src[:q] + lit + src[end:]


GFX_MARK = 'smooth:[0,1],uiScale:[0.5,1]'


def gfx_extra():
    """设置页要存的键 -> 加进桥的 GFX 白名单（只收数值；字符串档页里另存 i_<key> 序号）。"""
    import re
    # pcMenu：大厅风格（1=PC / 0=手机）。它由 markGfx 写、不是设置页的一行，扫 key= 扫不到，
    # 不在这里显式列出的话会被桥的白名单丢掉，重启就回手机版。
    # ui_scale_pct：自定义界面缩放的百分比真源。baseline 的 uiScale 白名单是 [0.5,1]，
    # 100% 以上会被 normGfx 丢掉；这里加一个整数键，页面写它、pageScale 优先读它。
    # map_detail_dl：启动页资源页的高清资源串流开关。它不是引擎 dvar，只作为普通
    # 数值存档留在 local-settings.json 的 gfx 下，Lua 启动时据此决定 Prefetch 开/停。
    keys = ['pcMenu', 'ui_scale_pct', 'map_detail_dl', 'team_side']
    for _, text in read_parts(PAGE_PARTS):
        keys += re.findall(r"key = '([a-z_]+)'", text)
    if not keys:
        return ''
    out = []
    for k in keys:
        out.append('%s:[-1,1000]' % k)
        out.append('i_%s:[-1,64]' % k)
    return ',' + ','.join(out)


def splice_gfx(js, extra):
    """把白名单拼上我们新增的键（extra 由调用方传入，本函数不读盘）。找不到就报错。"""
    i = js.find(GFX_MARK)
    if i < 0:
        die('harness 里找不到 GFX 白名单（smooth/uiScale）')
    if extra and extra in js:
        return js          # 已经拼过：重跑必须幂等
    j = i + len(GFX_MARK)
    return js[:j] + extra + js[j:]


# ---------------------------------------------------------------------------
# JS 拼接点（受控）。arm.apk 里的 liblab.startup.so 其实是一份 JS 文本；这里往它
# 中间插一段带 /* GENERATED:<name>:begin */ … /* GENERATED:<name>:end */ 标记的 JS，
# 给后面的 C 线（地图安装、CModule 之类）用。规矩只有三条：
#   1) 只插在写死的锚点行之后：锚点找不到或不唯一 -> 报错，不猜位置；
#   2) 标记之间已经是同一份内容 -> 原样返回（arm.apk 是就地改的，重跑必须幂等）；
#   3) 标记之间是别的内容 -> 报错。绝不静默叠加：叠加会让同一段分支跑两遍，
#      而且 harness 会一轮比一轮大，最后没人知道哪份在生效。
# 注意（docs/PITFALLS.md #1）：status / result 只存在于 labPumpAt 里，插到脚本顶层
# 会 ReferenceError。所以锚点必须选在泵的消息分派里，不要在文件末尾加。
# ---------------------------------------------------------------------------
JS_ANCHOR_SETTINGS = ("if(status===0&&result.startsWith('settings-save:'))"
                      "{globalThis.labSaveSettings(result.slice(14));result='settings-save-committed';}")
# labgpu 必须在脚本求值时就跑（引擎建 Vulkan device 早于第一次泵，真机实测泵里装已经太晚：
# mdi='device not seen'、wrapped=0）。这个块不用 status/result，所以可以挂在顶层这行后面。
JS_ANCHOR_BOOT = "log('script-start',{log:'v3'});"
# 第一段 JS 只做一件事：Lua 侧通过现有消息通道（泵的返回值 'labjs:<文本>'）发来的
# 字符串，追加写进 /sdcard/Android/media/com.activision.callofduty.wzm310x/labjs.txt。
# 分派照抄上一行 settings-save；落盘也照它：泵里只进内存缓冲，200 ms 内多拍合并成
# 一次 open('a')+write —— 泵跑在引擎线程上，绝不在泵里直接做 /sdcard（FUSE）写。
# 这四段旧的 JS 字面量已删（约 799 行）：它们在第 1077-1080 行被 _oldmap_segment() 从
# src/js/oldmap_install.js 的分段完整覆盖，留着就是同一份代码两份来源。
# 真正的 JS 内容只认 src/js/*.js。
def js_mark(name):
    return '/* GENERATED:%s:begin */' % name, '/* GENERATED:%s:end */' % name


# 唯一的原生修复块（labfix）：把「结束对局」那条直接 exit(0) 的调用点改 NOP。
# 证据（crash-analysis.md 第一节，static + runtime 已验证）：本地/SystemLink 模式下引擎的
# 结束对局没有「回大厅」这一步，libgame+0x3b54ee8 置 w0=1 后 bl 0x3b536a8 → exit@plt，
# 表现就是「退局回大厅闪退」（ApplicationExitInfo reason=1 EXIT_SELF，不是崩溃）。
# 只改这一个调用点；指令字不符就不动（防的是引擎更新后改错位置，不是兜底）。
JS_LEAVEFIX = r'''
    /* labfix：结束对局后不要 exit(0)，让引擎走正常的回大厅路径。 */
    if(!globalThis.labLeaveFix){
     globalThis.labLeaveFix=(function(){
      const site=Process.getModuleByName('libgame.so').base.add(0x3b54ef0);
      const w=site.readU32();
      if(w!==0x97fff9ee){log('leave-call-skip',{w:'0x'+w.toString(16)});return 'skip';}
      Memory.patchCode(site,4,function(c){c.writeU32(0xd503201f);});
      log('leave-call-nop',{});
      return 'ok';
     })();
    }
'''


# 战区进场脚本 dvar 的离线注册（老外 bundle_js:807-871 的最小移植，源码见 src/js/br_infil.js）。
# 引导体里 br_infils_common.gsc 读 #x2f5821f46995d1e2 挑进场场景；离线时这个 dvar 不在注册表里，
# Lua 的 Dvar.set 只能写已注册的名字，所以节点必须在这里造。默认 labBrInfilOn=false：一行都不执行。
# 经典地图四段以 src/js/oldmap_install.js 为准：那里是我们的镜像层（gh-proxy）+ 计划缓冲修复，
# 内联字面量是历史对照。以前两份并存导致「改了 src/js 但产物没变」，这里直接切到文件版。
def _oldmap_segment(name):
    src = js_src('src', 'js', 'oldmap_install.js')
    mark = '/*__SEG__:%s__*/' % name
    i = src.find(mark)
    if i < 0:
        die('oldmap 段缺失: ' + name)
    j = src.find('/*__SEG__:', i + len(mark))
    return src[i + len(mark): (j if j >= 0 else len(src))].lstrip('\n')


JS_LABJS = _oldmap_segment('JS_LABJS')
JS_OLDPMAPS = _oldmap_segment('JS_OLDPMAPS')
JS_OLDMAP_PATCH = _oldmap_segment('JS_OLDMAP_PATCH')
def _map_installer():
    src = _oldmap_segment('JS_OLDMAP_INSTALL')
    marker = '/*__MAPS2__*/[]'
    if src.count(marker) != 1:
        die('地图扩展清单锚点不唯一')
    with open(os.path.join(paths.OPENWZM, 'maps', 'oldmaps.json'), encoding='utf-8') as f:
        extra = json.load(f)['maps2']
    return src.replace(marker, json.dumps(extra, separators=(',', ':')))


JS_OLDMAP_INSTALL = _map_installer()

# 启动页资源页（v6.0.0-Beta8）：wzm 桥、地图/内容状态、ALL GAME CONTENT。
# 它们依赖 labOmInstall 的 libcurl / 经典地图状态，所以只在 oldmap 这一组里拼；
# 默认拼装（旧图关）不改变任何既有字节。
JS_RESBRIDGE = js_src('src', 'js', 'resource_manager.js')
JS_RESAD = js_src('src', 'js', 'resource_alldl.js')
JS_RESPUMP = js_src('src', 'js', 'resource_pump.js')
# The frame listener needs the bridge functions and MEDIA to be initialized.
JS_PUMPSAFE = '\n'.join(js_src('src', 'js', name) for name in
                        ('texture_override.js', 'ui_boot.js', 'pump_safe.js'))
JS_ANCHOR_PUMPSAFE = "try{globalThis.labStateWrite('js-start');}catch(_){}"

JS_BRINFIL = js_src('src', 'js', 'br_infil.js')

# 帧率上限块（labfps）：老外 wzm_android.js:1615-1665 的运行期移植，源码见 src/js/fps_cap.js。
# 默认启用；装载失败只 log 不重试。frame_gen 本轮只读（暴露 labFrameGenOn），插帧另立任务。
JS_FPS = js_src('src', 'js', 'fps_cap.js')
JS_GFX = js_src('src', 'js', 'settings_runtime.js')

# 键鼠块（labkbm）：otherwzm build 202612132246 的 [kbm] 段离线移植，源码见 src/js/kbm.js。
# 默认关闭（运行时 globalThis.labKbm.boot() 才 attach），所以无条件拼进 harness；加载只定义 labKbm。
JS_KBM = js_src('src', 'js', 'kbm.js')

# 帧时间遥测 + 可选 ADPF（labperf）：默认关闭，源码见 src/js/perf_stats.js 与 src/native/cmodule/perf_stats.c。
# 装载只定义 globalThis.labPerf；labPerf.boot({enable:true, adpf:true}) 才挂 present hook。
JS_PERF = js_src('src', 'js', 'perf_stats.js')

# Vulkan 绘制合并 / breadcrumb 丢弃 / 半速计算（labgpu）：上游 build 202612132246「gpubatch」的移植，
# 源码见 src/js/gpu_batch.js。默认开（gpu_batch/gpu_crumbs/gpu_halfrate 都读 labGpu.json），
# 合并只在 vkCreateDevice 确认支持 multiDrawIndirect 后才生效；class 2 半速默认永久关闭。
JS_GPU = js_src('src', 'js', 'gpu_batch.js') + '\n' + js_src('src', 'js', 'gpu_driver.js')
# 帧生成交换链探针（labfg）：默认关闭，只收集呈现/交换链计数；真正的 GPU 插帧尚不在本版。
JS_FRAMEGEN = js_src('src', 'js', 'frame_gen.js')

# 局内跳过字体预缓存（labglyph）：WZM-RC52 rt.c 同偏移结论的移植，源码见 src/js/glyph_skip.js。
JS_GLYPH = js_src('src', 'js', 'glyph_skip.js')

# 上游 202612251347 已真机修复的引擎崩溃点：逐字节守卫，只装匹配的本机 libgame。
JS_ENGINE = js_src('src', 'js', 'engine_fixes.js')

# 字符串池位图分配器（labpool）：上游「pool」的移植，源码见 src/js/pool_fast.js。
# 只换查找方式（线性首次适配 -> 位图），Config/lengths/external text 与基线逐字段一致。
JS_POOL = js_src('src', 'js', 'pool_fast.js')

# 线程优化块（labthr）：设置页「高级 > 线程优化」的真实落点，源码见 src/js/threads.js。
# 必须在脚本顶层装载：补 Frida 缺失的 File.rename（基线写 config.json 的线程开关要用它），
# 再定义 globalThis.labThreads；它在 JS 定时器线程按 config.sched 启动，扫描游戏线程优先级。
# 后台线程下沉仍归基线 labGuard.place()（config.sched），本块不重复做。
JS_THREADS = js_src('src', 'js', 'threads.js')

# 局域网主机/加入的 party 修复（lablanfix）：完整版检查、成员移除越界、xuid 空闲链表。
# 老外 build 202612150935 js:2943-3032 的移植，源码 src/js/lan_fix.js；挂在顶层，
# 必须早于基线的 labLan 搜索/加入（基线的 0x145d304 字节 patch 会在本块之后读到 hook 而跳过）。
JS_LANFIX = js_src('src', 'js', 'lan_fix.js')

# 固定人机（labfixedbots）：多人对局时把 bot usercmd 的 buttons/前后/侧移清零。
JS_FIXEDBOTS = js_src('src', 'js', 'fixed_bots.js')

# 多人人机伤害 2x（labbotdmg）：0x40a4a90 的 onEnter 改 x5；只对 1..63 打本地玩家生效。
JS_BOTDAMAGE = js_src('src', 'js', 'bot_damage.js')

# MW2023 命中/击杀音替换（labsndrep）：AAudio 独立输出 + 0x250b2f0 单点屏蔽；PCM 内联。
JS_SNDREPLACE = js_src('src', 'js', 'snd_replace.js')

# 玩家名写进引擎（labname）：otherwzm 202612150935 [name] 的 0x143e508 注册钩子 +
# 0x531819 显示名格式。源码 src/js/player_name.js；挂在顶层，必须早于引擎注册玩家名 dvar。
JS_PLAYERNAME = js_src('src', 'js', 'player_name.js')

# 离线启动（laboffline）：otherwzm 202612150935 的 [netretry] / [bdlan] / [cdnioff]。
# 无网络或外网不可达时走缓存的 CDNi 文件，并在在线启动后缓存它们。源码 src/js/offline_start.js；
# 必须在脚本顶层装载，早于 bdNet 的第一次启动。
JS_OFFLINE = js_src('src', 'js', 'offline_start.js')

# fatal 文本捕获（labfatal）：libgame+0x25f6794 是致命错误路径里"写错误日志"的那次 bl，
# 0x25f6798/0x25f67a0 随后故意写 0x13 制造 SIGSEGV。只读该调用的目标缓冲（obj+0x2f4，0x384 B），
# 把文本写进基线异常处理器已经在读的内存槽（labLastResult / labRing），由 200 ms 的 labLogFlush
# 落进 files/crash-last.json。源码 src/js/fatal_log.js；不改控制流、不做文件 I/O、不打日志洪泛。
JS_FATAL = js_src('src', 'js', 'fatal_log.js')

# scene gate（labscenegate，P0-3）：0x134febc 的 baseline JS onEnter/onLeave 换成唯一 CModule。
# 挂在 boot 锚点，setTimeout(0) 等 baseline 定义 globalThis.lab310SceneGate 后再先 attach C、再 detach 旧 JS。
JS_SCENEGATE = js_src('src', 'js', 'scene_gate.js')

# 战区导演（labbrdir）：src/js/br_director.js 全文 + 接线壳，来源见 docs/reverse/BR-DIRECTOR-INTEGRATION.md。
# 默认拼进 harness（运行时开关 globalThis.labBrDirOn，===false 才不跑）；构建期彻底不拼：LAB_NOBRD=1。
# 挂点 0x40789c0 上的网格投放 hook 在模板 2270-2345；这里按老外的顺序「先 attach 导演、再 detach 网格」
# （wzm_android.js:3668-3669：attach 抛错时网格还在）。
JS_BRD = js_src('src', 'js', 'br_director.js')

# 锚点必须在起图那一行之后：本块要用它刚写好的 lab310MatchMap 和刚 reset 过的 lab310FixedSquads.cfg。
JS_ANCHOR_MATCH = "globalThis.lab310CreateMatch();}"

JS_BRD_HEAD = r'''    /* labbrdir（受控 JS 拼接点；tools/clean_base.py 的 splice_js 生成，别手改，重复运行不会重复插）。
       战区导演接线：下面内联 src/js/br_director.js 全文（顶层只产生 globalThis.labBrDirector，只求值一次）。
       起图那一拍（本地图为 local-create-match-lobby，本行之上刚跑完 lab310CreateMatch -> lab310FixedSquads.reset；
       LAN 主机为 local-play:lan-lobby-start:<人数>:<地图>:<小队>:<难度>:<目标人数>，沿用 party 并在本块 reset 固定小队）
       做三件事：init（config 用基线 lab310FixedSquads.cfg —— C 落地时写 config[16+id*8]=3，基线的首发枪
       hook 读这一行）-> 在 0x40789c0 上先 attach 导演的 brd_on_enter -> 再 detach 网格投放 hook。
        之后每拍：起图那拍 match(diff)，tick() 按 250 ms 节流（Lua 的 os.time 只有 1 s，不能做节流；
        200 -> 250 ms 是把主线程的导演/事件格式化开销再降 20%，安全圈计时误差仍在 250 ms 内）。
        关：globalThis.labBrDirOff()（拆导演、网格按 cfg[0] 挂回、stop()）。humanbots 默认开（上游默认
        配置：tactical sprint / ADS / 左右拉枪 / 不停火；0x21efd58 是每 bot 每帧的命令构造器，ABI 里已
        static 固定首字 0xd105c3ff）；drops 仍关（掉落表内容未验，见 BR-C-OFFSETS.md）。 */
    if(globalThis.labBrDirOn!==false){
     try{
      const labBrLan=(status===0&&result.indexOf('local-play:lan-lobby-start:')===0);
      const labBrLanParts=labBrLan?String(result).split(':'):null;
      const labBrLanBr=!!(labBrLanParts&&labBrLanParts.length>=7&&(labBrLanParts[3]==='mp_mgl_escape4'||labBrLanParts[3]==='mp_mgl_verdansk'));
      if(labBrLanBr){
       globalThis.lab310MatchMap=labBrLanParts[3];globalThis.lab310SquadSize=Number(labBrLanParts[4]);globalThis.lab310PlayerCount=Number(labBrLanParts[6])||0;
       /* LAN 主机不重建 party，但战区导演仍要按本局地图/真实小队/目标人数重置固定小队表。 */
       const labBrLanFs=globalThis.lab310FixedSquads;
       if(labBrLanFs&&typeof labBrLanFs.reset==='function')labBrLanFs.reset(globalThis.lab310MatchMap,globalThis.lab310SquadSize||2,globalThis.lab310PlayerCount);
      }
      const labBrBeat=(status===0&&result.indexOf('local-create-match-lobby:')===0)||labBrLanBr;
      const labBrBrMap=(globalThis.lab310MatchMap==='mp_mgl_escape4'||globalThis.lab310MatchMap==='mp_mgl_verdansk');
      if(labBrBeat&&labBrBrMap&&!globalThis.labBrDirCtl&&!globalThis.labBrDirPending){
       const labBrFs=globalThis.lab310FixedSquads;
       if(!labBrFs||!labBrFs.cfg||!labBrFs.cm){
        if(!globalThis.labBrDirNoGrid){globalThis.labBrDirNoGrid=true;log('br-director',{error:'no-grid-placement'});}
       }else{
        if(!globalThis.labBrDirector){
         /* ---- src/js/br_director.js 全文 ---- */
'''

JS_BRD_TAIL = r'''
        }
        /* CModule compilation and Interceptor.attach pause other threads. The pump runs on the
           engine's Lua thread; compiling/attaching here can deadlock map start. Only snapshot the
           intent now; build and hook on the JS timer thread, while the grid hook stays live. */
        globalThis.labBrDirPending=true;
        const labBrInitDiff=Number(String(result).split(':')[5]);
        setTimeout(function(){
         globalThis.labBrDirPending=false;
         if(globalThis.labBrDirOn===false||globalThis.labBrDirCtl)return;
         const labBrD=globalThis.labBrDirector;
         if(!labBrD){globalThis.labBrDirErr='no-director';globalThis.labBrDirOn=false;return;}
         try{
          const labBrR=labBrD.init({configPtr:labBrFs.cfg,humanbots:true,drops:false,
                                    log:function(o){log('br-director',o);}});
          log('br-director',{init:labBrR.ok,why:labBrR.why,stateSize:labBrR.stateSize||0});
          if(!labBrR.ok){globalThis.labBrDirErr=String(labBrR.why||'init');globalThis.labBrDirOn=false;return;}
          const labBrBase=Process.findModuleByName('libgame.so').base;
          const labBrCtl={cfg:labBrFs.cfg,hook:null,tickAt:0,diff:isFinite(labBrInitDiff)?labBrInitDiff:0,matches:0,errs:0};
          /* 先 attach 新的：这一句抛错时旧的网格 hook 仍然挂着（老外 3668-3669 的顺序） */
          labBrCtl.hook=Interceptor.attach(labBrBase.add(0x40789c0),{onEnter:labBrD.frameHandler()});
          if(labBrFs.hook){try{labBrFs.hook.detach();}catch(e){log('br-director',{detach:String(e).slice(0,80)});}labBrFs.hook=null;}
          globalThis.labBrDirCtl=labBrCtl;
          globalThis.labBrDirOff=function(){
           try{
            const C=globalThis.labBrDirCtl;
            if(C&&C.hook){try{C.hook.detach();}catch(e){}C.hook=null;}
            const F=globalThis.lab310FixedSquads;
            if(F&&F.cm&&F.cfg&&F.cfg.readU32()===1&&!F.hook)
             F.hook=Interceptor.attach(Process.findModuleByName('libgame.so').base.add(0x40789c0),{onEnter:F.cm.on_enter});
            if(globalThis.labBrDirector&&typeof globalThis.labBrDirector.stop==='function')globalThis.labBrDirector.stop();
            globalThis.labBrDirCtl=null;globalThis.labBrDirOn=false;
            log('br-director',{msg:'off',grid:!!(F&&F.hook)});
           }catch(e){globalThis.labBrDirOn=false;log('br-director',{off:String(e).slice(0,120)});}
          };
          labBrCtl.matches=1;
          const labBrM=labBrD.match(labBrCtl.diff);
          log('br-director',{match:labBrM.ok,diff:labBrCtl.diff,elite:labBrCtl.diff>=4,cfg0:labBrCtl.cfg.readU32(),players:globalThis.lab310PlayerCount,map:globalThis.lab310MatchMap});
          log('br-director',{msg:'director on, grid placement off'});
         }catch(e){
          globalThis.labBrDirErr=String(e).slice(0,120);globalThis.labBrDirOn=false;
          try{if(labBrD&&typeof labBrD.stop==='function')labBrD.stop();}catch(_){}
          log('br-director',{error:globalThis.labBrDirErr});
         }
        },0);
       }
      }
      const labBrCt=globalThis.labBrDirCtl;
      if(labBrCt){
       if(labBrBeat){
        const labBrDiff=Number(String(result).split(':')[5]);
        labBrCt.matches++;labBrCt.diff=isFinite(labBrDiff)?labBrDiff:0;
        const labBrM=globalThis.labBrDirector.match(labBrCt.diff);
        log('br-director',{match:labBrM.ok,diff:labBrCt.diff,elite:labBrCt.diff>=4,cfg0:labBrCt.cfg.readU32(),players:globalThis.lab310PlayerCount,map:globalThis.lab310MatchMap});
       }
       const labBrNow=Date.now();
        if(labBrNow-labBrCt.tickAt>=250){
        labBrCt.tickAt=labBrNow;
        try{globalThis.labBrDirector.tick();}catch(e){if(labBrCt.errs++<5)log('br-director',{tick:String(e).slice(0,120)});}
       }
       /* 模板重推会重建 lab310FixedSquads.cfg（旧数组没人再用）：只 log + 关闭，不试图修 */
       const labBrFs2=globalThis.lab310FixedSquads;
       if(!labBrFs2||labBrFs2.cfg!==labBrCt.cfg){log('br-director',{error:'cfg-aliased'});globalThis.labBrDirOff();}
      }
     }catch(e){globalThis.labBrDirOn=false;log('br-director',{error:String(e).slice(0,160)});}
    }
'''

JS_BRD_BODY = JS_BRD_HEAD + JS_BRD + JS_BRD_TAIL

# 设置提交只解析一次，分发给画质和帧率模块；不读盘、不改 result。
JS_ANCHOR_EQUIP = ("if(status===0&&result.startsWith('equipment-save:'))"
                   "result=globalThis.labSaveEquipment(result.slice(15));")
JS_FPS_GET = r'''
    if(status===0&&(result.startsWith('local-play:')||result.startsWith('boot-ok:')))labUiBoot.matchEvent(result);
    /* settings-save 的 gfx 统一分发；持久化仍由紧随其后的 labSaveSettings 负责。 */
    if(status===0&&result.startsWith('settings-save:')){
     try{
      var labFpsGfx=JSON.parse(result.slice(14)).gfx;
       if(labFpsGfx){
        if(globalThis.labGfx)globalThis.labGfx.apply(labFpsGfx);
        if(globalThis.labFps&&globalThis.labFps.apply)globalThis.labFps.apply(labFpsGfx);
       else globalThis.labFpsPendingGfx=labFpsGfx;
      }
     }catch(e){log('wzm-fps',{getterError:String(e).slice(0,80)});}
    }
'''


# 临时诊断块（labprobe）：把泵分派里看到的每一条 Lua 返回值写进 media/labput.txt。
# 目的只有一个：确认「分派到底有没有在跑」「Lua 每拍到底返回了什么」。
# 确认完就删，不进正式包。
JS_PROBE = r'''
    /* labprobe（临时）：记录泵分派次数与 Lua 返回值原文。 */
    try{
     if(!globalThis.labProbe)globalThis.labProbe={n:0,buf:'',t:0,last:'',started:0};
     const P=globalThis.labProbe;
     if(!P.started){P.started=Date.now();P.buf+='START '+P.started+'\n';}
     P.n++;
     const s=(typeof result==='string')?result:('[non-string]'+Object.prototype.toString.call(result));
     if(s!==P.last||P.n%100===0){P.last=s;P.buf+=(Date.now()-P.started)+'ms #'+P.n+' '+String(s).slice(0,180)+'\n';}
     if(!P.t)P.t=setTimeout(function(){
      P.t=0;
      if(!P.buf)return;
      const b=P.buf;P.buf='';
      try{const f=new File('/sdcard/Android/media/com.activision.callofduty.wzm310x/labpump.txt','a');f.write(b);f.close();}catch(e){}
     },500);
    }catch(e){}
'''


# labfix 块内容哈希（begin 标记 + 正文 + end 标记，与 splice_js_block 的产物逐字节一致）。
# check 会核这个值：labfix 是设备上已验证的退局 NOP，改它必须同步改这里并写进 docs/BUILD-CLEAN.md。
LABFIX_SHA256 = '3c574e96f6f035d2b235e456ef69a9354051be323581ebd1f5181dbccfa60896'


def splice_js_block(js, name, anchor, body):
    """在 anchor 那一行之后插入带标记的 body，返回 (新文本, 是否新插入)。"""
    begin, end = js_mark(name)
    i, j = js.find(begin), js.find(end)
    if i >= 0 or j >= 0:
        if i < 0 or j < 0 or j < i:
            die('harness 里 %s 标记不成对（begin=%d, end=%d）' % (name, i, j))
        if js[i:j + len(end)] != begin + body + end:
            die('harness 里已有不同内容的 %s 标记块 —— 拒绝叠加（先查清是谁写的）' % name)
        return js, False
    k = js.find(anchor)
    if k < 0:
        die('harness 里找不到 JS 拼接锚点: %s' % anchor[:80])
    if js.find(anchor, k + 1) >= 0:
        die('JS 拼接锚点不唯一: %s' % anchor[:80])
    nl = js.find('\n', k + len(anchor))
    if nl < 0:
        die('JS 拼接锚点所在行没有换行')
    at = nl + 1
    return js[:at] + begin + body + end + '\n' + js[at:], True


def splice_js(js, with_js=True, probe=False, oldmap=False, brd=True):
    """纯函数：往泵的消息分派里插带标记的 JS 块。开关由调用方给，不读环境变量。

    各模块从 src/js 读取；labfpsget 是设置提交的唯一解析/分发点。
    """
    made = {}
    if not with_js:
        return js, made
    js, made['labfix'] = splice_js_block(js, 'labfix', JS_ANCHOR_SETTINGS, JS_LEAVEFIX)
    js, made['labinfil'] = splice_js_block(js, 'labinfil', JS_ANCHOR_SETTINGS, JS_BRINFIL)
    js, made['labfps'] = splice_js_block(js, 'labfps', JS_ANCHOR_SETTINGS, JS_FPS)
    js, made['labfpsget'] = splice_js_block(js, 'labfpsget', JS_ANCHOR_EQUIP, JS_FPS_GET)
    js, made['labgfx'] = splice_js_block(js, 'labgfx', JS_ANCHOR_EQUIP, JS_GFX)
    js, made['labkbm'] = splice_js_block(js, 'labkbm', JS_ANCHOR_SETTINGS, JS_KBM)
    js, made['labthr'] = splice_js_block(js, 'labthr', JS_ANCHOR_BOOT, JS_THREADS)
    js, made['lablanfix'] = splice_js_block(js, 'lablanfix', JS_ANCHOR_BOOT, JS_LANFIX)
    js, made['labfixedbots'] = splice_js_block(js, 'labfixedbots', JS_ANCHOR_BOOT, JS_FIXEDBOTS)
    js, made['labbotdmg'] = splice_js_block(js, 'labbotdmg', JS_ANCHOR_BOOT, JS_BOTDAMAGE)
    js, made['labperf'] = splice_js_block(js, 'labperf', JS_ANCHOR_SETTINGS, JS_PERF)
    js, made['labgpu'] = splice_js_block(js, 'labgpu', JS_ANCHOR_BOOT, JS_GPU)
    # The normalized save exists before Vulkan install; the first UI pump is too late.
    js, made['labbrrequest'] = splice_js_block(js, 'labbrrequest', 'const cur=s;',
        'globalThis.labVerdanskRequested=[48,64,96].includes(s.counts.mp_mgl_verdansk);')
    js, made['labbrcapacity'] = splice_js_block(js, 'labbrcapacity',
        "if(installed||m.name!=='libgame.so')return;installed=true;", js_src('src', 'js', 'br_capacity.js'))
    js, made['labbrready'] = splice_js_block(js, 'labbrready', "pre+=(globalThis.labSettingsLua||'');",
        js_src('src', 'js', 'br_ready.js'))
    js, made['labgrade'] = splice_js_block(js, 'labgrade', 'globalThis.labCombatCfg=s.combat;',
                                        js_src('src', 'js', 'color_grade.js'))
    js, made['labfg'] = splice_js_block(js, 'labfg', JS_ANCHOR_BOOT, JS_FRAMEGEN)
    js, made['labglyph'] = splice_js_block(js, 'labglyph', JS_ANCHOR_BOOT, JS_GLYPH)
    js, made['labengfix'] = splice_js_block(js, 'labengfix', JS_ANCHOR_BOOT, JS_ENGINE)
    js, made['labpool'] = splice_js_block(js, 'labpool', JS_ANCHOR_SETTINGS, JS_POOL)
    js, made['labsndrep'] = splice_js_block(js, 'labsndrep', JS_ANCHOR_BOOT, JS_SNDREPLACE)
    js, made['labname'] = splice_js_block(js, 'labname', JS_ANCHOR_BOOT, JS_PLAYERNAME)
    js, made['laboffline'] = splice_js_block(js, 'laboffline', JS_ANCHOR_BOOT, JS_OFFLINE)
    js, made['labscenegate'] = splice_js_block(js, 'labscenegate', JS_ANCHOR_BOOT, JS_SCENEGATE)
    # 放在非条件 boot 块的最后一处：它在脚本加载期最早装好（fatal 可能早于第一次泵）。
    js, made['labfatal'] = splice_js_block(js, 'labfatal', JS_ANCHOR_BOOT, JS_FATAL)
    if probe:
        js, made['labprobe'] = splice_js_block(js, 'labprobe', JS_ANCHOR_SETTINGS, JS_PROBE)
    if oldmap:
        js, made['labjs'] = splice_js_block(js, 'labjs', JS_ANCHOR_SETTINGS, JS_LABJS)
        # B1 must run at script load: gpu_batch installs from a boot-anchor setTimeout(0) and
        # asks labOmProbe whether a converted map exists before deciding to enable the
        # bindless clamp (M[40]). At the message-dispatch anchor the probe is not defined yet:
        # runtime 12-17 logs show clamp:0 for a session with two converted maps installed.
        js, made['labom'] = splice_js_block(js, 'labom', JS_ANCHOR_BOOT, JS_OLDPMAPS)
        js, made['labompatch'] = splice_js_block(js, 'labompatch', JS_ANCHOR_SETTINGS, JS_OLDMAP_PATCH)
        js, made['labominstall'] = splice_js_block(js, 'labominstall', JS_ANCHOR_SETTINGS, JS_OLDMAP_INSTALL)
        js, made['labresbridge'] = splice_js_block(js, 'labresbridge', JS_ANCHOR_BOOT, JS_RESBRIDGE)
        js, made['labresad'] = splice_js_block(js, 'labresad', JS_ANCHOR_BOOT, JS_RESAD)
        js, made['labrespump'] = splice_js_block(js, 'labrespump', JS_ANCHOR_SETTINGS, JS_RESPUMP)
    if brd:
        js, made['labbrdir'] = splice_js_block(js, 'labbrdir', JS_ANCHOR_MATCH, JS_BRD_BODY)
    # 手柄导航输入：和 labrespump 同一个锚点（那里有 L / getField / pushString / call，
    # 是泵里唯一能安全往 UI Lua 推值的地方）。不依赖 oldmap/probe。
    # MEDIA and the diagnostic writer must be initialized before enabling callbacks.
    js, made['labpumpsafe'] = splice_js_block(js, 'labpumpsafe', JS_ANCHOR_PUMPSAFE, JS_PUMPSAFE)
    return js, made


def _sha(text):
    return hashlib.sha256(text.encode('utf-8')).hexdigest()


def _rel(path):
    """相对路径只用于打印；跨盘符（测试的临时目录在别的盘）时退回绝对路径。"""
    try:
        return os.path.relpath(path)
    except ValueError:
        return path


def literal_span(js, decl):
    """const <decl>="…" 里字符串字面量的区间（含两端引号）。"""
    i = js.find('const ' + decl + '=')
    if i < 0:
        die('harness 里找不到 const ' + decl + '=')
    q = js.find('"', i + len(decl) + 6)
    if q < 0:
        die('const ' + decl + ' 后面不是字符串')
    return q, js_string_end(js, q)


def mask_controlled(js, gfx_extra=''):
    """把受控区域替换成占位符：两个 Lua 字面量、GFX 白名单追加、全部 GENERATED 块。

    check 用它证明「除受控区域外，产出的 harness 与基线逐字节一致」。
    两侧都做同样替换，所以不需要知道基线原本的页面/引导体内容。
    """
    for decl in ('defaultLua', 'LAB_PAGE_LUA'):
        q, end = literal_span(js, decl)
        js = js[:q] + '"@@%s@@"' % decl + js[end:]
    js = re.sub(r'/\* GENERATED:[A-Za-z0-9_]+:begin \*/.*?/\* GENERATED:[A-Za-z0-9_]+:end \*/\n?',
                '', js, flags=re.S)
    if gfx_extra:
        js = js.replace(GFX_MARK + gfx_extra, GFX_MARK, 1)
    return js


def generated_names(js):
    return sorted(set(re.findall(r'/\* GENERATED:([A-Za-z0-9_]+):begin \*/', js)))


def block_text(js, name):
    begin, end = js_mark(name)
    i, j = js.find(begin), js.find(end)
    if i < 0 or j < i:
        return None
    return js[i:j + len(end)]


def js_flags():
    """环境开关 -> assemble/splice 的参数。纯函数不读环境，调用方在这里翻译。"""
    # 经典地图（酒店/货场）默认拼上：用户要这两张图，安装器与已装探测都在里面。
    # 出问题时用 LAB_NOOLDMAP=1 关掉，回到只有 labfix/labfps/labinfil 的产物。
    return {'nojs': bool(os.environ.get('LAB_NOJS')),
            'probe': bool(os.environ.get('LAB_PROBE')),
            'oldmap': not os.environ.get('LAB_NOOLDMAP'),
            'brd': not os.environ.get('LAB_NOBRD')}


def load_body_page():
    """读引导体与页面（允许 LAB_BODY / LAB_PAGE 覆盖成基线原样文件）。"""
    body_path = os.environ.get('LAB_BODY')
    if body_path:
        body = open(body_path, encoding='utf-8').read()
    else:
        body = boot_source()
        body_path = 'boot_source() = %s + %s' % (paths.LUA, ', '.join(os.path.basename(p) for p in BOOT_PARTS))
    page_path = os.environ.get('LAB_PAGE')
    if page_path:
        page = open(page_path, encoding='utf-8').read()
        if not page.rstrip().endswith('return M'):
            page = page.rstrip() + '\nreturn M\n'
        page_src = page_path
    else:
        page = page_source()
        page_src = 'page_source() = %s + %s' % (PAGE_LUA, ', '.join(os.path.basename(p) for p in PAGE_PARTS))
    return body, page, body_path, page_src


def baseline_harness(refresh=False):
    """从基线 apks 里只读抠出 harness 文本（arm.apk -> liblab.startup.so -> JS）。

    缓存到 unpacked/harness/baseline.js；每次用前按 BASE_HARNESS_SHA256 校验，缓存被改或
    基线被换都会当场报错。LAB_REFRESH=1 强制重新抠。
    """
    if not refresh:
        try:
            cached = open(BASE_CACHE, encoding='utf-8').read()
            if _sha(cached) == BASE_HARNESS_SHA256:
                return cached
        except (OSError, UnicodeDecodeError):
            pass
    apks = baseline()
    with zipfile.ZipFile(apks) as z:
        raw = z.read('arm.apk')
    with zipfile.ZipFile(io.BytesIO(raw)) as arm:
        data = arm.read(ARM_ENTRY)
    js = data.decode('utf-8')
    got = _sha(js)
    if got != BASE_HARNESS_SHA256 or len(data) != BASE_HARNESS_BYTES:
        die('基线 harness 与 pin 不符：%s %s B（期望 %s %s B）。'
            '换基线就同步 clean_base.py 的 BASE_HARNESS_SHA256/BASE_HARNESS_BYTES'
            % (got[:16], format(len(data), ','), BASE_HARNESS_SHA256[:16], format(BASE_HARNESS_BYTES, ',')))
    os.makedirs(CHECK_DIR, exist_ok=True)
    with open(BASE_CACHE, 'w', encoding='utf-8', newline='') as f:
        f.write(js)
    return js


def assemble_harness(base_js, body, page, gfx_extra='', with_js=True, probe=False, oldmap=False, brd=True, patches=hp.PATCHES):
    """纯函数：基线 harness + 引导体 + 页面 + GFX 白名单 + 标记块 + 受控源补丁。

    不读环境变量、不写文件、不碰网络/设备；同样的入参永远得到同一份输出（check 与 lua 共用）。
    页面只经 const LAB_PAGE_LUA 进 VM，绝不再把页面 rawset 进引导体（重复内嵌 + 覆盖 dev_page）。
    """
    if 'pump-frame-owner' in hp.ids(patches):
        if not with_js:
            die('当前基线补丁依赖帧末分派，不能关闭全部 JS 块')
        markers = ('TARGET_BEGIN', 'TARGET_END', 'MATCH_END', 'PREPARE_END')
        previous = -1
        for key in markers:
            marker = '-- LAB_UI_' + key
            pos = body.find(marker)
            if pos <= previous or body.count(marker) != 1:
                die('引导体切片标记缺失、重复或顺序错误 ' + marker)
            previous = pos
    js = splice(base_js, 'defaultLua', body)
    js = splice(js, 'LAB_PAGE_LUA', page)
    js = splice_gfx(js, gfx_extra)
    js, made = splice_js(js, with_js=with_js, probe=probe, oldmap=oldmap, brd=brd)
    js = hp.apply(js, patches)
    return {'js': js, 'made': made, 'patches': tuple(patches),
            'flags': {'nojs': not with_js, 'probe': bool(probe),
                      'oldmap': bool(oldmap), 'brd': bool(brd)},
            'base_bytes': len(base_js.encode()), 'body_chars': len(body), 'page_chars': len(page),
            'harness_bytes': len(js.encode()), 'sha256': _sha(js)}


def _first_diff(a, b):
    n = min(len(a), len(b))
    for i in range(n):
        if a[i] != b[i]:
            return '首差 @%d: %r != %r' % (i, a[max(0, i - 30):i + 30], b[max(0, i - 30):i + 30])
    return '长度不同: %d vs %d' % (len(a), len(b))


def check_assembled(base_js, res, gfx_extra, body, page, checkdir=CHECK_DIR, verify_base=True):
    """对拼好的 harness 做全部离线校验（只写 checkdir，不写 arm.apk）。返回结果列表。"""
    os.makedirs(checkdir, exist_ok=True)
    js = res['js']
    harness = os.path.join(checkdir, 'harness.js')
    with open(harness, 'w', encoding='utf-8', newline='') as f:
        f.write(js)
    flags = res['flags']
    patches = res.get('patches', hp.PATCHES)
    out = []

    def add(name, ok, detail=''):
        out.append({'check': name, 'ok': bool(ok), 'detail': detail})
        print('[check] %-4s %-22s %s' % ('PASS' if ok else 'FAIL', name, detail))

    if verify_base:
        add('基线身份', _sha(base_js) == BASE_HARNESS_SHA256 and len(base_js.encode()) == BASE_HARNESS_BYTES,
            '%s %s B' % (_sha(base_js)[:16], format(len(base_js.encode()), ',')))

    node = shutil.which('node')
    if not node:
        add('JS 语法', False, '本机没有 node（node --check 是硬要求）')
    else:
        r = subprocess.run([node, '--check', harness], capture_output=True, text=True)
        add('JS 语法', r.returncode == 0,
            _rel(harness) if r.returncode == 0 else (r.stdout + r.stderr)[-400:])

    try:
        import lupa
        lua = lupa.LuaRuntime()
        lua.compile(body)
        lua.compile(page)
        add('Lua 语法', True, 'body %s / page %s chars' % (format(len(body), ','), format(len(page), ',')))
    except ImportError:
        add('Lua 语法', False, '缺少 lupa：离线校验必须能编译 Lua')
    except Exception as e:
        add('Lua 语法', False, '%s: %s' % (type(e).__name__, e))

    a = hp.restore(mask_controlled(js, gfx_extra), patches)
    b = hp.restore(mask_controlled(base_js, ''), patches)
    add('受控区域还原', a == b, '%s B 与基线一致' % format(len(a.encode()), ',') if a == b else _first_diff(a, b))
    try:
        patched_source = hp.apply(hp.restore(js, patches), patches) == js
        patch_detail = ','.join(hp.ids(patches)) or '无'
    except hp.PatchError as e:
        patched_source, patch_detail = False, str(e)
    add('基线源补丁', patched_source, patch_detail)

    try:
        again = assemble_harness(js, body, page, gfx_extra,
                                 with_js=not flags['nojs'], probe=flags['probe'], oldmap=flags['oldmap'],
                                 brd=flags['brd'], patches=patches)
        dup = [k for k, v in again['made'].items() if v]
        add('幂等', again['js'] == js and not dup, '第二遍仍插入: %s' % (dup or '无'))
    except SystemExit as e:
        add('幂等', False, str(e))

    page_lit = json.dumps(page, ensure_ascii=False)
    body_lit = json.dumps(body, ensure_ascii=False)
    add('页面单次嵌入', js.count(page_lit) == 1, 'LAB_PAGE_LUA 里出现 %d 次' % js.count(page_lit))
    add('引导体单次嵌入', js.count(body_lit) == 1, 'defaultLua 里出现 %d 次' % js.count(body_lit))
    q, end = literal_span(js, 'defaultLua')
    add('无页面前缀', json.loads(js[q:end]) == body, 'defaultLua 与 body 逐字节一致')

    left = C_INCLUDE_RE.findall(js)
    add('C 内联', not left,
        '无残留（登记 %d 个 C 源）' % len(C_INCLUDES) if not left else '残留占位: ' + ','.join(left))
    left64 = B64_INCLUDE_RE.findall(js)
    add('音频内联', not left64,
        '无残留（%d 个音频）' % len(B64_INCLUDES) if not left64 else '残留占位: ' + ','.join(left64))

    if flags['nojs']:
        add('labfix 守卫', not generated_names(js), 'LAB_NOJS=1：不应有任何标记块')
    else:
        t = block_text(js, 'labfix')
        ok = (t is not None and _sha(t) == LABFIX_SHA256
              and all(k in (t or '') for k in ('0x3b54ef0', '0x97fff9ee', '0xd503201f')))
        add('labfix 守卫', ok, 'hash %s' % _sha(t or '')[:16])

    if not flags['nojs']:
        f = block_text(js, 'labfps') or ''
        ok = all(k in f for k in ('0x209f6f0', '0x1449cec', '0x567e3e4',
                                   '0x29afb6c', '0x1449cd8', '0x567e3e0'))
        add('fps 守卫', ok, '帧目标与显示刷新率（返回地址 + 已发送槽）' if ok else 'labfps 块缺关键地址或守卫')

    safe_block = block_text(js, 'labpumpsafe') or ''
    tokens = ('labPumpGate', 'b.add(0x47ded18)', 'LAB_CTL', 'gate.lab_pcall')
    gate_expected = hp.apply(base_js, patches)
    add('pump gate 不变', all(js.count(t) == gate_expected.count(t) for t in tokens),
        ' '.join('%s %d/%d' % (t, js.count(t), gate_expected.count(t)) for t in tokens))
    tuned = [n for n in res['made'] if any(t in (block_text(js, n) or '') for t in tokens)]
    add('块不碰闸门', not tuned, '插入块里出现闸门符号: %s' % (tuned or '无'))
    if 'pump-remove-pcall-hook' in hp.ids(patches):
        add('不拦截 lua_pcall', not any(t in js for t in tokens), '唯一入口应为帧末')
    add('安全点块有安全点', '0x144c29c' in safe_block and 'onLeave:cm.frame_leave' in safe_block,
        'labpumpsafe 必须使用 WZM_Main 帧末原生监听器')
    add('安全点块无定时兜底', 'setInterval' not in safe_block and 'setTimeout' not in safe_block,
        'labpumpsafe 不允许 15s/3s 自动回退的定时兜底')

    allowed = {'labfix', 'labinfil', 'labfps', 'labfpsget', 'labgfx'}
    allowed.add('labkbm')
    allowed.add('labthr')
    allowed.add('lablanfix')
    allowed.add('labfixedbots')
    allowed.add('labbotdmg')
    allowed.add('labname')
    allowed.add('laboffline')
    allowed.add('labfatal')
    allowed.add('labperf')
    allowed.add('labgpu')
    allowed.update(('labbrrequest', 'labbrcapacity', 'labbrready'))
    allowed.add('labgrade')
    allowed.add('labfg')
    allowed.add('labglyph')
    allowed.add('labengfix')
    allowed.add('labpool')
    if flags['brd']:
        allowed.add('labbrdir')
    if flags['probe']:
        allowed.add('labprobe')
    if flags['oldmap']:
        allowed |= {'labjs', 'labom', 'labompatch', 'labominstall',
                    'labresbridge', 'labresad', 'labrespump'}
    allowed.add('labsndrep')
    allowed.add('labpadnav')
    allowed.add('labpumpsafe')
    allowed.add('labscenegate')
    names = set(generated_names(js))
    unknown = sorted(names - allowed)
    paired = all(js.count(js_mark(n)[0]) == 1 and js.count(js_mark(n)[1]) == 1 for n in names)
    add('标记块配对', paired and not unknown,
        '块 %s%s' % (','.join(sorted(names)) or '无', ('  未登记: ' + ','.join(unknown)) if unknown else ''))
    return out


def manifest(res, base_js, body, page, body_src, page_src, gfx_extra):
    return {
        'tool': 'tools/clean_base.py', 'kind': 'harness-splice', 'created_at': int(time.time()),
        'baseline_apks': os.path.abspath(baseline()),
        'baseline_harness_sha256': _sha(base_js),
        'body_source': body_src, 'page_source': page_src,
        'body_sha256': _sha(body), 'page_sha256': _sha(page),
        'body_chars': len(body), 'page_chars': len(page),
        'harness_sha256': res['sha256'], 'harness_bytes': res['harness_bytes'],
        'blocks': res['made'], 'flags': res['flags'],
        'patches': hp.describe(res.get('patches', hp.PATCHES)),
        'gfx_extra_chars': len(gfx_extra), 'labfix_sha256': LABFIX_SHA256,
    }


def cmd_check():
    """离线 dry-run：对当前源码拼一遍 harness 并跑全部校验。只写 CHECK_DIR，不写 arm.apk。"""
    base_js = baseline_harness(refresh=bool(os.environ.get('LAB_REFRESH')))
    body, page, body_src, page_src = load_body_page()
    extra = gfx_extra()
    flags = js_flags()
    res = assemble_harness(base_js, body, page, extra,
                           with_js=not flags['nojs'], probe=flags['probe'], oldmap=flags['oldmap'],
                           brd=flags['brd'])
    results = check_assembled(base_js, res, extra, body, page)
    man = manifest(res, base_js, body, page, body_src, page_src, extra)
    with open(CHECK_MANIFEST, 'w', encoding='utf-8') as f:
        json.dump(man, f, ensure_ascii=False, indent=1, sort_keys=True)
    ok = all(r['ok'] for r in results)
    print('[check] %s  harness=%s B sha256=%s  产物: %s'
          % ('PASS' if ok else 'FAIL', format(res['harness_bytes'], ','), res['sha256'][:16], CHECK_DIR))
    return 0 if ok else 1


def cmd_lua():
    """先 check 再 repack：校验不过就不写 arm.apk（旧版是先写产物、后 node --check）。

    拼装底座是「基线 apks 里的 harness」而不是当前 arm.apk：产物只由 src/ 决定，
    重复运行得到同一份字节；arm.apk 只是被覆盖的输出文件。
    """
    import repack_harness as rh
    arm = os.path.join(D, 'arm.apk')
    if not os.path.exists(arm):
        die('先 extract')
    base_js = baseline_harness(refresh=bool(os.environ.get('LAB_REFRESH')))
    body, page, body_src, page_src = load_body_page()
    extra = gfx_extra()
    flags = js_flags()
    res = assemble_harness(base_js, body, page, extra,
                           with_js=not flags['nojs'], probe=flags['probe'], oldmap=flags['oldmap'],
                           brd=flags['brd'])
    results = check_assembled(base_js, res, extra, body, page)
    if not all(r['ok'] for r in results):
        die('check 未通过：没有写 arm.apk（详见上面 FAIL 行）')
    js = res['js']
    os.makedirs(os.path.dirname(HARNESS_DUMP), exist_ok=True)
    with open(HARNESS_DUMP, 'w', encoding='utf-8', newline='') as f:
        f.write(js)
    out = rh.build_arm(arm, js.encode('utf-8'), paths.TMP, True)
    os.replace(out, arm)
    man = manifest(res, base_js, body, page, body_src, page_src, extra)
    with open(HARNESS_MANIFEST, 'w', encoding='utf-8') as f:
        json.dump(man, f, ensure_ascii=False, indent=1, sort_keys=True)
    print('[clean] arm.apk harness %s -> %s B (body %s, page %s, %s)'
          % (format(res['base_bytes'], ','), format(res['harness_bytes'], ','),
             format(res['body_chars'], ','), format(res['page_chars'], ','),
             ' '.join('%s=%s' % (k, 'inserted' if v else 'kept') for k, v in res['made'].items())))
    print('[clean] manifest -> %s' % HARNESS_MANIFEST)
    print(json.dumps(man, ensure_ascii=False, sort_keys=True))


def main():
    a = sys.argv[1:]
    if not a or a[0] not in ('status', 'extract', 'page', 'check', 'lua'):
        die('usage: clean_base.py status|extract|page|check|lua')
    rc = {'status': cmd_status, 'extract': cmd_extract, 'page': cmd_page,
          'check': cmd_check, 'lua': cmd_lua}[a[0]]()
    if rc:
        sys.exit(rc)


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
