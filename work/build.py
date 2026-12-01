# -*- coding: utf-8 -*-
"""以「上一版正式包」为基线，只换 harness，其它 split 逐字节搬运。

    python work/build.py release/v4.1/WZM3.10-Next-CN-v4.1b.apks \
        work/cn/lab_startup.js work/out/next.apks

为什么不再用老的 build.py 路线（work/cn/base.apk.orig + index_v31.html）：
那是 v3.x 时代的解包缓存。拿它出包会把 4.1b 的新启动页/新资源换回旧页，
装上去就是「改了东西但界面还是老样子」。现在唯一的基线是上一版正式 .apks。

只重签 arm split（lib/arm64-v8a/liblab.startup.so 换成新的 harness），
base / asset / en / xx 原样复制，所以就地升级能保留数据。

环境变量（都有默认值，仓库里不带任何密钥）：
    WZM_BUILD_TOOLS  build-tools 目录（含 lib/apksigner.jar 与 zipalign.exe）
    WZM_KS / WZM_KS_PASS / WZM_KS_ALIAS  你自己的签名密钥
"""
import os
import shutil
import subprocess
import sys
import zipfile

BT = os.environ.get('WZM_BUILD_TOOLS') or 'work/tools/android-14'
JAVA = r'C:\Program Files\Java\jdk-21\bin\java.exe'
if not os.path.exists(JAVA):
    JAVA = shutil.which('java') or 'java'
APKSIGNER = os.path.join(BT, 'lib', 'apksigner.jar')
ZIPALIGN = os.path.join(BT, 'zipalign.exe')
KS = os.environ.get('WZM_KS') or 'release/wzm.keystore'
KS_PASS = os.environ.get('WZM_KS_PASS') or ''
ALIAS = os.environ.get('WZM_KS_ALIAS') or 'wzm'
ARM_ENTRY = 'lib/arm64-v8a/liblab.startup.so'


def run(args):
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(' '.join(map(str, args))[:200] + '\n' + (r.stdout + r.stderr)[-1500:])


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    apks, harness, out = sys.argv[1], sys.argv[2], sys.argv[3]
    for p in (apks, harness):
        if not os.path.exists(p):
            sys.exit('missing ' + p)
    data = open(harness, 'rb').read()
    print('harness %s bytes -> %s' % (format(len(data), ','), ARM_ENTRY))
    # 用仓库内的临时目录：系统 %TEMP% 的 8.3 短路径会让 zipalign 打不开输入
    tmp = os.path.join('work', 'tmp', 'repack')
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp, exist_ok=True)
    arm_new = os.path.join(tmp, 'arm_new.apk')
    arm_signed = os.path.join(tmp, 'arm_signed.apk')
    try:
        with zipfile.ZipFile(apks) as z:
            names = [i.filename for i in z.infolist()]
            print('baseline splits: ' + ', '.join(names))
            if 'arm.apk' not in names:
                sys.exit('baseline has no arm.apk')
            arm_src = os.path.join(tmp, 'arm_src.apk')
            with z.open('arm.apk') as s, open(arm_src, 'wb') as d:
                shutil.copyfileobj(s, d, 1 << 22)
        n = 0
        with zipfile.ZipFile(arm_src) as zin, zipfile.ZipFile(arm_new, 'w', zipfile.ZIP_STORED) as zout:
            for info in zin.infolist():
                if info.filename.startswith('META-INF/'):
                    continue
                if info.filename == ARM_ENTRY:
                    zout.writestr(info.filename, data)
                    n += 1
                else:
                    zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                    zi.compress_type = zipfile.ZIP_STORED
                    zi.external_attr = info.external_attr
                    zout.writestr(zi, zin.read(info.filename))
        if not n:
            sys.exit('arm split has no ' + ARM_ENTRY)
        with zipfile.ZipFile(arm_new) as chk:
            bad = chk.testzip()
            if bad:
                sys.exit('rebuilt arm is corrupt at ' + bad)
            print('arm rebuilt: %d entries, %s bytes' % (len(chk.namelist()), format(os.path.getsize(arm_new), ',')))
        aligned = arm_new + '.zipaligned'
        run([ZIPALIGN, '-p', '-f', '4', arm_new, aligned])
        run([JAVA, '-jar', APKSIGNER, 'sign', '--ks', KS, '--ks-pass', 'pass:' + KS_PASS,
             '--key-pass', 'pass:' + KS_PASS, '--ks-key-alias', ALIAS, '--min-sdk-version', '29',
             '--v1-signing-enabled', 'false', '--v2-signing-enabled', 'true',
             '--v3-signing-enabled', 'true', '--out', arm_signed, aligned])
        run([JAVA, '-jar', APKSIGNER, 'verify', '--min-sdk-version', '29', arm_signed])
        print('arm signed: %s bytes' % format(os.path.getsize(arm_signed), ','))
        if os.path.exists(out):
            os.remove(out)
        with zipfile.ZipFile(apks) as zin, zipfile.ZipFile(out, 'w', zipfile.ZIP_STORED) as zout:
            for info in zin.infolist():
                if info.filename == 'arm.apk':
                    zout.write(arm_signed, 'arm.apk')
                    print('  + arm.apk (rebuilt)')
                else:
                    with zin.open(info.filename) as s, zout.open(info.filename, 'w') as d:
                        shutil.copyfileobj(s, d, 1 << 22)
                    print('  = %s (copied)' % info.filename)
        print('-> %s (%s bytes)' % (out, format(os.path.getsize(out), ',')))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
