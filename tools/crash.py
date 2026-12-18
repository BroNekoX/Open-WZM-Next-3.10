# -*- coding: utf-8 -*-
"""崩溃分诊：把 tombstone、引擎错误现场、harness 事件、启动状态串成一份报告。

    python tools/crash.py                 # 拉最近一次崩溃，写 reverse/crashes/reports/<时间>.md
    python tools/crash.py --log 300       # 额外用调试通道拉 harness 日志（游戏要在跑）
    python tools/crash.py addr 0x25f67a0  # 离线：这个地址在哪个函数、引用哪些字符串

符号化数据（ref/openwzm/.../work/analysis，由 .eh_frame_hdr 与 ADRP+ADD 交叉引用解出）：
  functions_310.csv    164k 个函数边界
  string_xrefs_310.csv 字符串 -> 引用它的函数
  libgame_310.symbols  已经人工确认的锚点名字
"""
import bisect
import csv
import json
import os
import re
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import lab  # noqa: E402
import paths  # noqa: E402

ANALYSIS = paths.ANALYSIS
SIGS = paths.SYMBOLS
REPORT_DIR = paths.CRASH_REPORTS

# 已经确认过的错误码。新确认一个就往这里加一条，别让下一个人再从零查。
KNOWN = {
    '10609': ('私人大厅规则配方写入（d118 已移除）。再现说明又有代码在写 recipe。',
              'grep src/ 里的 SetupMatchRulesRecipe / privateRecipe'),
    '72232': ('起图阶段引擎报错。配方、人数、BR 规则都已排除，看引擎栈的调用者。',
              '看报告里 crash-ctx 的 bt 与 caller；对照既有 0x47xxxx 段（Lua 桥）函数'),
}

_addrs = None
_sizes = None
_strings = None
_names = None


def load():
    global _addrs, _sizes, _strings, _names
    if _addrs is not None:
        return
    rows = []
    with open(os.path.join(ANALYSIS, 'functions_310.csv'), encoding='utf-8') as f:
        for r in csv.DictReader(f):
            rows.append((int(r['addr'], 16), int(r['size'])))
    rows.sort()
    _addrs = [a for a, _ in rows]
    _sizes = [s for _, s in rows]
    _strings = {}
    # 这份 CSV 是自写脚本生成的：字符串里的引号没有转义，csv 模块会拆错列，
    # 所以按「首字段 / 末字段」切，中间原样当字符串。
    with open(os.path.join(ANALYSIS, 'string_xrefs_310.csv'), encoding='utf-8') as f:
        next(f, None)
        for line in f:
            line = line.rstrip()
            if line.count(',') < 2:
                continue
            _, rest = line.split(',', 1)
            s, faddr = rest.rsplit(',', 1)
            if s.startswith('"') and s.endswith('"'):
                s = s[1:-1]
            _strings.setdefault(int(faddr, 16), []).append(s)
    _names = {}
    with open(SIGS, encoding='utf-8') as f:
        for line in f:
            if line.startswith('#') or not line.strip():
                continue
            parts = line.split()
            if len(parts) >= 2:
                _names[int(parts[0], 16)] = parts[1]


def resolve(off):
    load()
    i = bisect.bisect_right(_addrs, off) - 1
    if i < 0 or off >= _addrs[i] + _sizes[i]:
        return None
    start, size = _addrs[i], _sizes[i]
    return {
        'off': off,
        'func': start,
        'size': size,
        'delta': off - start,
        'name': _names.get(start),
        'strings': _strings.get(start, [])[:6],
    }


def fmt(off):
    r = resolve(off)
    if not r:
        return 'libgame+0x%x  <不在任何已知函数里>' % off
    s = 'libgame+0x%x  func 0x%x+0x%x (size %d)' % (off, r['func'], r['delta'], r['size'])
    if r['name']:
        s += '  [' + r['name'] + ']'
    if r['strings']:
        s += '\n        strings: ' + ' | '.join(x[:40] for x in r['strings'])
    return s


def _module(path):
    return path.split('!/')[-1].split('/')[-1]


def parse_tombstone(text):
    i = text.rfind('*** *** ***')
    if i < 0:
        return None
    block = text[i:]
    sig = re.search(r'signal (\d+) \(([^)]+)\)', block)
    fault = re.search(r'fault addr (0x[0-9a-f]+)', block)
    abort = re.search(r'Abort message: (.*)', block)
    frames = []
    for m in re.finditer(r'#(\d+)\s+pc\s+([0-9a-f]+)\s+(\S+)', block):
        frames.append({'n': int(m.group(1)), 'pc': int(m.group(2), 16), 'path': m.group(3)})
    stamp = STAMP.search(block)
    return {
        'signal': (int(sig.group(1)), sig.group(2)) if sig else None,
        'fault': fault.group(1) if fault else None,
        'abort': abort.group(1).strip() if abort else None,
        'frames': frames,
        'stamp': stamp.group(1) if stamp else None,
        'raw': clean_block(block).strip(),
    }


PREFIX = re.compile(r'^\d\d-\d\d\s+\d\d:\d\d:\d\d\.\d+\s+\d+\s+\d+\s+[A-Z] DEBUG\s*:\s?')
STAMP = re.compile(r'(\d\d-\d\d \d\d:\d\d:\d\d)\.\d+')


def clean_block(block):
    out = []
    for line in block.splitlines():
        out.append(PREFIX.sub('', line).rstrip())
    return '\n'.join(out)


