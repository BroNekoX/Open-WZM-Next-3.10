# -*- coding: utf-8 -*-
"""只替换发布包里的 harness，其余 split 原样搬运。

    # 正常出包不要直接调本脚本：python tools/pack.py <ver> --release 会做同样的组装，
    # 但先过门禁、再核对 split 缓存来自哪个基线、最后回读产物核对 harness。
    python tools/pack.py v6.0.0-Beta3 --release

    # 只更新 arm.apk（开发用，约 5 秒）：split 摊在 unpacked/splits/ 里，安装直接用它
    python tools/repack_harness.py <base.apks> unpacked/harness/current.js --splits unpacked/splits

底层约定：base / asset / en / xx 逐字节搬运，只重签 arm split
（lib/arm64-v8a/liblab.startup.so 换成新 harness）、必要时重签 base split（换启动页 / maxSdk）。
签名密钥是 dist/keys/wzm.keystore；工具链是 tools/bin/android-14。
"""
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import time
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402

BT = paths.BUILD_TOOLS
JAVA = r'C:\Program Files\Java\jdk-21\bin\java.exe'
if not os.path.exists(JAVA):
    JAVA = shutil.which('java') or 'java'
APKSIGNER = os.path.join(BT, 'lib', 'apksigner.jar')
ZIPALIGN = os.path.join(BT, 'zipalign.exe')
KS = paths.KEYSTORE
KS_PASS = 'wzm123456'
ALIAS = 'wzm'
ARM_ENTRY = 'lib/arm64-v8a/liblab.startup.so'
# 注意：liblab.original.so / liblab.clean.so 看着像构建残留，其实运行时要用 ——
# harness 在 /proc/self/maps 里找到 liblab.so 后，按名字换出这两个文件
# （labOriginalImage / labOriginalNativeELF），删掉就进不了游戏（d113 实测）。
DROP_ENTRIES = ()
# Android 17（API 37）会拒绝 maxSdkVersion < 37 的包。基线里没有这个属性就不用动；
# 有就改成 37（等价于「不限上界」），并重签 base split —— 五个分包必须同一把钥匙。
MAX_SDK = 37
SPLITS = ('base.apk', 'arm.apk', 'asset.apk', 'en.apk', 'xx.apk')
MARK = '.base'
ALIGN_SO = 4096
ALIGN_REST = 4


def run(args):
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(' '.join(map(str, args))[:200] + '\n' + (r.stdout + r.stderr)[-1500:])


def axml_strings(data):
    """二进制 AXML 的字符串池。UTF-8 池有两段长度，取第二段当字节数。"""
    u16 = lambda o: struct.unpack_from('<H', data, o)[0]
    u32 = lambda o: struct.unpack_from('<I', data, o)[0]
    out, off = [], 8
    while off + 8 <= len(data):
        t, sz = u16(off), u32(off + 4)
        if sz == 0:
            break
        if t == 1:
            cnt, flags, so = u32(off + 8), u32(off + 16), u32(off + 20)
            utf8 = bool(flags & 0x100)
            base = off + 8 + so
            for i in range(cnt):
                p = base + u32(off + 28 + i * 4)
                if utf8:
                    n = data[p]; p += 1
                    if n & 0x80:
                        n = ((n & 0x7f) << 8) | data[p]; p += 1
                    m = data[p]; p += 1
                    if m & 0x80:
                        m = ((m & 0x7f) << 8) | data[p]; p += 1
                    out.append(bytes(data[p:p + m]).decode('utf-8', 'replace'))
                else:
                    n = u16(p); p += 2
                    if n & 0x8000:
                        n = ((n & 0x7fff) << 16) | u16(p); p += 2
                    out.append(bytes(data[p:p + n * 2]).decode('utf-16-le', 'replace'))
        off += sz
    return out


