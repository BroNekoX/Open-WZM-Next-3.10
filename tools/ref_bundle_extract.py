# -*- coding: utf-8 -*-
"""只读解包老外最新 bundle 到 work/tmp/ref-<build>/，供对账/移植时翻看。

用法：
    python tools/ref_bundle_extract.py [bundle.json]
默认读 ref/thirdparty/otherwzm/wzm_bundle_202612150935.json。
只写 work/tmp/ref-<build>/，不改 ref/ 下的任何文件；产物不进发布包。
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT = os.path.join(ROOT, 'ref', 'thirdparty', 'otherwzm',
                       'wzm_bundle_202612150935.json')
NAMES = {
    'js': 'js.js', 'defaultLua': 'defaultLua.lua', 'gfx': 'gfx.lua',
    'notes': 'notes.txt', 'launcher': 'launcher.html', 'netc': 'netc.c',
    'brd': 'brd.c', 'wx': 'wx.c', 'pool': 'pool.c', 'omc': 'omc.c',
    'kbm': 'kbm.c', 'adc': 'alldl.c',
}


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    if not os.path.isfile(src):
        raise SystemExit('bundle not found: ' + src)
    with open(src, encoding='utf-8') as f:
        bundle = json.load(f)
    out = os.path.join(ROOT, 'work', 'tmp', 'ref-%s' % bundle.get('build', 'unknown'))
    os.makedirs(out, exist_ok=True)
    for key, value in bundle.items():
        if key in ('api', 'build'):
            continue
        name = NAMES.get(key, key + '.txt')
        if not isinstance(value, str):
            value = json.dumps(value, ensure_ascii=False, indent=1)
        with open(os.path.join(out, name), 'w', encoding='utf-8') as f:
            f.write(value)
    print(out)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
