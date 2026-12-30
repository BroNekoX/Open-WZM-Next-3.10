# -*- coding: utf-8 -*-
"""一键出包：同步 base.apk → 拼装校验与重签 arm.apk → 组装并自检 .apks。

    python tools/pack.py v6.0.0-Beta3                 # -> dist/internal/v6.0.0-Beta3.apks
    python tools/pack.py <新版本> --release [--code <递增编号>] [--push-nexter]
    python tools/pack.py --splits-only                # 更新本地分包（装机用，不写容器）
    python tools/pack.py v6.0.0-Beta3 --out X.apks    # 指定输出路径

base.apk 只在启动资源或显示名称有变化时重签。
  1. 开工前核对 unpacked/splits 是从 abi/baseline.json 指向的那个包摊出来的；
  2. 收工后把产物里的 harness 读回来，与构建时记录的 sha256 对比。
校验不过就停：审计"通过"从来不是出包的条件，PASS 才是。
"""
import re
import argparse
import subprocess
from pathlib import Path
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

import game_version
import nexter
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
        return os.path.join(paths.DIST_RELEASE, ver, 'WZM-Next-%s.apks' % ver)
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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ver', nargs='?')
    parser.add_argument('--out')
    parser.add_argument('--release', action='store_true', help='正式包并同步 Nexter 本地发布目录')
    parser.add_argument('--splits-only', action='store_true')
    parser.add_argument('--code', type=int, help='明确提升 WZM Next 数字版本，只用于正式发布')
    parser.add_argument('--stage-nexter', action='store_true', help='同步当前版更新文件，不提升版本')
    parser.add_argument('--push-nexter', action='store_true', help='提交更新文件并推送到公开仓库 main')
    args = parser.parse_args()
    ver, splits_only = args.ver, args.splits_only
    repo = Path(paths.OPENWZM)
    if args.push_nexter and not any((ver, splits_only, args.out, args.release, args.stage_nexter, args.code is not None)):
        subprocess.run([sys.executable, 'tools/check.py'], check=True)
        nexter.push(repo)
        return 0
    if splits_only and (ver or args.out or args.release or args.code is not None):
        parser.error('--splits-only 不接受版本号、--release 或 --out')
    if not splits_only and (not ver or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,79}', ver)):
        parser.error('请指定版本名')
    if args.code is not None and not args.release:
        parser.error('只有 --release 可使用 --code')
    stage = args.stage_nexter or args.release or args.push_nexter
    if stage and not (repo / '.git').is_dir():
        die('未找到 Nexter 公开仓库')
    if not splits_only:
        out = out_path(ver, args.release, args.out)
        if os.path.exists(out) or os.path.exists(out+'.manifest.json'):
            die('拒绝覆盖已有包或清单：'+out)
    base = baseline_apks()
    assert_splits_from(base)
    print('[pack] 基线 %s' % base)

    version_file = Path(paths.GAME_VERSION)
    previous = version_file.read_bytes()
    if args.release:
        try:
            game_version.select(ver, args.code)
        except ValueError as error:
            die(str(error))
    try:
        build(args, base, stage, repo, None if splits_only else out)
    except BaseException:
        if args.release and version_file.read_bytes() != previous:
            game_version.write(previous)
        raise
    if args.push_nexter:
        nexter.push(repo)
    return 0


def build(args, base, stage, repo, out):
    ver = args.ver
    code, label = game_version.current()
    C.cmd_page()
    if stage:
        subprocess.run([sys.executable, 'tools/check.py'], check=True)
    # 1) 拼装校验 + 重签 arm.apk（cmd_lua 内部先 check，FAIL 会直接退出，不写任何产物）
    if C.cmd_lua():
        die('拼装失败，没有产物')
    man = json.load(open(os.path.join(paths.SPLITS, '.harness.json'), encoding='utf-8'))
    def publish():
        if stage:
            nexter.stage(Path(paths.SPLITS), repo)
            nexter.sync_sources(repo)

    if args.splits_only:
        publish()
        print('[pack] splits 就绪：%s（harness %s B sha256 %s）'
              % (paths.SPLITS, format(man['harness_bytes'], ','), man['harness_sha256'][:16]))
        return 0

    # 2) 组装容器
    rh.zip_splits(paths.SPLITS, out)

    # 3) 自检：产物里的 harness 必须就是刚才构建的那一份
    ok, got, n = verify_packaged(out, man['harness_sha256'], man['harness_bytes'])
    entries = split_entries(out)
    side = out + '.manifest.json'
    meta = {'ver': ver, 'next_code': code, 'next_version': label, 'apks': out, 'apks_bytes': os.path.getsize(out),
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
    publish()
    print('[pack] 自检 PASS：harness %s B sha256=%s' % (format(n, ','), got[:16]))
    return 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
