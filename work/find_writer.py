# -*- coding: utf-8 -*-
"""找出「谁写了 libgame+0xb7e0958」——那是 UI Lua 状态的全局槽位。

思路：ADRP+STR 立即数扫描（不依赖符号）。
  1. 线性扫 .text，只匹配 ADRP 编码（mask 0x9F000000 == 0x90000000），算出目标页；
  2. 目标页等于 0xb7e0958 所在页时，看后面 1~4 条指令里有没有 STR/STUR,
     且立即数偏移 == 0xb7e0958 & 0xfff；
  3. 用 analysis/functions_310.csv 把命中地址映射到函数起点。

用法: python tools/find_writer.py [addr_hex]   (默认 0xb7e0958)
"""
import csv
import os
import struct
import sys

SO = 'work/libs/libgame.so'
FUNCS = 'openwzm/Open-WZM-Next-3.10/work/analysis/functions_310.csv'


def elf_text(path):
    d = open(path, 'rb').read()
    e_shoff = struct.unpack_from('<Q', d, 0x28)[0]
    e_shentsize = struct.unpack_from('<H', d, 0x3A)[0]
    e_shnum = struct.unpack_from('<H', d, 0x3C)[0]
    e_shstrndx = struct.unpack_from('<H', d, 0x3E)[0]
    def sh(i):
        o = e_shoff + i * e_shentsize
        name, typ = struct.unpack_from('<II', d, o)
        flags, addr, off, size = struct.unpack_from('<QQQQ', d, o + 8)
        return name, typ, flags, addr, off, size
    _, _, _, _, _, strsz = sh(e_shstrndx)
    str_off = sh(e_shstrndx)[4]
    names = d[str_off:str_off + strsz]
    for i in range(e_shnum):
        name, typ, flags, addr, off, size = sh(i)
        end = names.find(b'\0', name)
        nm = names[name:end].decode()
        if nm == '.text':
            return d, addr, off, size
    raise SystemExit('no .text')


def main():
    target = int(sys.argv[1], 16) if len(sys.argv) > 1 else 0xb7e0958
    data, taddr, toff, tsize = elf_text(SO)
    page = target & ~0xFFF
    off_in_page = target & 0xFFF
    print('target=0x%x page=0x%x off=0x%x  .text=0x%x/%d' % (target, page, off_in_page, taddr, tsize))
    hits = []
    words = struct.unpack_from('<%dI' % (tsize // 4), data, toff)
    for i, w in enumerate(words):
        if (w & 0x9F000000) != 0x90000000:
            continue
        rd = w & 0x1F
        immlo = (w >> 29) & 0x3
        immhi = (w >> 5) & 0x7FFFF
        imm = (immhi << 2) | immlo
        if imm & (1 << 20):
            imm -= 1 << 21
        pc = taddr + i * 4
        tgt = (pc & ~0xFFF) + (imm << 12)
        if tgt != page:
            continue
        for k in range(1, 5):
            if i + k >= len(words):
                break
            n = words[i + k]
            if (n & 0x3B000000) == 0x39000000:      # STR/STUR (immediate)
                if ((n >> 5) & 0x1F) != rd:          # base must be the ADRP register
                    continue
                imm12 = (n >> 10) & 0xFFF
                scale = n >> 30
                size = 1 << scale
                if imm12 * size == off_in_page:
                    hits.append((pc, pc + 4 * k, n))
                    break
    print('hits=%d' % len(hits))
    funcs = []
    if os.path.exists(FUNCS):
        with open(FUNCS, newline='') as f:
            r = csv.reader(f)
            head = next(r, None)
            for row in r:
                try:
                    funcs.append((int(row[0], 16), int(row[1])))
                except Exception:
                    pass
        funcs.sort()
    import bisect
    starts = [f[0] for f in funcs]
    for adrp_pc, str_pc, insn in hits[:40]:
        fn = '-'
        if starts:
            j = bisect.bisect_right(starts, str_pc) - 1
            if j >= 0:
                fn = 'func=0x%x size=%d' % (funcs[j][0], funcs[j][1])
        print('  adrp@0x%x str@0x%x insn=0x%08x %s' % (adrp_pc, str_pc, insn, fn))
    print('total hits', len(hits))


if __name__ == '__main__':
    main()