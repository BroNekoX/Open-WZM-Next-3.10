# -*- coding: utf-8 -*-
"""Lua 源的硬约束：能编译；我们自己读的 _G 符号必须有人写过。

「谁写」= 发布包里所有会执行的东西：
  1. `unpacked/harness/baseline.js`（基线 harness 解包缓存，按 clean_base 的 pin 校验）：
     设置回填、配装恢复、ProjectWZMPageSource 这类全局都在它里面 rawset；
  2. `src/js/*.js`（拼进泵分派的 GENERATED 标记块，用 rawset(_G,…) 往 UI Lua 推值）；
  3. `src/lua/*.lua`（引导体与页面自己的 `_G.x =`）。
读的侧只看我们写的源。

不再扫 archive/build-line/lab_startup.template.js：模板线不进包，扫它会把「只在死代码里
写过、发布包里根本没人写」的符号算成已写 —— 那才是真正的静默失效来源。
"""
import glob
import json
import os
import re
import sys

sys.path.insert(0, 'tools')
import paths  # noqa: E402
import clean_base as C  # noqa: E402

LUA = sorted(glob.glob('src/lua/*.lua'))
JS = sorted(glob.glob('src/js/*.js'))
# 引导体已拆成 boot_*.lua：它们是同一个 chunk 的切片，单独编译必然缺配对的 do/end。
# 逐个文件编译时跳过这几段，改成把 clean_base.boot_source() 拼回去整段编译一次。
BOOT_NAMES = set(os.path.basename(p) for p in C.BOOT_PARTS)
PREFIX = ('__lab', 'ProjectWZM')
Q = r"\\?['\"]"
READ = re.compile(r"rawget\(\s*_G\s*,\s*" + Q + r"([A-Za-z_]\w*)" + Q)
WRITE = re.compile(r"rawset\(\s*_G\s*,\s*" + Q + r"([A-Za-z_]\w*)" + Q)
ATTR = re.compile(r"_G\.([A-Za-z_]\w*)\s*=")

fail = []
texts = {}
for p in LUA + JS:
    texts[p] = open(p, encoding='utf-8').read()

# 基线 harness：发布包里真正在跑的另一半。缓存缺失或被改过就停下，不猜。
try:
    base = open(paths.BASE_HARNESS_CACHE, encoding='utf-8').read()
except OSError as e:
    base = ''
    fail.append('缺基线 harness 缓存 %s（%s）；先跑 python tools/clean_base.py check'
                % (paths.BASE_HARNESS_CACHE, e))
if base:
    got = C._sha(base)
    if got != C.BASE_HARNESS_SHA256:
        fail.append('基线 harness 缓存与 pin 不符：%s != %s；跑 LAB_REFRESH=1 python tools/clean_base.py check'
                    % (got[:16], C.BASE_HARNESS_SHA256[:16]))

try:
    import lupa
    lua = lupa.LuaRuntime()
    for p in LUA:
        if os.path.basename(p) in BOOT_NAMES:
            continue                    # 引导体分段：见上面的 BOOT_NAMES 说明
        try:
            lua.compile(texts[p])
        except Exception as e:
            fail.append('%s 编译失败: %s' % (p, e))
    try:
        lua.compile(C.boot_source())
    except Exception as e:
        fail.append('引导体（boot_source() 拼接后）编译失败: %s' % e)
except ImportError:
    fail.append('缺少 lupa：离线校验必须能编译 Lua')

reads, writes = {}, set()
for p, src in list(texts.items()) + ([('<baseline-harness>', base)] if base else []):
    for name in READ.findall(src):
        reads.setdefault(name, set()).add(p)
    for name in WRITE.findall(src):
        writes.add(name)
    for name in ATTR.findall(src):
        writes.add(name)

for name in sorted(reads):
    if name.startswith(PREFIX) and name not in writes and name != '__labBoot310':
        fail.append('%s 只读未写（%s）' % (name, ', '.join(sorted(reads[name]))))

print(json.dumps({'lua_files': len(LUA), 'js_files': len(JS), 'baseline_chars': len(base),
                  'globals_read': len(reads), 'globals_written': len(writes),
                  'ok': not fail, 'fail': fail}, ensure_ascii=False))
sys.exit(0 if not fail else 1)
