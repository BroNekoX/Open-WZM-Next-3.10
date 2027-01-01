"""Nexter: sign final split recipes, never upload the APKs or signing material."""
import base64
import gzip
import hashlib
import json
import os
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

import game_version
import paths
import repack_harness as rh

GAME = 'com.activision.callofduty.wzm310x'
SIGNER = 'c30c28cbbc81657a573cc4ed2bccd43df8c15bee9876a5ba6cbf770a26accb94'
PIN = 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEhJnnyfrTMFcTaKupdagf5708ZoOxmCVsaA5JAfSJEDqP7byZzmtUQbPgG07WZQ8eCREEeeNykxAfB+qcCpe8UQ=='
CHANNEL = 'updates/nexter'
LIMIT = 64 << 20


def digest(file):
    with file.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def canonical(m):
    lines = ['WZM-NEXTER-1', m['package'], m['version']]
    for part in ('base', 'arm'):
        a = m[part]
        lines.append(f"{part} {a['size']} {a['sha256']} {a['download']} {a['patch']}")
    return ('\n'.join(lines)+'\n').encode('ascii')


def sign(manifest):
    key = serialization.load_pem_private_key((Path(paths.KEYS) / 'next-update-private.pem').read_bytes(), None)
    msg = canonical(manifest)
    signature = key.sign(msg, ec.ECDSA(hashes.SHA256()))
    serialization.load_der_public_key(base64.b64decode(PIN)).verify(signature, msg, ec.ECDSA(hashes.SHA256()))
    manifest['signature'] = base64.b64encode(signature).decode()


def ranges(apk):
    # 数据描述符会把大小移到条目末尾；手机解析本地头时必须能直接跳过数据。
    entries = {}
    with zipfile.ZipFile(apk) as z, apk.open('rb') as f:
        for info in z.infolist():
            f.seek(info.header_offset)
            header = f.read(30)
            n, extra = struct.unpack_from('<HH', header, 26)
            if (header[:4] != b'PK\x03\x04' or info.flag_bits & 9 or info.filename in entries or
                    struct.unpack_from('<I', header, 18)[0] != info.compress_size or
                    f.read(n) != info.filename.encode() or not 0 < n <= 1024):
                raise ValueError('unsupported ZIP layout: '+info.filename)
            entries[info.filename] = (f.tell()+extra, info.compress_size)
    return entries


def copy_exact(src, dst, n):
    while n:
        data = src.read(min(n, 256*1024))
        if not data:
            raise ValueError('truncated stream')
        dst.write(data)
        n -= len(data)


def recipe(apk, patch):
    # 仅发布受控条目、ZIP 结构和 APK 签名，所有其它条目由本机同名原始压缩字节重建。
    entries = ranges(apk)
    changed = ({'assets/bootstrap/index.html', 'assets/bootstrap/offline.js', 'resources.arsc'}
               if apk.stem == 'base' else {rh.ARM_ENTRY})
    if not changed.issubset(entries):
        raise ValueError('missing controlled entries')
    with apk.open('rb') as src, gzip.GzipFile(str(patch), 'wb', compresslevel=6, mtime=0) as out:
        out.write(b'NX01')

        def literal(end):
            n = end - src.tell()
            if n > 0:
                out.write(struct.pack('>BI', 1, n))
                copy_exact(src, out, n)

        for name, (offset, size) in sorted(entries.items(), key=lambda item: item[1]):
            native = apk.stem == 'arm' and name.startswith(rh.NEXTER_DIR) and rh.nexter_name_ok(name[len(rh.NEXTER_DIR):])
            if name in changed or native or not size:
                continue
            literal(offset)
            raw = name.encode()
            out.write(struct.pack('>BH', 2, len(raw)) + raw + struct.pack('>I', size))
            src.seek(offset+size)
        literal(apk.stat().st_size)
        out.write(b'\0')
    if not 0 < patch.stat().st_size <= LIMIT:
        raise ValueError('单个增量超过 64 MiB，请发布完整包')
    return dict(size=apk.stat().st_size, sha256=digest(apk), download=patch.stat().st_size, patch=digest(patch))


def reconstruct(source, patch, output):
    refs = ranges(source)
    with gzip.open(patch, 'rb') as data, source.open('rb') as old, output.open('wb') as dst:
        if data.read(4) != b'NX01':
            raise ValueError('bad patch magic')
        while True:
            op = data.read(1)
            if op == b'\0' and not data.read(1):
                return
            if op == b'\x01':
                copy_exact(data, dst, int.from_bytes(data.read(4), 'big'))
            elif op == b'\x02':
                name = data.read(int.from_bytes(data.read(2), 'big')).decode()
                pos, n = refs[name]
                if n != int.from_bytes(data.read(4), 'big'):
                    raise ValueError('incompatible source: '+name)
                old.seek(pos)
                copy_exact(old, dst, n)
            else:
                raise ValueError('invalid patch opcode')