def group_events(text, keep=2):
    """按会话（s）分组：崩溃前那次进程的事件才是现场，新会话的事件是重启后的。"""
    groups = []
    for line in text.splitlines():
        k = line.find('WZMLab')
        if k < 0:
            continue
        j = line.find('{', k)
        if j < 0:
            continue
        try:
            ev = json.loads(line[j:])
        except ValueError:
            continue
        s = ev.get('s')
        if not groups or groups[-1][0] != s:
            groups.append((s, []))
        groups[-1][1].append(line[j:])
    return groups[-keep:]


def collect(log_lines=0):
    data = {}
    for name, path in (('state', 'state.json'), ('ctx', 'crash-ctx.json')):
        raw = lab.shell('cat ' + lab.MEDIA + path + ' 2>/dev/null').strip()
        try:
            data[name] = json.loads(raw) if raw.startswith('{') else None
        except ValueError:
            data[name] = None
    data['crash'] = lab.adb('logcat', '-b', 'crash', '-d', '-v', 'threadtime').stdout or ''
    data['alog'] = lab.adb('logcat', '-d', '-s', 'WZMLab', '*:S', '-v', 'threadtime').stdout or ''
    if log_lines:
        doc = lab.cmd({'id': lab.new_id('c'), 'op': 'log', 'lines': log_lines}, 30)
        data['log'] = doc.get('result') if doc and doc.get('ok') else None
    return data


def report(data, ts):
    tb = parse_tombstone(data['crash'])
    ctx = data.get('ctx') or {}
    state = data.get('state') or {}
    lines = ['# 崩溃报告 ' + ts, '']

    boot_at = time.time() - state['ms'] / 1000.0 if state.get('ms') is not None else None
    stale = False
    if tb and tb['stamp'] and boot_at:
        crash_at = time.mktime(time.strptime('%d-%s' % (time.localtime().tm_year, tb['stamp']),
                                             '%Y-%m-%d %H:%M:%S'))
        stale = crash_at < boot_at - 5

    lines += ['## 判定', '']
    if tb:
        if tb['stamp']:
            lines.append('- 崩溃时间 ' + tb['stamp'] +
                         ('  **早于当前进程启动：这是上一次进程的崩溃**' if stale else ''))
        if tb['signal']:
            lines.append('- 信号 %s (%s)，故障地址 %s' % (tb['signal'][0], tb['signal'][1], tb['fault']))
        if tb['abort']:
            lines.append('- abort: ' + tb['abort'])
        if tb['frames']:
            f0 = tb['frames'][0]
            lines.append('- 崩溃点 ' + _module(f0['path']) + ' ' + fmt(f0['pc']).replace('\n', '\n  '))
    else:
        lines.append('- crash 缓冲区里没有 tombstone（不是原生崩溃，或已被新的一次覆盖）')

    msg = str(ctx.get('message', ''))
    if msg:
        lines += ['', '## 引擎错误（crash-ctx.json）', '',
                  '- message: ' + msg[:600],
                  '- severity %s line %s caller libgame+%s' % (ctx.get('severity'), ctx.get('line'), ctx.get('caller')),
                  '- 引擎栈:']
        for i, fr in enumerate(ctx.get('bt') or []):
            lines.append('  #%d %s' % (i, fmt(int(str(fr).lstrip('+'), 16)) if str(fr).startswith('+') else str(fr)))

    code = ''
    for k in KNOWN:
        if k in msg:
            code = k
            break
    if code:
        lines += ['', '## 已知原因', '', '- ' + KNOWN[code][0], '- 下一步: ' + KNOWN[code][1]]

    if tb and len(tb['frames']) > 1:
        lines += ['', '## 调用栈', '']
        for f in tb['frames'][:12]:
            lines.append('#%02d %s %s' % (f['n'], _module(f['path']),
                                          fmt(f['pc']) if 'libgame' in f['path'] else '0x%x' % f['pc']))

    lines += ['', '## harness 最后状态', '', '    ' + json.dumps(state, ensure_ascii=False)]

    tail = ctx.get('tail')
    if tail:
        lines += ['', '## 崩溃前最后 %d 条事件（crash-ctx.json）' % len(tail), '']
        for t in tail:
            lines.append('    ' + str(t)[:220])
    else:
        groups = group_events(data['alog'])
        if groups:
            lines += ['', '## 最后事件（按进程会话分组）', '']
            for s, evs in groups:
                lines.append('### 会话 %s' % s)
                for t in evs[-30:]:
                    lines.append('    ' + t[:220])
                lines.append('')

    if data.get('log'):
        lines += ['', '## harness 日志尾部', '', '    ' + '\n    '.join(str(data['log']).splitlines()[-40:])]

    if tb:
        lines += ['', '## tombstone', '', '    ' + '\n    '.join(tb['raw'].splitlines()[:40])]

    return '\n'.join(lines) + '\n'


def main():
    a = sys.argv[1:]
    if a and a[0] == 'addr':
        load()
        for x in a[1:]:
            print(fmt(int(x, 16)))
        return 0
    log_lines = int(a[a.index('--log') + 1]) if '--log' in a else 0
    ts = time.strftime('%Y-%m-%d %H:%M:%S')
    data = collect(log_lines)
    text = report(data, ts)
    os.makedirs(REPORT_DIR, exist_ok=True)
    path = os.path.join(REPORT_DIR, time.strftime('%Y%m%d-%H%M%S') + '.md')
    open(path, 'w', encoding='utf-8', newline='\n').write(text)
    head = text.split('## 调用栈')[0].split('## 最后')[0]
    print(head.strip())
    print('\n报告: ' + path)
    return 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main())
