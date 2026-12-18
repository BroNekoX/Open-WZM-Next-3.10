# -*- coding: utf-8 -*-
"""仓库占用盘点 + 成品包清单。

    python tools/inventory.py            # 顶层目录占用、最大的子目录、最大的文件
    python tools/inventory.py --dist     # 重新生成 dist/MANIFEST.md（谁是最新版、每个包多大）
    python tools/inventory.py --dist --harness   # 顺便从每个包里读出 harness 的字节数/sha256（每个包读 345 MB）
    python tools/inventory.py --dist --sha       # 顺便算每个包整包 sha256（2.1 GB × N，很慢）

只统计、不删除。要清东西时按这里给出的数字自己决定，别让脚本替你删。
"""
import glob
import hashlib
import io
import json
import os
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402


def walk_files(p):
    for r, _d, fs in os.walk(p):
        for f in fs:
            full = os.path.join(r, f)
            try:
                yield full, os.path.getsize(full)
            except OSError:
                continue


def size_of(p):
    if os.path.isfile(p):
        return os.path.getsize(p)
    return sum(n for _f, n in walk_files(p))


def human(n):
    for unit in ('B', 'KB', 'MB', 'GB'):
        if n < 1024 or unit == 'GB':
            return ('%d %s' % (n, unit)) if unit == 'B' else ('%.1f %s' % (n, unit))
        n /= 1024.0


def overview():
    rows = []
    for name in sorted(os.listdir('.')):
        if name.startswith('.'):
            continue
        p = name
        n = size_of(p)
        files = 1 if os.path.isfile(p) else sum(1 for _ in walk_files(p))
        rows.append((n, name, files))
    rows.sort(reverse=True)
    print('== 顶层占用（大的在前）')
    total = 0
    for n, name, files in rows:
        total += n
        print('  %-14s %10s %7d 个文件' % (name, human(n), files))
    print('  %-14s %10s' % ('合计', human(total)))

    subs = []
    for top in ('dist', 'unpacked', 'work', 'archive', 'ref', 'reverse', 'tools', 'docs', 'src'):
        if not os.path.isdir(top):
            continue
        for d in sorted(os.listdir(top)):
            p = os.path.join(top, d)
            if os.path.isdir(p):
                subs.append((size_of(p), p))
    subs.sort(reverse=True)
    print('\n== 最大的 15 个子目录')
    for n, p in subs[:15]:
        print('  %-46s %10s' % (p, human(n)))

    big = sorted(((n, f) for f, n in walk_files('.') if n > 100 << 20), reverse=True)[:10]
    print('\n== 最大的 10 个文件（>100 MB）')
    for n, f in big:
        print('  %-64s %10s' % (f, human(n)))


def sha256(path, chunk=1 << 22):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        while True:
            b = f.read(chunk)
            if not b:
                return h.hexdigest()
            h.update(b)


def packages():
    """列出 dist/ 下的 .apks：版本、路径、字节、mtime、harness sha（有侧车记录时）。"""
    out = []
    for p in sorted(glob.glob(os.path.join(paths.DIST_RELEASE, '*', '*.apks'))):
        ver = os.path.basename(os.path.dirname(p))
        out.append((ver, p))
    for p in sorted(glob.glob(os.path.join(paths.DIST_INTERNAL, '*.apks'))):
        ver = os.path.basename(p)[:-5]
        if ver.startswith('WZM3.10-Next-'):
            ver = ver[len('WZM3.10-Next-'):]
        out.append((ver, p))
    rows = []
    for ver, p in out:
        side = p + '.manifest.json'
        hs = ''
        hb = None
        if os.path.exists(side):
            try:
                doc = json.load(open(side, encoding='utf-8'))
                hs = doc.get('harness_sha256', '')
                hb = doc.get('harness_bytes')
            except (OSError, ValueError):
                hs = ''
        rows.append({'ver': ver, 'path': p, 'bytes': os.path.getsize(p),
                     'mtime': os.path.getmtime(p), 'harness_sha256': hs,
                     'harness_bytes': hb})
    return rows