def verify_sources(splits):
    with zipfile.ZipFile(splits / 'base.apk') as z:
        if z.read('assets/bootstrap/index.html') != game_version.render(Path(paths.PAGE_HTML).read_bytes()):
            raise ValueError('启动页和待发布分包不一致')
    with zipfile.ZipFile(splits / 'arm.apk') as z:
        if z.read(rh.ARM_ENTRY) != Path(paths.CHECK_HARNESS).read_bytes():
            raise ValueError('arm 与本次门禁不一致')


def stage(splits, repo):
    verify_sources(splits)
    code, name = game_version.current()
    root = repo / CHANNEL
    current = root / 'version.json'
    manifest = dict(schema=1, package=GAME, version=f'{code}({name})')
    if current.exists():
        prev = json.loads(current.read_text('utf8'))
        if int(prev['version'].split('(')[0]) > code:
            raise ValueError('拒绝降低仓库版本号')
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=paths.TMP) as work:
        folder = Path(work) / str(code)
        folder.mkdir()
        for part in ('base', 'arm'):
            apk = splits / (part+'.apk')
            result = subprocess.check_output([rh.JAVA, '-jar', rh.APKSIGNER, 'verify', '--min-sdk-version', '29', '--print-certs', str(apk)])
            if b'certificate SHA-256 digest: '+SIGNER.encode() not in result:
                raise ValueError('unexpected signing certificate: '+part)
            patch = folder / (part+'.nx')
            manifest[part] = recipe(apk, patch)
            rebuilt = Path(work) / 'test.apk'
            reconstruct(apk, patch, rebuilt)
            if digest(rebuilt) != manifest[part]['sha256']:
                raise ValueError('增量重建失败: '+part)
        if current.exists() and game_version.parse(prev['version'])[0] == code and canonical(prev) != canonical(manifest):
            raise ValueError('同一编号不能对应两份发布内容')
        sign(manifest)
        dest = root / str(code)
        if dest.exists():
            for p in folder.iterdir():
                if digest(p) != digest(dest / p.name):
                    raise ValueError('已发布版本不可覆盖，请明确指定新版本号')
        else:
            os.replace(folder, dest)
        if current.exists() and canonical(prev) == canonical(manifest):
            serialization.load_der_public_key(base64.b64decode(PIN)).verify(
                base64.b64decode(prev['signature']), canonical(prev), ec.ECDSA(hashes.SHA256()))
        else:
            tmp = Path(work) / 'version.json'
            tmp.write_text(json.dumps(manifest, indent=2)+'\n', encoding='ascii')
            os.replace(tmp, current)
    print('[nexter]', manifest['version'], current, sum(manifest[p]['download'] for p in ('base','arm')), 'bytes')


def public_sources():
    files = ['src/version.txt', 'src/web/index.html', 'src/web/offline.js', 'src/web/foreign_loader.html',
             'src/harness/patches.json', 'docs/NEXTER-UPDATE.md', 'docs/FOREIGN-MODE.md',
             'tools/game_version.py', 'tools/nexter.py', 'tools/pack.py', 'tools/foreign_variant.py',
             'tools/sync_foreign.py', 'tools/foreign_zh.py', 'docs/FOREIGN-SYNC.md',
             'tools/clean_base.py', 'tools/paths.py', 'tools/harness_patches.py',
             'tests/python/test_game_version.py', 'tests/python/test_startup_package.py',
             'tests/python/test_foreign_variant.py']
    for pattern in ('src/js/*.js', 'src/lua/*.lua', 'src/native/cmodule/*.c'):
        files.extend(sorted(p.as_posix() for p in Path('.').glob(pattern)))
    return files


def sync_sources(repo):
    files = public_sources()
    dirty = subprocess.check_output(['git', '-C', str(repo), 'diff', '--name-only', 'HEAD', '--', *files], text=True).splitlines()
    tracked = subprocess.check_output(['git', '-C', str(repo), 'ls-files', '--', *files], text=True).splitlines()
    pending = []
    for name in files:
        src, dst = Path(name), repo / name
        if src.resolve() != Path.cwd() / name or dst.resolve() != repo.resolve() / name:
            raise ValueError('公开源码路径不允许重定向：'+name)
        data = src.read_bytes().replace(b'\r\n', b'\n')
        if dst.exists() and dst.read_bytes().replace(b'\r\n', b'\n') == data:
            continue
        if name in dirty or (dst.exists() and name not in tracked):
            raise ValueError('公开仓库存在未同步修改：'+name)
        pending.append((dst, data))
    for dst, data in pending:
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(data)
    print('[nexter] 同步公开源码', len(pending), '个文件')


