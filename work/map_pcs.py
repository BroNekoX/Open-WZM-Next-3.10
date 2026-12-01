# -*- coding: utf-8 -*-
"""把回溯采样里的 PC 映射到 functions_310.csv 的函数起点，按命中次数排序。

用法:
  python tools/map_pcs.py samples.json        # {"0x7ab..": 12, ...}
  python tools/map_pcs.py -                    # 从 stdin 读同样的 JSON
"""
import bisect
import csv
import json
import sys

FUNCS = 'openwzm/Open-WZM-Next-3.10/work/analysis/functions_310.csv'


def load_funcs():
    rows = []
    with open(FUNCS, newline='') as f:
        r = csv.reader(f)
        next(r, None)
        for row in r:
            try:
                rows.append((int(row[0], 16), int(row[1])))
            except Exception:
                pass
    rows.sort()
    return rows


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else '-'
    raw = open(src).read() if src != '-' else sys.stdin.read()
    obj = json.loads(raw)
    if isinstance(obj, dict) and 'samples' in obj:
        obj = obj['samples']
    funcs = load_funcs()
    starts = [a for a, _ in funcs]
    agg = {}
    for k, v in obj.items():
        if k.startswith('h_'):
            continue
        try:
            pc = int(k, 16)
        except Exception:
            continue
        j = bisect.bisect_right(starts, pc) - 1
        if j < 0:
            continue
        base, size = funcs[j]
        if pc >= base + size + 4:      # 不落在函数体内
            key = ('<no-func>', pc)
            agg[key] = agg.get(key, 0) + v
            continue
        agg[(base, size)] = agg.get((base, size), 0) + v
    print('distinct funcs: %d' % len(agg))
    tot = sum(agg.values()) or 1
    for (base, size), n in sorted(agg.items(), key=lambda x: -x[1])[:20]:
        if base == '<no-func>':
            print('  0x%-12x  %6d  %5.1f%%' % (size, n, 100.0 * n / tot))
        else:
            print('  func=0x%-10x size=%-6d %6d  %5.1f%%' % (base, size, n, 100.0 * n / tot))


if __name__ == '__main__':
    main()