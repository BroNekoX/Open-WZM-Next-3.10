# -*- coding: utf-8 -*-
"""统一离线门禁。出包前一条命令跑完全部静态校验，任何一项 FAIL 就不许出包。

    python tools/check.py            # 全部门禁（clean_base 拼装校验 + Lua 契约 + ABI + 单测）
    python tools/check.py --quick    # 只跑拼装校验（改一行 Lua 时的快回路，约 1 秒）
    python tools/check.py --no-unit  # 跳过单元测试

每一项都是独立进程：失败信息原样带出来，不吞、不降级。
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402

PY = sys.executable
results = []


def run(name, cmd, tail=6):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding='utf-8',
                       errors='replace', env=dict(os.environ, PYTHONIOENCODING='utf-8'))
    text = ((r.stdout or '') + (r.stderr or '')).strip()
    ok = r.returncode == 0
    lines = [l for l in text.splitlines() if l.strip()]
    results.append({'name': name, 'ok': ok, 'detail': '\n'.join(lines[-tail:]) or '(无输出)'})
    return ok


def baseline_matches_splits():
    """split 缓存必须就是从当前基线摊出来的，否则出包会混进别的底包。"""
    try:
        want = os.path.abspath(json.load(open(paths.BASELINE, encoding='utf-8'))['apks'])
    except (OSError, KeyError, ValueError) as e:
        results.append({'name': '基线指针', 'ok': False, 'detail': '%s: %s' % (type(e).__name__, e)})
        return
    have = ''
    try:
        have = open(os.path.join(paths.SPLITS, '.base'), encoding='utf-8').read().strip()
    except OSError:
        pass
    ok = have == want
    detail = have or '(缺 %s/.base)' % paths.SPLITS
    if not ok:
        detail += '\n缓存来自别的基线 → 先 python tools/clean_base.py extract 再 page'
    results.append({'name': 'split 缓存与基线一致', 'ok': ok, 'detail': detail})


def main():
    a = sys.argv[1:]
    quick = '--quick' in a
    print('[check] cwd=%s' % ROOT)
    if quick:
        run('拼装校验', [PY, 'tools/clean_base.py', 'check'])
    else:
        run('拼装校验', [PY, 'tools/clean_base.py', 'check'])
        run('Lua 契约（能编译 + _G 先写后读）', [PY, 'tests/lua/test_contract.py'])
        run('ABI 偏移与库哈希', [PY, 'tests/abi/verify_offsets.py'])
        baseline_matches_splits()
        if '--no-unit' not in a:
            run('Python 单测', [PY, '-m', 'unittest', 'discover', '-s', 'tests/python', '-p', 'test_*.py'])

    ok = all(r['ok'] for r in results)
    for r in results:
        print('%s %s' % ('PASS' if r['ok'] else 'FAIL', r['name']))
        for line in r['detail'].splitlines():
            print('     ' + line)
    print('RESULT ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
