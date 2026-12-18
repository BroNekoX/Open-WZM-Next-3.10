# -*- coding: utf-8 -*-
"""核对 abi/3.10-cn.json：库哈希、偏移对齐、已固定的指令签名。

偏移是 libgame.so 的虚拟地址，不是文件偏移 —— 必须经 PT_LOAD 段换算。
落在 .bss（memsz 内、filesz 外）的数据符号没有文件字节，只校验段归属。
"""
import hashlib
import json
import os
import struct
import sys

ABI = 'abi/3.10-cn.json'
PT_LOAD = 1


def segments(data):
    if data[:4] != b'\x7fELF':
        raise SystemExit('not an ELF: ' + ABI)
    phoff = struct.unpack_from('<Q', data, 0x20)[0]
    phentsize = struct.unpack_from('<H', data, 0x36)[0]
    phnum = struct.unpack_from('<H', data, 0x38)[0]
    out = []
    for i in range(phnum):
        o = phoff + i * phentsize
        if struct.unpack_from('<I', data, o)[0] != PT_LOAD:
            continue
        p_offset, p_vaddr = struct.unpack_from('<QQ', data, o + 8)
        p_filesz = struct.unpack_from('<Q', data, o + 32)[0]
        p_memsz = struct.unpack_from('<Q', data, o + 40)[0]
        out.append((p_vaddr, p_offset, p_filesz, p_memsz))
    return out


def main():
    abi = json.load(open(ABI, encoding='utf-8'))
    lib = abi['libgame']
    path = lib['path']
    if not os.path.exists(path):
        print(json.dumps({'ok': False, 'fail': ['缺少 ' + path]}, ensure_ascii=False))
        return 1
    data = open(path, 'rb').read()
    segs = segments(data)
    fail, measured, bss = [], {}, []

    if len(data) != lib['bytes']:
        fail.append('libgame 大小不符')
    digest = hashlib.sha256(data).hexdigest()
    if digest != lib['sha256']:
        fail.append('libgame 哈希不符: ' + digest[:16])

    for sym in abi['symbols']:
        va = int(sym['offset'], 16)
        if va % 4:
            fail.append('%s 偏移未 4 字节对齐' % sym['name'])
            continue
        seg = next((s for s in segs if s[0] <= va < s[0] + s[3]), None)
        if seg is None:
            fail.append('%s 不在任何可加载段内' % sym['name'])
            continue
        vaddr, foff, filesz, _memsz = seg
        delta = va - vaddr
        if delta >= filesz:
            if sym.get('kind') == 'data':
                measured[sym['name']] = 'bss'
                bss.append(sym['name'])
                continue
            fail.append('%s 落在 .bss，无法校验首字' % sym['name'])
            continue
        word = struct.unpack_from('<I', data, foff + delta)[0]
        measured[sym['name']] = '0x%08x' % word
        alts = ([sym['sig']] if sym.get('sig') else []) + list(sym.get('alts', []))
        if alts and not any(word == int(a, 16) for a in alts):
            fail.append('%s 首字不符: 期望 %s 实测 0x%08x' % (sym['name'], '/'.join(alts), word))

    print(json.dumps({'ok': not fail, 'checked': len(abi['symbols']), 'bss': len(bss),
                      'fail': fail}, ensure_ascii=False))
    return 0 if not fail else 1


if __name__ == '__main__':
    sys.exit(main())