def patch_max_sdk(axml, want=MAX_SDK):
    """返回 (新字节, 旧值或 None)。没有 maxSdkVersion 就原样返回。"""
    strings = axml_strings(axml)
    if 'maxSdkVersion' not in strings:
        return bytes(axml), None
    target = strings.index('maxSdkVersion')
    u16 = lambda o: struct.unpack_from('<H', axml, o)[0]
    u32 = lambda o: struct.unpack_from('<I', axml, o)[0]
    out, off = bytearray(axml), 8
    old = None
    while off + 8 <= len(axml):
        t, sz = u16(off), u32(off + 4)
        if sz == 0:
            break
        if t == 0x102:  # RES_XML_START_ELEMENT_TYPE
            cnt, astart, asize = u16(off + 28), u16(off + 24), u16(off + 26)
            ap = off + 16 + astart
            for i in range(cnt):
                p = ap + i * asize
                if u32(p + 4) == target:
                    old = u32(p + 16)
                    struct.pack_into('<I', out, p + 16, want)
        off += sz
    return bytes(out), old


def aligned_info(zf, name, dt, align):
    """zip 条目数据按 align 对齐（等价 zipalign -p -f 4）。
    zipfile 没有对齐选项，这里补一个 0xd935 的 padding extra 字段把数据顶到边界，
    省掉 zipalign 对 345 MB 文件的又一遍读写。"""
    zi = zipfile.ZipInfo(name, date_time=dt or (1980, 1, 1, 0, 0, 0))
    zi.compress_type = zipfile.ZIP_STORED
    nlen = len(name.encode('utf-8'))
    off = zf.fp.tell()
    pad = (align - ((off + 30 + nlen + 4) % align)) % align
    zi.extra = struct.pack('<HH', 0xd935, pad) + b'\x00' * pad
    return zi


def rebuild_apk(raw, entry, new_data):
    """按原条目顺序重建 apk，保留压缩方式，丢掉 META-INF（重签会补回来）。"""
    src = zipfile.ZipFile(io.BytesIO(raw))
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w') as zo:
        for info in src.infolist():
            if info.filename.startswith('META-INF/'):
                continue
            data = new_data if info.filename == entry else src.read(info.filename)
            zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
            zi.compress_type = info.compress_type
            zi.external_attr = info.external_attr
            zo.writestr(zi, data)
    return buf.getvalue()


def sign(path, out, verify):
    run([JAVA, '-jar', APKSIGNER, 'sign', '--ks', KS, '--ks-pass', 'pass:' + KS_PASS,
         '--key-pass', 'pass:' + KS_PASS, '--ks-key-alias', ALIAS, '--min-sdk-version', '29',
         '--v1-signing-enabled', 'false', '--v2-signing-enabled', 'true',
         '--v3-signing-enabled', 'true', '--out', out, path])
    # apksigner 顺手写一个 v4 的 .idsig（只有 adb install 增量安装才用），我们不装增量包，
    # 留着只会让 work/tmp 和 splits 目录看起来像有脏东西。
    idsig = out + '.idsig'
    if os.path.exists(idsig):
        os.remove(idsig)
    if verify:
        run([JAVA, '-jar', APKSIGNER, 'verify', '--min-sdk-version', '29', out])
    return out


def build_arm(arm_src, data, tmp, verify):
    """arm.apk 只换 harness 一个条目：对齐写入，丢掉旧签名，然后重签一次。"""
    t0 = time.time()
    arm_new = os.path.join(tmp, 'arm_new.apk')
    n = 0
    with zipfile.ZipFile(arm_src) as zin, zipfile.ZipFile(arm_new, 'w', zipfile.ZIP_STORED) as zout:
        for info in zin.infolist():
            if info.filename.startswith('META-INF/') or info.filename in DROP_ENTRIES:
                continue
            align = ALIGN_SO if info.filename.endswith('.so') else ALIGN_REST
            zi = aligned_info(zout, info.filename, info.date_time, align)
            zi.external_attr = info.external_attr
            if info.filename == ARM_ENTRY:
                zout.writestr(zi, data)
                n += 1
            else:
                with zin.open(info.filename) as src, zout.open(zi, 'w') as dst:
                    shutil.copyfileobj(src, dst, 1 << 22)
    if not n:
        sys.exit('arm split has no ' + ARM_ENTRY)
    with zipfile.ZipFile(arm_new) as chk:
        bad = chk.testzip()
        if bad:
            sys.exit('rebuilt arm is corrupt at ' + bad)
    out = os.path.join(tmp, 'arm_signed.apk')
    sign(arm_new, out, verify)
    os.remove(arm_new)
    print('[repack] arm %s bytes, %.1fs%s' % (format(os.path.getsize(out), ','), time.time() - t0,
                                              '' if verify else ' (未验签)'))
    return out


