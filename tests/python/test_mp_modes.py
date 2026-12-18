# -*- coding: utf-8 -*-
"""多人模式列表的唯一真源（boot_page.lua 的 ProjectWZMMPModes）。

页面（lab_page / part_pchub）和启动体（boot_match）都只从 _G 读这一张表，
所以 ref 与顺序就是这个项目的对外契约：

  1. ref 是引擎认的模式 id，写错一个，页面上就多一个「点了开不起来」的模式；
  2. 顺序是页面上的显示顺序，由任务书钉死，不是随便排的；
  3. 这张表不允许出现第二份：part_match.lua 里不许再放模式表或模式网格。两份必然分叉，
     页面显示的模式和引擎真正能开的模式会对不上，而且没有任何运行期报错——正是最难查的那种。

第三条用「源码里不许再出现那些名字」来钉：只要有人把模式表复制回 part_match.lua，
这条测试就先红，而不是等到设备上手点才知道。

运行：python -m unittest discover -s tests/python -p 'test_*.py'
"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAGE = os.path.join(ROOT, 'src', 'lua', 'boot_page.lua')
MATCH = os.path.join(ROOT, 'src', 'lua', 'part_match.lua')

# 顺序 = 页面显示顺序 = 引擎模式表的顺序。改这张表之前先确认引擎侧也认新 ref。
EXPECTED_REFS = (
    'war', 'dom', 'koth', 'conf', 'sd', 'dm', 'gun',
    'infect', 'arena', 'ctf', 'grind', 'hq', 'control',
)

# 禁止出现在 part_match.lua 的名字：模式表 / 模式网格。页面只按名字调 partRulesRows /
# partRulesDefaults，这三个没有任何调用者；出现即说明第二份模式表又被建起来了。
GONE = ('partMatchModes', 'partModesGrid', 'partBuildMatchTabs')


def read_text(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def modes_block():
    """切出 rawset(_G,'ProjectWZMMPModes',{ ... }) 的表体。

    不用正则匹配到配对的 }：表里还夹着注释和嵌套表，按原文找收尾的 '})' 更稳。
    """
    src = read_text(PAGE)
    start = src.index("rawset(_G,'ProjectWZMMPModes',{")
    end = src.index('\n})', start)
    return src[start:end]


class MPModesTest(unittest.TestCase):
    def test_refs_are_the_single_source_in_order(self):
        refs = re.findall(r"\{\s*ref\s*=\s*'([^']+)'\s*,", modes_block())
        self.assertEqual(tuple(refs), EXPECTED_REFS,
                         'ProjectWZMMPModes 的 ref 或顺序变了：页面/引擎都按这张表对')

    def test_every_mode_has_a_name(self):
        block = modes_block()
        names = re.findall(r"\{\s*ref\s*=\s*'([^']+)'\s*,\s*name\s*=\s*'([^']*)'[^}]*\}", block)
        self.assertEqual(len(names), len(EXPECTED_REFS), '有模式项缺 name（页面会显示空按钮）')
        for ref, name in names:
            self.assertTrue(name.strip(), ref + ' 的 name 是空的')

    def test_ffa_modes_marked(self):
        block = modes_block()
        for ref in ('dm', 'gun'):
            m = re.search(r"\{\s*ref\s*=\s*'%s'[^}]*\}" % ref, block)
            self.assertIsNotNone(m, ref)
            self.assertIn('ffa=true', m.group(0), ref + ' 缺 FFA 标记')
        for ref in ('war', 'dom', 'koth', 'conf', 'sd', 'infect', 'arena', 'ctf', 'grind', 'hq', 'control'):
            m = re.search(r"\{\s*ref\s*=\s*'%s'[^}]*\}" % ref, block)
            self.assertNotIn('ffa', m.group(0), ref + ' 不是 FFA')
        self.assertIn("rawset(_G,'ProjectWZMIsFFAMode'", read_text(PAGE))

    def test_no_second_mode_list_in_part_match(self):
        src = read_text(MATCH)
        for name in GONE:
            self.assertNotIn(name, src, name + ' 又出现在 part_match.lua：模式列表只能有 ProjectWZMMPModes 一份')


if __name__ == '__main__':
    unittest.main()
