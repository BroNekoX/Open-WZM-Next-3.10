# -*- coding: utf-8 -*-
"""帧时间测量（present 时序）。把「快了多少」量出来，而不是猜。

    python tools/perf.py list                 列出当前 layer（找名字用）
    python tools/perf.py present [秒数]        SurfaceFlinger present 时间戳 -> fps / p50 / p95 / 抖动
    python tools/perf.py swappy [秒数]         logcat 里的 Swappy CPU/GPU 帧时间（有就打）
    python tools/perf.py selftest              纯函数自测（不需要设备）

为什么用它：reverse/优化性能.md 的 P0 是「先测再改」。引擎自己的 Swappy 统计要么没开、
要么被 labfps 的限帧覆盖；SurfaceFlinger 的 present 时间戳是「这一帧真的上屏」的时刻，
与引擎内部计时无关 —— 这是不改游戏代码就能拿到的地面真值。

输出永远是一段 JSON（字段见 stats()），可以直接存下来做 A/B 对比：

    python tools/perf.py present 20 > work/tmp/perf-before.json
    ... 改一个档位 ...
    python tools/perf.py present 20 > work/tmp/perf-after.json

口径：
  * 帧间隔 = present 时间戳的一阶差分；p50/p95 用的就是它（毫秒）。
  * jank  = 间隔 > 1.5 x 刷新周期；big jank = 间隔 > 2.5 x 刷新周期。
  * 刷新周期优先取 --latency 第一行（SurfaceFlinger 报的），没有就用间隔中位数。
  * 只统计真正 present 过的帧（SurfaceFlinger 对未上屏的帧写 INT64_MAX）。
"""
import json
import os
import re
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PKG = 'com.activision.callofduty.wzm310x'
INVALID = (1 << 63) - 1          # SurfaceFlinger 用来标记「还没上屏」的帧


def adb(*args, timeout=120):
    import paths
    cmd = [paths.ADB] + list(args)
    return subprocess.run(cmd, capture_output=True, encoding='utf-8', errors='replace', timeout=timeout)


def serial():
    """第一台在线设备（和设备在多台之间切换时一致用一个）。"""
    out = subprocess.run([os.path.join(ROOT, "tools", "bin", "platform-tools", "adb.exe"), "devices"],
                         capture_output=True, encoding='utf-8', errors='replace').stdout or ''
    for line in out.splitlines()[1:]:
        if '\tdevice' in line:
            return line.split('\t')[0].strip()
    return ''


def shell(cmd, timeout=120):
    s = serial()
    if not s:
        raise SystemExit('no device: 插上手机并允许 USB 调试')
    return adb('-s', s, 'shell', cmd, timeout=timeout).stdout or ''


def parse_latency(text):
    """dumpsys SurfaceFlinger --latency 的输出 -> (refresh_ns, [(desired, actual, ready)])。

    第一行是刷新周期（纳秒）；之后每行三列：desired / actual / ready。actual 为 INT64_MAX
    表示这一帧还没上屏 —— 丢掉，不然会把「等待」算成一次卡顿。
    """
    refresh = 0
    rows = []
    seen_header = False
    for raw in text.splitlines():
        parts = raw.split()
        if not parts:
            continue
        if not seen_header and len(parts) == 1:
            try:
                refresh = int(parts[0])
                seen_header = True
                continue
            except ValueError:
                pass
        if len(parts) != 3:
            continue
        try:
            vals = tuple(int(x) for x in parts)
        except ValueError:
            continue
        seen_header = True
        if vals[1] <= 0 or vals[1] >= INVALID:
            continue
        rows.append(vals)
    return refresh, rows


def percentile(sorted_vals, q):
    """最近秩（nearest-rank），不插值：样本少时也不造出没有的数字。"""
    if not sorted_vals:
        return 0.0
    k = int(round(q * (len(sorted_vals) - 1)))
    k = max(0, min(len(sorted_vals) - 1, k))
    return float(sorted_vals[k])


def stats(actual_ns, refresh_ns=0):
    """present 时间戳（纳秒，可乱序）-> 帧时间统计。空输入返回 frames=0 的零值。"""
    ts = sorted(int(x) for x in actual_ns if int(x) > 0)
    out = {'frames': len(ts), 'seconds': 0.0, 'fps': 0.0, 'p50_ms': 0.0, 'p95_ms': 0.0,
           'p99_ms': 0.0, 'max_ms': 0.0, 'jank_pct': 0.0, 'big_jank_pct': 0.0, 'refresh_hz': 0.0}
    if len(ts) < 2:
        return out
    span_ns = ts[-1] - ts[0]
    if span_ns <= 0:
        return out
    iv = sorted(float(b - a) / 1e6 for a, b in zip(ts, ts[1:]) if b > a)
    if not iv:
        return out
    # 刷新周期：优先用 SurfaceFlinger 报的；没有就取间隔中位数（对 60/120 Hz 都成立）
    frame_ns = int(refresh_ns) if int(refresh_ns) > 0 else int(percentile(iv, 0.5) * 1e6)
    frame_ms = float(frame_ns) / 1e6
    jank = sum(1 for v in iv if v > frame_ms * 1.5)
    big = sum(1 for v in iv if v > frame_ms * 2.5)
    out.update({
        'seconds': span_ns / 1e9,
        'fps': (len(ts) - 1) * 1e9 / span_ns,
        'p50_ms': percentile(iv, 0.5),
        'p95_ms': percentile(iv, 0.95),
        'p99_ms': percentile(iv, 0.99),
        'max_ms': iv[-1],
        'jank_pct': 100.0 * jank / len(iv),
        'big_jank_pct': 100.0 * big / len(iv),
        'refresh_hz': 1e9 / frame_ns,
    })
    return out


