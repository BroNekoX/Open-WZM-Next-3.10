# -*- coding: utf-8 -*-
"""定位 lua_newstate：找 luaL_newstate 跳板（adrp/adr x0 + [add] + mov x1,#0 + b）。"""
import struct
import sys

import capstone

SO = 'work/libs/libgame.so'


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
        return name, addr, off, size

    _, _, str_off, strsz = sh(e_shstrndx)
    names = d[str_off:str_off + strsz]
    for i in range(e_shnum):
        name, addr, off, size = sh(i)
        end = names.find(b'\0', name)
        if names[name:end].decode() == '.text':
            return d, addr, off, size
    raise SystemExit('no .text')


def main():
    data, taddr, toff, tsize = elf_text(SO)
    words = struct.unpack_from('<%dI' % (tsize // 4), data, toff)
    n = len(words)
    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
    hits = []
    for i in range(1, n - 1):
        if words[i] != 0xD2800001:
            continue
        b = words[i + 1]
        if (b & 0xFC000000) != 0x14000000:
            continue
        ok = False
        for back in (1, 2, 3):
            if i - back < 0:
                continue
            p = words[i - back]
            if (p & 0x9F000000) in (0x90000000, 0x10000000):
                ok = True
                break
        if not ok:
            continue
        pc_b = taddr + (i + 1) * 4
        imm = b & 0x03FFFFFF
        if imm & (1 << 25):
            imm -= 1 << 26
        tgt = pc_b + (imm << 2)
        start = taddr + (i - 3) * 4
        code = struct.pack('<4I', *words[i - 3:i + 2])
        asm = '; '.join('%s %s' % (x.mnemonic, x.op_str) for x in md.disasm(code, start))
        hits.append((taddr + (i - 3) * 4, tgt, asm, words[i - 1]))
    print('thunks=%d' % len(hits))
    for a, t, asm, prev in hits:
        tag = ''
        if (prev & 0xFFC00000) == 0x91000000:
            tag = ' [add-imm]'
        print('  thunk@0x%x -> lua_newstate?0x%x%s  %s' % (a, t, tag, asm))


if __name__ == '__main__':
    main()