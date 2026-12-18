# -*- coding: utf-8 -*-
"""回大厅等待短路径的回归测试（2026-12-14 真机事故）。

短路径只允许在「还没等到主菜单/模式卡」时返回 waiting-lobby。一旦 ensureLobby 绑上
mapChoiceButton，就必须落回完整引导：引导体后半段要按这个按钮建立 ProjectWZMMatchStart
和开局处理器，缺了它「开始游戏」永远是灰的。
运行：python -m unittest discover -s tests/python -p 'test_*.py'
"""
import os
import re
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import clean_base as C  # noqa: E402  引导体已拆成 src/lua/boot_*.lua，读源码只认这个入口


class LobbyProbeTest(unittest.TestCase):
    def test_probe_falls_back_when_map_button_is_bound(self):
        src = C.boot_source()
        a = src.index("rawset(_G,'__labLobbyProbe',function()")
        b = src.index("  end)\n end\nend", a)
        probe = re.sub(r'--[^\n]*', '', src[a:b])
        self.assertIn('if lab2.mapChoiceButton then return nil end', probe)
        self.assertNotIn('boot-ok', probe, 'probe 不能自己报 boot-ok，否则后半段初始化被跳过')
        self.assertNotIn('__labBoot310', probe)
        tail = src[src.index('if lab.mapChoiceButton then', a):]
        self.assertIn("rawset(_G,'__labBoot310',true)", tail)
        self.assertIn("return 'boot-ok:'", tail)


if __name__ == '__main__':
    unittest.main()
