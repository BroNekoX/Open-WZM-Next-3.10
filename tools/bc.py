# -*- coding: utf-8 -*-
"""读设备上的面包屑 + 崩溃上下文：python tools/bc.py [行数]

只用 adb，不改设备、不装包。崩了以后**别重开游戏**，直接跑这个：
  - labjs.txt 里的 bc 行 = 死前最后几个动作（栈顶变化 / 规则写入 / 大厅钩子）
  - state.json = 死前最后一拍的状态
  - 最近一份 tombstone 的时间戳 = 确认是不是刚崩的那次
"""
import os, subprocess, sys, json

ADB = os.path.join('work', 'tools', 'platform-tools', 'adb.exe')
SER = '6058fbe3'
PKG = 'com.activision.callofduty.wzm310x'
MDIR = '/sdcard/Android/media/' + PKG


def sh(*args):
    return subprocess.run([ADB, '-s', SER, 'shell'] + list(args), capture_output=True, text=True).stdout


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 40
    print('== state.json')
    print(sh('cat', MDIR + '/state.json').strip() or '(空)')
    print('\n== 面包屑（labjs.txt 最后 %d 行）' % n)
    out = sh('tail', '-n', str(n), MDIR + '/labjs.txt')
    print(out.rstrip() or '(没有 labjs.txt —— 说明这一版没跑到 bc 那几处，或进程根本没起来)')
    print('\n== looper / crash 时间')
    for line in sh('ls', '-l', '/data/tombstones/').splitlines()[-3:]:
        print('  ' + line)
    print('\n== 本次进程（若已在跑，说明你已经重开过，tombstone 可能被顶掉）')
    print('  pid=' + (sh('pidof', PKG).strip() or '无'))


if __name__ == '__main__':
    main()
