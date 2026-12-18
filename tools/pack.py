# -*- coding: utf-8 -*-
"""一键出包：拼装校验 → 重签 arm.apk → 组装 .apks → 自检产物里的 harness。

    python tools/pack.py v6.0.0-Beta3                 # -> dist/internal/v6.0.0-Beta3.apks
    python tools/pack.py v6.0.0-Beta3 --release       # -> dist/release/v6.0.0-Beta3/WZM3.10-Next-v6.0.0-Beta3.apks
    python tools/pack.py --splits-only                # 只重建 unpacked/splits/arm.apk（装机用，不写容器）
    python tools/pack.py v6.0.0-Beta3 --out X.apks    # 指定输出路径

三步都是已有的、被测过的代码：clean_base.cmd_lua（校验 + 重签 arm）、
repack_harness.zip_splits（组装容器）。本脚本只加两道保险：
  1. 开工前核对 unpacked/splits 是从 abi/baseline.json 指向的那个包摊出来的；
  2. 收工后把产物里的 harness 读回来，与构建时记录的 sha256 对比。
校验不过就停：审计"通过"从来不是出包的条件，PASS 才是。
"""
import hashlib
import io
import json
import os
import sys
import time
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402
import clean_base as C  # noqa: E402
import repack_harness as rh  # noqa: E402


def die(m):
    sys.exit('[pack] ' + m)


def baseline_apks():
    try:
        p = json.load(open(paths.BASELINE, encoding='utf-8')).get('apks', '')
    except OSError as e:
        die('读不到 %s（%s）' % (paths.BASELINE, e))
    if not p or not os.path.exists(p):
        die('基线包不存在: %s（改 %s）' % (p, paths.BASELINE))
    return os.path.abspath(p)


def assert_splits_from(want):
    try:
        have = open(os.path.join(paths.SPLITS, '.base'), encoding='utf-8').read().strip()
    except OSError:
        have = ''
    if have != want:
        die('unpacked/splits 来自别的基线：\n  现在: %s\n  期望: %s\n'
            '先跑 python tools/clean_base.py extract 再 page（会重摊 5 个 split）' % (have or '空', want))


def out_path(ver, release, explicit):
    if explicit:
        return explicit
    if release:
        return os.path.join(paths.DIST_RELEASE, ver, 'WZM3.10-Next-%s.apks' % ver)
    return os.path.join(paths.DIST_INTERNAL, ver + '.apks')


def verify_packaged(path, harness_sha, harness_bytes):
    """从成品 .apks 里把 arm split 的 harness 读回来，逐字节核对。"""
    with zipfile.ZipFile(path) as z:
        raw = z.read('arm.apk')
    with zipfile.ZipFile(io.BytesIO(raw)) as arm:
        data = arm.read(C.ARM_ENTRY)
    got = hashlib.sha256(data).hexdigest()
    ok = got == harness_sha and len(data) == harness_bytes
    return ok, got, len(data)


def split_entries(path):
    """容器里每个 split 的 (crc, size)。换了机器/时间也能逐项对比：
    容器整包 sha 会随文件 mtime 变，但条目 CRC 不会 —— 这才是「包内容是否一致」的判据。"""
    out = {}
    with zipfile.ZipFile(path) as z:
        for i in z.infolist():
            out[i.filename] = {'crc': '%08x' % i.CRC, 'size': i.file_size}
    return out


def main():
    a = sys.argv[1:]
    if not a or a[0] in ('-h', '--help'):
        print(__doc__)
        return 0
    splits_only = '--splits-only' in a
    skip = {a.index('--out') + 1} if '--out' in a else set()
    ver = next((x for i, x in enumerate(a) if not x.startswith('--') and i not in skip), None)
    if not splits_only and not ver:
        die('缺少版本号，例如: python tools/pack.py v6.0.0-Beta3 --release')

    base = baseline_apks()
    assert_splits_from(base)
    print('[pack] 基线 %s' % base)

    # 1) 拼装校验 + 重签 arm.apk（cmd_lua 内部先 check，FAIL 会直接退出，不写任何产物）
    if C.cmd_lua():
        die('拼装失败，没有产物')
    man = json.load(open(os.path.join(paths.SPLITS, '.harness.json'), encoding='utf-8'))
    if splits_only:
        print('[pack] splits 就绪：%s（harness %s B sha256 %s）'
              % (paths.SPLITS, format(man['harness_bytes'], ','), man['harness_sha256'][:16]))
        return 0

    # 2) 组装容器
    out = out_path(ver, '--release' in a, a[a.index('--out') + 1] if '--out' in a else None)
    rh.zip_splits(paths.SPLITS, out)

    # 3) 自检：产物里的 harness 必须就是刚才构建的那一份
    ok, got, n = verify_packaged(out, man['harness_sha256'], man['harness_bytes'])
    entries = split_entries(out)
    side = out + '.manifest.json'
    meta = {'ver': ver, 'apks': out, 'apks_bytes': os.path.getsize(out),
            'baseline_apks': base, 'harness_sha256': man['harness_sha256'],
            'harness_bytes': man['harness_bytes'], 'body_sha256': man['body_sha256'],
            'page_sha256': man['page_sha256'], 'blocks': man['blocks'],
            'entries': entries, 'packed_at': int(time.time())}
    with open(side, 'w', encoding='utf-8') as f:
        json.dump(meta, f, ensure_ascii=False, indent=1, sort_keys=True)
    print('[pack] 产物 %s（%s B）' % (out, format(meta['apks_bytes'], ',')))
    print('[pack] manifest %s' % side)
    if not ok:
        die('产物里的 harness 与构建记录不符：%s %s B != %s %s B'
            % (got[:16], format(n, ','), man['harness_sha256'][:16], format(man['harness_bytes'], ',')))
    print('[pack] 自检 PASS：harness %s B sha256=%s' % (format(n, ','), got[:16]))
    return 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