def verify_staged(repo, splits):
    verify_sources(splits)
    manifest = json.loads((repo / CHANNEL / 'version.json').read_text('utf8'))
    if manifest['schema'] != 1 or manifest['package'] != GAME or game_version.parse(manifest['version']) != game_version.current():
        raise ValueError('暂存版本与源码不一致')
    serialization.load_der_public_key(base64.b64decode(PIN)).verify(
        base64.b64decode(manifest['signature'], validate=True), canonical(manifest), ec.ECDSA(hashes.SHA256()))
    folder = repo / CHANNEL / str(game_version.current()[0])
    for part in ('base', 'arm'):
        for path, size, sha in [(splits / (part+'.apk'), 'size', 'sha256'), (folder / (part+'.nx'), 'download', 'patch')]:
            if path.stat().st_size != manifest[part][size] or digest(path) != manifest[part][sha]:
                raise ValueError('暂存文件与签名不一致：'+str(path))
    for name in public_sources():
        if (repo / name).read_bytes().replace(b'\r\n', b'\n') != Path(name).read_bytes().replace(b'\r\n', b'\n'):
            raise ValueError('公开源码尚未同步：'+name)
    return manifest


def verify_foreign_staged(repo, splits):
    root = repo / CHANNEL / 'foreign'
    manifest_path = root / 'version.json'
    if not manifest_path.exists():
        return []
    manifest = json.loads(manifest_path.read_text('utf8'))
    if manifest.get('schema') != 1 or manifest.get('package') != GAME:
        raise ValueError('老外版本清单格式或包名不正确')
    import foreign_variant as variant
    code, _ = game_version.current()
    bundle = variant.adapt_bundle(variant.load_bundle(root / 'source.json'))
    if manifest['version'] != variant.variant_label(bundle['build']):
        raise ValueError('Recomp 增量与当前 Next / bundle 不一致，请重新生成')
    serialization.load_der_public_key(base64.b64decode(PIN)).verify(
        base64.b64decode(manifest['signature'], validate=True), canonical(manifest), ec.ECDSA(hashes.SHA256()))
    folder = root / str(code)
    with tempfile.TemporaryDirectory(dir=paths.TMP) as work:
        for part in ('base', 'arm'):
            patch = folder / (part + '.nx')
            if not patch.is_file() or patch.stat().st_size != manifest[part]['download'] or digest(patch) != manifest[part]['patch']:
                raise ValueError('老外增量缺失或大小不一致：' + part)
            rebuilt = Path(work) / (part + '.apk')
            reconstruct(splits / (part + '.apk'), patch, rebuilt)
            if rebuilt.stat().st_size != manifest[part]['size'] or digest(rebuilt) != manifest[part]['sha256']:
                raise ValueError('老外增量无法从当前 Next 分包重建：' + part)
            with zipfile.ZipFile(rebuilt) as z:
                if part == 'base':
                    if z.read('assets/bootstrap/index.html') != variant.loader_page(manifest['version']):
                        raise ValueError('Recomp 启动标记与清单不一致')
                elif z.read(rh.ARM_ENTRY).decode('utf8') != variant.foreign_harness(variant.C.baseline_harness(), bundle):
                    raise ValueError('Recomp 内嵌脚本与镜像不一致')
            restored = Path(work) / ('restored-' + part + '.apk')
            reconstruct(rebuilt, root.parent / str(code) / (part + '.nx'), restored)
            if digest(restored) != digest(splits / (part + '.apk')):
                raise ValueError('无法还原 Next：' + part)
    files = [manifest_path, root / 'source.json', root / 'source' / f"wzm_bundle_{bundle['build']}.json",
             folder / 'base.nx', folder / 'arm.nx', root / 'AGENTS.md']
    return [p.relative_to(repo).as_posix() for p in files if p.is_file()]


def push(repo):
    def git(*args):
        return subprocess.check_output(['git', '-C', str(repo), *args], text=True).strip()
    if git('branch','--show-current') != 'main' or git('remote','get-url','--push','origin') not in (
            'git@github.com:BroNekoX/Open-WZM-Next-3.10.git','https://github.com/BroNekoX/Open-WZM-Next-3.10.git',
            'https://github.com/BroNekoX/Open-WZM-Next-3.10'):
        raise ValueError('请核对公开仓库 origin/main')
    m = verify_staged(repo, Path(paths.SPLITS))
    foreign_files = verify_foreign_staged(repo, Path(paths.SPLITS))
    folder = CHANNEL + '/' + m['version'].split('(')[0]
    files = [CHANNEL+'/version.json', folder+'/base.nx', folder+'/arm.nx', *public_sources(), *foreign_files]
    for old in ['updates/version.json', 'updates/v6.10.0/dev_body.lua', 'updates/v6.10.0/dev_page.lua', 'version.txt']:
        if git('ls-files','--',old) and not (repo / old).exists():
            files.append(old)
    git('add','-A','--',*files)
    if git('diff','--cached','--name-only','--',*files):
        git('commit','--only','-m','Nexter '+m['version'],'--',*files)
    git('push','origin','HEAD:main')
