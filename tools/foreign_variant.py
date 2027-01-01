# -*- coding: utf-8 -*-
"""老外版变体包（Nexter 首页「变为老外版本」）：不改 Next 的正式产物，另出一条更新通道。

    python tools/foreign_variant.py build    # work/tmp/foreign-variant/：base/arm.apk + .nx + version.json
    python tools/foreign_variant.py stage    # 写进公开仓库 updates/nexter/foreign/

变体 = 当前 Next 分包的同一份底子（同一签名 keystore、同一包名、同一版本号），只换两个受控条目：
  arm.apk   liblab.startup.so：基线 Lua 桥（const LAB_PAGE_LUA 行 … lua-probe-installed 行）整段
            换成内嵌完整 foreign bundle 的 bridge；运行时不读取 files/wzm_bundle.json。
  base.apk  assets/bootstrap/index.html：换成 otherwzm 的 launcher loader（launcher 页面由 bundle
            自己应答 jsBridge.query('wzm','page')），并带上 wzm-next 版本标记 -otherwzm。
Nexter 用现有增量流程（PackageInstaller 继承会话）安装；「强制更新 / 重新安装」装回 Next。
老外 bundle 更新后重新生成 foreign 增量；Nexter 只安装已签名的自包含变体。
"""
import argparse
import subprocess
import tempfile
import json
import os
import sys
import zipfile
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import clean_base as C  # noqa: E402
import foreign_zh as zh  # noqa: E402
import game_version  # noqa: E402
import nexter  # noqa: E402
import paths  # noqa: E402
import sync_foreign as sync
import repack_harness as rh  # noqa: E402

VARIANT_DIR = os.path.join(paths.TMP, 'foreign-variant')
FOREIGN_SOURCE = Path(paths.OPENWZM) / 'updates' / 'nexter' / 'foreign' / 'source.json'
LOADER_HTML = os.path.join(ROOT, 'src', 'web', 'foreign_loader.html')


def load_bundle(source=FOREIGN_SOURCE):
    index = sync.load_index(source)
    relative = 'source/' + index['bundle']
    if index.get('path', relative) != relative:
        raise ValueError('foreign/source.json 路径不匹配')
    return json.loads(sync.load_bundle(index, source.parent / relative))


def localize(text, table, label):
    """按 tools/foreign_zh.py 的映射精确替换界面文字；次数对不上说明上游文案或结构变了。"""
    bad = []
    for en, _, n in table:
        got = text.count(en)
        if got != n:
            bad.append('%r 出现 %d 次，期望 %d 次' % (en[:60], got, n))
    if bad:
        raise ValueError('%s 汉化映射失配：%s' % (label, '；'.join(bad)))
    for en, cn, _ in sorted(table, key=lambda e: len(e[0]), reverse=True):
        text = text.replace(en, cn)
    return text


def localize_notes(notes):
    """只翻最新一版（首段），历史日志保留英文。"""
    head, sep, tail = notes.partition('\n\n# ')
    lines = []
    for line in head.split('\n'):
        if not line.strip():
            continue
        if line.strip() not in zh.NOTES_NEWEST:
            raise ValueError('最新一版更新日志缺中文映射：' + line.strip()[:80])
        lines.append(zh.NOTES_NEWEST[line.strip()])
    return '\n'.join(lines) + sep + tail


def adapt_bundle(bundle):
    # 上游更新器写出的外部脚本不会随签名分包生效；保留地图等共用的 HTTP 下载实现。
    js = bundle['js']
    anchors = ("const dl = readJSON(dir + 'wzm_bundle.json');", 'function updCheck(user) {',
               'function updDownload() {', 'function updCmd(v) {')
    if any(js.count(x) != 1 for x in anchors) or list(map(js.index, anchors)) != sorted(map(js.index, anchors)):
        raise ValueError('Recomp 更新接口变化，请先核对适配器')
    js = js.replace(anchors[0], 'const dl = null;')
    js = (js[:js.index(anchors[1])] + "function updCheck() { U.state = 'nexter'; }\n" +
          "function updDownload() { updCheck(); }\n" + js[js.index(anchors[3]):])
    page = localize(bundle['launcher'], zh.LAUNCHER, '启动页')
    anchor = "if(st=='checking'){"
    if page.count(anchor) != 1:
        raise ValueError('Recomp 启动页结构变化，请核对更新提示')
    page = page.replace(anchor, "if(st=='nexter'){m1='构建 '+u.have;m2='请在 WZM NEXTER 里更新';} else " + anchor)
    return dict(bundle, js=js, launcher=page, notes=localize_notes(bundle['notes']))


def foreign_bridge(bundle):
    """Return a bridge with the complete, validated bundle embedded in the APK."""
    literal = json.dumps(bundle, ensure_ascii=True, separators=(',', ':'), allow_nan=False)
    return (
        "  {/* Nexter 老外版：完整 bundle 内嵌在同签名 arm 分包，不依赖 Shizuku 或外部文件。 */\n"
        "   const nxb=" + literal + ";\n"
        "   const X={b,fn,getTop,setTop,getField,pushString,call,toString,loader,dir,log,embedBuild:nxb.build,bundle:nxb};\n"
        "   try{(0,eval)(nxb.js)(X);}\n"
        "   catch(e){log('wzm-bundle-error',{build:nxb.build,error:String(e),stack:String(e&&e.stack||'')});throw e;}\n"
        "  }\n"
    )