def harness_of(path):
    """从成品 .apks 里读 arm split 的 harness，返回 (bytes, sha256)。345 MB 读一次，慢。

    v3.1 的 arm split 叫 `split_config.arm64_v8a.apk`（其余版本都叫 `arm.apk`），
    所以按名字找而不是写死。
    """
    with zipfile.ZipFile(path) as z:
        names = [i.filename for i in z.infolist()]
        arm = 'arm.apk' if 'arm.apk' in names else next((n for n in names if 'arm' in n), None)
        if arm is None:
            return 0, ''
        raw = z.read(arm)
    with zipfile.ZipFile(io.BytesIO(raw)) as az:
        ent = next((n for n in az.namelist() if n.endswith('liblab.startup.so')), None)
        if ent is None:
            return 0, ''
        data = az.read(ent)
    return len(data), hashlib.sha256(data).hexdigest()


def harness_index():
    """harness 读取结果的缓存：{相对路径: {bytes, mtime, harness_bytes, harness_sha256}}。

    一个包读 345 MB，13 个包读一次要一分钟；缓存按「体积 + mtime」失效，包一换就重读。
    """
    p = os.path.join(paths.DIST, 'harness-index.json')
    try:
        doc = json.load(open(p, encoding='utf-8'))
        return doc if isinstance(doc, dict) else {}, p
    except (OSError, ValueError):
        return {}, p


def dist_manifest(with_sha=False, with_harness=False):
    rows = packages()
    if not rows:
        print('dist/ 里没有包')
        return 1
    import time
    idx, idx_path = harness_index()
    dirty = False
    for r in rows:
        if with_sha:
            print('  sha256 %s ...' % r['path'])
            r['sha256'] = sha256(r['path'])
        key = r['path'].replace('\\', '/')
        if not r['harness_sha256']:
            hit = idx.get(key) or {}
            if (hit.get('bytes') == r['bytes'] and abs(hit.get('mtime', 0) - r['mtime']) < 1
                    and hit.get('harness_sha256')):
                r['harness_bytes'], r['harness_sha256'] = hit['harness_bytes'], hit['harness_sha256']
            elif with_harness:
                print('  harness %s ...' % r['path'])
                n, hs = harness_of(r['path'])
                r['harness_bytes'], r['harness_sha256'] = n, hs
                if hs:
                    idx[key] = {'bytes': r['bytes'], 'mtime': r['mtime'],
                                'harness_bytes': n, 'harness_sha256': hs}
                    dirty = True
    if dirty and not with_sha:
        with open(idx_path, 'w', encoding='utf-8') as f:
            json.dump(idx, f, ensure_ascii=False, indent=1, sort_keys=True)
        print('  harness 索引 -> %s' % idx_path)
    lines = ['# dist / 成品包清单', '',
             '> 由 `python tools/inventory.py --dist` 生成，别手改。最后更新：%s'
             % time.strftime('%Y-%m-%d %H:%M:%S'), '',
             '| 版本 | 位置 | 大小 | 构建时间 | harness（字节 / sha256） | 整包 sha256 |',
             '|---|---|---|---|---|---|']
    for r in rows:
        if r['harness_sha256']:
            h = '%s / `%s…`' % (format(r['harness_bytes'], ',') if r['harness_bytes']
                                else '—', r['harness_sha256'][:16])
        else:
            h = '—（跑一次 `inventory.py --dist --harness` 就会补上）'
        lines.append('| %s | `%s` | %s | %s | %s | %s |' % (
            r['ver'], r['path'].replace('\\', '/'), human(r['bytes']),
            time.strftime('%Y-%m-%d %H:%M', time.localtime(r['mtime'])),
            h,
            ('`%s…`' % r['sha256'][:16]) if r.get('sha256') else '—'))
    lines += ['', '## 规则', '',
              '- `dist/release/<ver>/` 是发出去的包；`dist/internal/<ver>.apks` 是内部迭代，不发。',
              '- 打包基线由 `abi/baseline.json` 唯一决定（当前 v5.0.0-Beta8），**不要**按目录名猜最新。',
              '- 出包只走 `python tools/pack.py <ver> --release`，它会先过门禁再写容器。',
              '- `harness` 一列由 `inventory.py` 从包里读出来（每个包读 345 MB），结果缓存在 '
              '`dist/harness-index.json`，包一换就重读；`pack.py` 打过的新包直接写侧车 '
              '`<ver>.apks.manifest.json`。']
    open(paths.MANIFEST_MD, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    print('写出 %s（%d 个包）' % (paths.MANIFEST_MD, len(rows)))
    return 0


def main():
    a = sys.argv[1:]
    if '--dist' in a:
        return dist_manifest('--sha' in a, '--harness' in a)
    overview()
    return 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
