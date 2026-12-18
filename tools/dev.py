# -*- coding: utf-8 -*-
"""开发热更：改 Lua 不用出包。

    python tools/dev.py run           # 推 src/lua/*.lua -> 重启 -> 等 boot-ok -> 摘要
    python tools/dev.py push          # 只推（先本地编译检查）
    python tools/dev.py restart       # 只重启并等 boot-ok（--seconds N）
    python tools/dev.py state         # 打印 state.json
    python tools/dev.py log [lines]   # harness 日志尾部
    python tools/dev.py crash         # 崩溃分诊（tools/crash.py）
    python tools/dev.py install       # 用 work/splits 覆盖安装
    python tools/dev.py clean         # 删掉热更文件，恢复走内联源码（出包回归前必须做）

原理：harness 启动时如果发现 media 目录里有 dev_body.lua / dev_page.lua，
就用文件内容替代内联的引导体与页面源码（发布包没有这两个文件，行为不变）。
所以改菜单/状态机/人机/规则这类 Lua 逻辑，一次循环约 1 分钟，不用 2.1 GB 重装。
"""
import json
import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import lab  # noqa: E402
import paths  # noqa: E402
import clean_base  # noqa: E402

FILES = ((paths.BODY_LUA, 'dev_body.lua'), (paths.PAGE_LUA, 'dev_page.lua'))


def source_of(src):
    """page 与 body 都是源码切片拼接，热更推的必须是拼好的整份文本。"""
    if src.endswith('lab_page.lua'):
        return clean_base.page_source()
    if src.endswith('lab_boot.lua'):
        return clean_base.boot_source()
    return open(src, encoding='utf-8').read()


def compile_check():
    try:
        import lupa
    except ImportError:
        return True
    lua = lupa.LuaRuntime()
    for src, _ in FILES:
        text = source_of(src)
        try:
            lua.compile(text)
        except Exception as e:
            print('[dev] %s 编译失败: %s' % (src, e))
            return False
    return True


def push():
    if not compile_check():
        return 1
    tmp = os.path.join(paths.TMP, 'dev')
    os.makedirs(tmp, exist_ok=True)
    for src, dst in FILES:
        # body/page 都是多文件拼接：先落到 work/tmp/dev 再推，源文件本身不再单独存在。
        p = src
        if src.endswith(('lab_page.lua', 'lab_boot.lua')):
            p = os.path.join(tmp, dst)
            open(p, 'w', encoding='utf-8', newline='').write(source_of(src))
        lab.push(p, lab.MEDIA + dst)
    print('[dev] 已推: ' + ', '.join(d for _, d in FILES))
    return 0


def read_state():
    raw = lab.shell('cat ' + lab.MEDIA + 'state.json 2>/dev/null').strip()
    try:
        return json.loads(raw) if raw.startswith('{') else None
    except ValueError:
        return None


def restart(seconds=240):
    lab.shell('rm -f ' + lab.MEDIA + 'state.json ' + lab.MEDIA + 'crash-ctx.json')
    lab.shell('am force-stop ' + lab.PKG)
    lab.shell('am start -n %s/com.activision.game.MainActivity' % lab.PKG)
    print('[dev] 重启，等 boot-ok（最多 %ds）...' % seconds)
    t0 = time.time()
    last = None
    while time.time() - t0 < seconds:
        time.sleep(2)
        st = read_state()
        if st:
            last = st
            if st.get('booted'):
                print('[dev] %.0fs boot-ok dev=%s r=%s' % (time.time() - t0, st.get('dev'), st.get('r')))
                return 0
        if int(time.time() - t0) % 20 < 2:
            print('  %.0fs %s' % (time.time() - t0, json.dumps(last, ensure_ascii=False) if last else 'no state'))
    print('[dev] 超时。最后状态: ' + (json.dumps(last, ensure_ascii=False) if last else '无'))
    if last and not last.get('dev'):
        print('[dev] state 里 dev=false：这一版 harness 还没有热更通道，先出一次包。')
    log = lab.adb('logcat', '-d', '-s', 'WZMLab', '*:S', '-v', 'brief').stdout or ''
    print('\n'.join(log.splitlines()[-12:]))
    return 1


def main():
    a = sys.argv[1:]
    # 无参数不能默认 run：那会直接推文件并重启游戏。只打印用法。
    op = a[0] if a else ''
    if op == 'push':
        return push()
    if op == 'restart':
        return restart(int(a[a.index('--seconds') + 1]) if '--seconds' in a else 240)
    if op == 'state':
        print(json.dumps(read_state(), ensure_ascii=False, indent=1))
        return 0
    if op == 'log':
        n = a[1] if len(a) > 1 and a[1].isdigit() else '60'
        return subprocess.call([sys.executable, 'tools/lab.py', 'log', n])
    if op == 'crash':
        return subprocess.call([sys.executable, 'tools/crash.py'] + a[1:])
    if op == 'clean':
        lab.shell('rm -f ' + lab.MEDIA + 'dev_body.lua ' + lab.MEDIA + 'dev_page.lua')
        print('[dev] 已删除热更文件，下次启动走内联源码；重启后 state.json 的 dev 应为 false')
        return 0
    if op == 'install':
        for cmd in ([sys.executable, 'tools/lab.py', 'install', paths.SPLITS],):
            return subprocess.call(cmd)
    if op == 'run':
        rc = push()
        if rc:
            return rc
        return restart(int(a[a.index('--seconds') + 1]) if '--seconds' in a else 240)
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