def ensure_splits(apks, d):
    """把基线里的 5 个 split 摊进目录一次；之后每次只换 arm.apk。
    返回 True 表示这次重新摊过。"""
    want = os.path.abspath(apks)
    try:
        have = open(os.path.join(d, MARK), encoding='utf-8').read().strip()
    except OSError:
        have = ''
    missing = [n for n in SPLITS if not os.path.exists(os.path.join(d, n))]
    if have == want and not missing:
        return False
    os.makedirs(d, exist_ok=True)
    tmp = os.path.join(paths.TMP, 'splits')
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp, exist_ok=True)
    with zipfile.ZipFile(apks) as z:
        names = set(z.namelist())
        lost = [n for n in SPLITS if n not in names]
        if lost:
            sys.exit('基线缺少 split: ' + ', '.join(lost))
        print('[repack] 摊 split <- ' + apks)
        for n in SPLITS:
            dst = os.path.join(d, n)
            if n == 'base.apk':
                raw = z.read(n)
                bz = zipfile.ZipFile(io.BytesIO(raw))
                new_axml, old = patch_max_sdk(bz.read('AndroidManifest.xml'))
                if old is not None and old < MAX_SDK:
                    print('[repack] base maxSdkVersion %d -> %d' % (old, MAX_SDK))
                    p = os.path.join(tmp, 'base_new.apk')
                    open(p, 'wb').write(rebuild_apk(raw, 'AndroidManifest.xml', new_axml))
                    sign(p, dst + '.tmp', True)
                    os.replace(dst + '.tmp', dst)
                    continue
            tmpf = dst + '.tmp'
            with z.open(n) as s, open(tmpf, 'wb') as o:
                shutil.copyfileobj(s, o, 1 << 22)
            os.replace(tmpf, dst)
            print('  = %s (%s bytes)' % (n, format(os.path.getsize(dst), ',')))
    open(os.path.join(d, MARK), 'w', encoding='utf-8').write(want + '\n')
    shutil.rmtree(tmp, ignore_errors=True)
    return True


def make_splits(apks, harness, d, verify):
    data = open(harness, 'rb').read()
    print('[repack] harness %s bytes -> %s' % (format(len(data), ','), ARM_ENTRY))
    ensure_splits(apks, d)
    tmp = os.path.join(paths.TMP, 'repack')
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp, exist_ok=True)
    arm = os.path.join(d, 'arm.apk')
    signed = build_arm(arm, data, tmp, verify)
    os.replace(signed, arm)
    shutil.rmtree(tmp, ignore_errors=True)
    print('[repack] splits 就绪: %s' % d)
    return d


def zip_splits(d, out):
    """把已经就绪的 5 个 split 打成一个 .apks 容器（不重摊、不重签）。

    调用方必须保证 d 就是当前产物：tools/pack.py 会先跑 clean_base 的拼装校验并核对
    `d/.base` 与 abi/baseline.json 一致，所以这里只做容器组装，不做任何猜测。
    """
    os.makedirs(os.path.dirname(out) or '.', exist_ok=True)
    t0 = time.time()
    if os.path.exists(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_STORED) as zo:
        for n in SPLITS:
            p = os.path.join(d, n)
            if not os.path.exists(p):
                sys.exit('缺少 split: ' + p)
            zo.write(p, n)
            print('  + %s (%s bytes)' % (n, format(os.path.getsize(p), ',')))
    print('[repack] -> %s (%s bytes, %.1fs)' % (out, format(os.path.getsize(out), ','), time.time() - t0))
    return out


def make_apks(apks, harness, out, verify):
    # 出包只是把已经就绪的 5 个 split 打成一个容器，不再重摊一遍
    d = paths.SPLITS
    make_splits(apks, harness, d, verify)
    return zip_splits(d, out)


def main():
    a = sys.argv[1:]
    if len(a) < 3:
        sys.exit('usage: repack_harness.py <base.apks> <harness.js> <out.apks>|--splits DIR [--no-verify]')
    apks, harness = a[0], a[1]
    for p in (apks, harness):
        if not os.path.exists(p):
            sys.exit('missing ' + p)
    verify = '--no-verify' not in a
    if '--splits' in a:
        d = a[a.index('--splits') + 1]
        make_splits(apks, harness, d, verify)
    else:
        out = a[2]
        make_apks(apks, harness, out, verify)


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