SWAPPY_RE = re.compile(r'(CPU|GPU) frame time[: =]+([0-9]+(?:\.[0-9]+)?)', re.I)


def parse_swappy(text):
    """logcat 文本里的 Swappy 帧时间 -> {cpu_ms: [...], gpu_ms: [...]}（没开统计就是空的）。"""
    out = {'cpu_ms': [], 'gpu_ms': []}
    for line in text.splitlines():
        for kind, val in SWAPPY_RE.findall(line):
            out['cpu_ms' if kind.upper() == 'CPU' else 'gpu_ms'].append(float(val))
    return out


def find_layer():
    """找游戏那条 present 队列：优先 SurfaceView（画面本体），否则退回包名那一行。"""
    text = shell('dumpsys SurfaceFlinger --list')
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    cands = [l for l in lines if PKG in l]
    sv = [l for l in cands if 'SurfaceView' in l]
    return (sv or cands or [''])[0]


def present(seconds):
    layer = find_layer()
    if not layer:
        return {'ok': False, 'why': 'no layer for ' + PKG + ' (game not running?)'}
    q = layer.replace("'", '')
    shell("dumpsys SurfaceFlinger --latency-clear '%s'" % q)
    time.sleep(max(0.5, float(seconds)))
    text = shell("dumpsys SurfaceFlinger --latency '%s'" % q)
    if 'Permission Denial' in text or 'could not' in text.lower():
        return {'ok': False, 'why': text.strip()[:200], 'layer': layer}
    refresh, rows = parse_latency(text)
    res = stats([r[1] for r in rows], refresh)
    res.update({'ok': True, 'layer': layer})
    return res


def swappy(seconds):
    shell('logcat -c')
    time.sleep(max(0.5, float(seconds)))
    s = serial()
    text = adb('-s', s, 'logcat', '-d', '-s', 'Swappy:V', 'Swappy*:V', timeout=120).stdout or ''
    got = parse_swappy(text)
    out = {'ok': True, 'lines': len(text.splitlines())}
    for key, name in (('cpu_ms', 'cpu'), ('gpu_ms', 'gpu')):
        vals = sorted(got[key])
        out[name + '_n'] = len(vals)
        out[name + '_p50_ms'] = percentile(vals, 0.5)
        out[name + '_p95_ms'] = percentile(vals, 0.95)
    if not got['cpu_ms'] and not got['gpu_ms']:
        out['why'] = 'logcat 里没有 Swappy 帧时间（SwappyVk_enableStats 未开，或 logcat 被过滤）'
    return out


def _selftest():
    ok = 0
    # 60 Hz，10 帧整（16.667 ms），第 5 帧后多等了 33.3 ms（一次 big jank）
    base = 1_000_000_000
    frame = 16_666_667
    ts = [base + i * frame for i in range(6)] + [base + 6 * frame + 33_333_334] + [base + 7 * frame + 33_333_334 + (i + 1) * frame for i in range(4)]
    text = str(frame) + '\n' + '\n'.join('1 %d 2' % t for t in ts)
    refresh, rows = parse_latency(text)
    assert refresh == frame, refresh
    assert len(rows) == len(ts), len(rows)
    st = stats([r[1] for r in rows], refresh)
    assert st['frames'] == len(ts), st
    assert abs(st['p50_ms'] - 16.6666) < 0.01, st['p50_ms']
    ok += 1
    # 未上屏的帧（INT64_MAX）必须丢掉，不参与统计
    text2 = str(frame) + '\n' + '\n'.join('1 %d 2' % t for t in ts[:3] + [INVALID] + ts[3:])
    _, rows2 = parse_latency(text2)
    assert len(rows2) == len(ts), len(rows2)
    ok += 1
    # 空输入 / 单帧：不炸，frames 按实际
    assert stats([], 0)['frames'] == 0
    assert stats([123], 0)['frames'] == 1
    ok += 1
    # p50 随输入单调（最近秩口径：样本翻倍不会更小）
    a = stats(ts, frame)['p50_ms']
    b = stats(ts + [ts[-1] + frame], frame)['p50_ms']
    assert b >= a - 1e-9, (a, b)
    ok += 1
    # Swappy 解析：两种写法都要认，没数据就是空表
    got = parse_swappy('I Swappy: CPU frame time: 3.5ms\nW Swappy: GPU frame time = 7')
    assert got['cpu_ms'] == [3.5], got
    assert got['gpu_ms'] == [7.0], got
    assert parse_swappy('nothing here') == {'cpu_ms': [], 'gpu_ms': []}
    ok += 1
    print(json.dumps({'ok': True, 'checks': ok}))
    return 0


def main():
    a = sys.argv[1:]
    if not a or a[0] in ('-h', '--help'):
        print(__doc__)
        return 0
    os.chdir(ROOT)
    if a[0] == 'selftest':
        return _selftest()
    if a[0] == 'list':
        print(shell('dumpsys SurfaceFlinger --list'))
        return 0
    if a[0] == 'present':
        print(json.dumps(present(a[1] if len(a) > 1 else 20), indent=1, ensure_ascii=False))
        return 0
    if a[0] == 'swappy':
        print(json.dumps(swappy(a[1] if len(a) > 1 else 10), indent=1, ensure_ascii=False))
        return 0
    sys.exit('unknown op ' + a[0])


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())