def variant_label(build):
    code, name = game_version.current()
    return f'{code}({name}-recomp.{build}-otherwzm)'


def foreign_harness(base_js, bundle):
    """基线里 const LAB_PAGE_LUA 行到 lua-probe-installed 行（Next 的整套 Lua 桥/引导体）换成 bridge。"""
    lines = base_js.split('\n')
    a = [i for i, l in enumerate(lines) if l.startswith('const LAB_PAGE_LUA="')]
    z = [i for i, l in enumerate(lines) if l.strip() == "log('lua-probe-installed');"]
    if len(a) != 1 or len(z) != 1 or z[0] < a[0] or sum(l.startswith('const defaultLua="') for l in lines[a[0]:z[0]]) != 1:
        raise SystemExit('[foreign] 基线 harness 的 Lua 桥区间不唯一，无法生成老外版')
    return '\n'.join(lines[:a[0]]) + '\n' + foreign_bridge(bundle) + '\n'.join(lines[z[0]:])


def loader_page(label):
    """otherwzm 的 launcher loader + Next 的版本标记（Nexter 的 installed() 读这个 meta）。"""
    with open(LOADER_HTML, encoding='utf-8') as f:
        html = f.read()
    if html.count('</title>') != 1:
        raise SystemExit('[foreign] loader 模板缺少 </title>')
    return html.replace('</title>', '</title><meta name="wzm-next" content="%s">' % label, 1).encode('utf-8')


def build_base(label, out_dir):
    src = os.path.join(paths.SPLITS, 'base.apk')
    page = loader_page(label)
    unsigned = os.path.join(out_dir, 'base-unsigned.apk')
    out = os.path.join(out_dir, 'base.apk')
    with zipfile.ZipFile(src) as s:
        with zipfile.ZipFile(unsigned, 'w') as zo:
            for info in s.infolist():
                if info.filename.startswith('META-INF/'):
                    continue
                data = page if info.filename == C.PAGE_ENTRY else s.read(info.filename)
                if info.compress_type == zipfile.ZIP_STORED:
                    zi = rh.aligned_info(zo, info.filename, info.date_time, rh.ALIGN_REST)
                else:
                    zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                    zi.compress_type = info.compress_type
                zi.external_attr = info.external_attr
                zo.writestr(zi, data)
    rh.sign(unsigned, out, True)
    os.remove(unsigned)
    return out


def build():
    os.makedirs(VARIANT_DIR, exist_ok=True)
    bundle = adapt_bundle(load_bundle())
    label = variant_label(bundle['build'])
    harness = foreign_harness(C.baseline_harness(), bundle)
    for script in (bundle['js'], harness):
        subprocess.run(['node', '--check'], input=script.encode('utf8'), check=True)
    arm = os.path.join(VARIANT_DIR, 'arm.apk')
    with tempfile.TemporaryDirectory(dir=VARIANT_DIR) as tmp:
        os.replace(rh.build_arm(os.path.join(paths.SPLITS, 'arm.apk'), harness.encode('utf8'), tmp, True), arm)
    build_base(label, VARIANT_DIR)
    parts = {}
    for part in ('base', 'arm'):
        target = Path(VARIANT_DIR) / (part + '.apk')
        patch = Path(VARIANT_DIR) / (part + '.nx')
        parts[part] = nexter.recipe(target, patch)
        rebuilt = Path(VARIANT_DIR) / (part + '-rebuilt.apk')
        nexter.reconstruct(Path(paths.SPLITS) / (part + '.apk'), patch, rebuilt)
        if nexter.digest(rebuilt) != parts[part]['sha256']:
            raise SystemExit('[foreign] 增量重建不等于变体分包：' + part)
        rebuilt.unlink()
    manifest = {'schema': 1, 'package': nexter.GAME, 'version': label, 'base': parts['base'], 'arm': parts['arm']}
    nexter.sign(manifest)
    Path(VARIANT_DIR, 'version.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='ascii')
    print('[foreign] %s  base.nx %s B  arm.nx %s B' % (
        label, format(parts['base']['download'], ','), format(parts['arm']['download'], ',')))
    return manifest


def stage(manifest):
    root = FOREIGN_SOURCE.parent
    code = str(game_version.current()[0])
    if manifest['version'] != variant_label(load_bundle()['build']):
        raise ValueError('变体已过期，请重新 build')
    for part in ('base', 'arm'):
        patch = Path(VARIANT_DIR, part + '.nx')
        if nexter.digest(patch) != manifest[part]['patch']:
            raise ValueError('增量与清单不匹配：' + part)
    for part in ('base', 'arm'):
        patch = Path(VARIANT_DIR, part + '.nx')
        sync.atomic_write(root / code / patch.name, patch.read_bytes())
    sync.atomic_write(root / 'version.json', Path(VARIANT_DIR, 'version.json').read_bytes())
    print('[foreign] ->', root)


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('action', choices=('build', 'stage'))
    a = ap.parse_args()
    m = build() if a.action == 'build' else json.loads(Path(VARIANT_DIR, 'version.json').read_text('ascii'))
    if a.action == 'stage':
        stage(m)
