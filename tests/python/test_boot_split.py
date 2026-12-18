# -*- coding: utf-8 -*-
"""引导体分段契约（8 段，构建时按 BOOT_PARTS 顺序拼成同一个 chunk）。

重构前这里的口径是「拼接与拆分前快照逐字节相同」。core 层落地后这条不再成立：
boot_core.lua 是新段，boot_gate/local/equip/pump 的安装块从

    do local unused=(function() … end)() end

换成了 Lab.once('名字', function() … end)。所以现在盯三件事：

  1. 顺序：boot_core.lua 必须第一（Lab 是 chunk 级 local，必须在所有使用点之前声明）；
     其余 7 段顺序不变。
  2. 拼接方式：boot_source() 只能是「原样切片相加」——不插分隔注释、不补空行。
  3. 一次安装的函数体必须**原样搬运**：每个 Lab.once 块的块体都要能在拆分前快照
     （tests/data/lab_boot_before.lua，bytes/sha256 钉死）里逐字节找到。
      这条是「只改调用方式、不改逻辑」的机器检查，比人眼看 diff 可靠。
      例外必须逐个登记进 CHANGED_BLOCKS（带原因）：块体真的改了逻辑，就该有一条
      针对新行为的测试顶上，而不是让快照比对失效。

运行：python -m unittest discover -s tests/python -p 'test_*.py'
"""
import hashlib
import os
import re
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import clean_base as C  # noqa: E402  构建侧唯一入口：BOOT_PARTS / boot_source()

SNAPSHOT = os.path.join(ROOT, 'tests', 'data', 'lab_boot_before.lua')
# 拆分前的那一份（src/lua/lab_boot.lua）的指纹。它是历史事实，不许跟着源码改。
SNAPSHOT_BYTES = 140278
SNAPSHOT_SHA256 = 'b94f1a25d1db44986dbc13f535bdd754a9c772af08eef79202b11f8c4d71d07e'

# 顺序 = 拆分前单文件里的物理顺序；boot_core 插在最前面（本轮新增）。
PARTS = (
    'boot_core.lua',
    'boot_gate.lua',
    'boot_local.lua',
    'boot_equip.lua',
    'boot_page.lua',
    'boot_match.lua',
    'boot_lobby.lua',
    'boot_pump.lua',
)

# 换掉 do local unused=(function() … end)() end 的安装点。名字 + 顺序都钉住：
# 名字是同一 VM 内的登记键，乱改会让重推时的幂等失效（装两遍）。
ONCE_BLOCKS = (
    'local-autofire',
    'local-dvar-setup',
    'local-mp-fence',
    'local-stats-reset',
    'local-catalog',
    'local-profile-io',
    'local-gunsmith',
    'equip-store',
    'equip-preview-guard',
    'equip-local-menu',
    'equip-gearup',
    'page-map-packs',
)

# 已经有意改过块体的安装点：名字 -> 为什么。空 = 全部仍然是拆分前那一段原样。
CHANGED_BLOCKS = {
    # 块体真的改过逻辑的安装点。每条都要有原因 + 顶替它的行为测试。
    'page-map-packs': '经典地图合并加了签名短路 + 已装计数（见 CHANGELOG §15）；'
                      '新行为由 tests/python/test_map_packs.py 覆盖',
    'local-stats-reset': '块内那份 native() 删掉，改用 chunk 级的同一份（Lab.fn 缓存）；'
                         '查找语义不变，取不到仍然抛',
    'local-catalog': '同上：块内 native() 改用 chunk 级那一份',
    'local-profile-io': 'ProfileData.IO 的哈希查找改用 Lab.fn（同一套前缀匹配，命中后 rawget 复核）',
    'local-dvar-setup': '去掉只用于定位本地模式的 ProjectWZMDvarWrites 包装：不再替换 Dvar 函数、'
                        '不再为前 50 次写入记 traceback；reset() 与本地模式行为不变',
    'local-gunsmith': '补回老外 build 202612150935 的 LOADOUT.MobileValidatePerkPackage 置空，'
                        '保住自定义技能包索引 5..9（见 tests/python/test_lan_fix.py 的 loadout 契约）',
    'equip-store': '改回 otherwzm defaultLua:320-408 的 records 模型（删除 v2 树、reapply/flush）；'
                    '行为由 tests/python/test_equipment_records.py 覆盖',
}

# boot_page.lua 里还剩一个老式 IIFE（match handler）：本轮明确不动 page/match 的逻辑，
# 它由 boot_match.lua 收尾。这里是「还剩几个」的显式清单，防止新代码继续用老写法。
LEGACY_IIFE_FILES = ('boot_page.lua',)


def read_bytes(path):
    with open(path, 'rb') as f:
        return f.read()


def read_text(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def part_path(name):
    return os.path.join(ROOT, 'src', 'lua', name)


def once_blocks(src):
    """从拼接后的 chunk 里切出每个 Lab.once 块的 (名字, 块体字节)。

    块体 =  opener 行末到下一行首列的 end) 之间。首列的 end) 只会是块终止符：
    块体里所有嵌套 do/end 都带缩进。
    """
    out = []
    for m in re.finditer(r'(?m)^Lab\.once\(\'([a-z0-9-]+)\', function\(\)\n', src):
        start = m.end()
        end = src.find('\nend)', start)
        assert end != -1, 'Lab.once 块没有收尾: ' + m.group(1)
        out.append((m.group(1), src[start:end]))
    return out


class BootSplitTest(unittest.TestCase):
    def test_parts_exist_in_order(self):
        self.assertEqual(tuple(os.path.basename(p) for p in C.BOOT_PARTS), PARTS)
        for name in PARTS:
            self.assertTrue(os.path.isfile(part_path(name)), '缺 ' + name)
            self.assertGreater(os.path.getsize(part_path(name)), 0, name)

    def test_core_is_the_very_first_bytes(self):
        # core 必须是 chunk 的最前面：Lab 的 local 声明在那里，后面每段才看得到。
        core = read_bytes(part_path('boot_core.lua'))
        self.assertTrue(read_bytes(C.BOOT_PARTS[0]).startswith(core))
        self.assertIn(b'\nlocal Lab\n', core)
        # boot_gate 不许再写 local Lab —— 同名 local 会把 core 表遮成 nil（注释里提到不算）。
        gate = read_text(part_path('boot_gate.lua'))
        self.assertIsNone(re.search(r'(?m)^\s*local Lab\b', gate),
                          'boot_gate.lua 又声明了 local Lab')

    def test_legacy_single_file_is_gone(self):
        # 两份来源必然分叉：旧的单文件必须删掉，boot_source() 也会因此 die。
        self.assertFalse(os.path.exists(os.path.join(ROOT, 'src', 'lua', 'lab_boot.lua')),
                         'src/lua/lab_boot.lua 还在：拆分没完成，删掉它')

    def test_snapshot_is_the_pre_split_file(self):
        before = read_bytes(SNAPSHOT)
        self.assertEqual(len(before), SNAPSHOT_BYTES)
        self.assertEqual(hashlib.sha256(before).hexdigest(), SNAPSHOT_SHA256)

    def test_boot_source_adds_no_separator(self):
        # 拼接函数只能「原样相加」：不许插分隔注释、不许补空行。
        self.assertEqual(C.boot_source(), ''.join(read_text(part_path(n)) for n in PARTS))

    def test_install_blocks_are_lab_once(self):
        names = [n for n, _ in once_blocks(C.boot_source())]
        self.assertEqual(tuple(names), ONCE_BLOCKS)

    def test_install_block_bodies_are_verbatim(self):
        # 只改调用方式、不改逻辑：每个块体都要在拆分前快照里原样存在。
        before = read_bytes(SNAPSHOT).decode('utf-8')
        for name, body in once_blocks(C.boot_source()):
            if name in CHANGED_BLOCKS:
                continue
            self.assertIn(body, before, 'Lab.once(%r) 的块体不是原样搬运' % name)

    def test_legacy_iife_only_where_declared(self):
        for name in PARTS:
            if name in LEGACY_IIFE_FILES:
                continue
            src = read_text(part_path(name))
            self.assertNotIn('do local unused=(function()', src,
                             '%s 里还有老式安装块：改成 Lab.once(名字, function() … end)' % name)

    def test_clean_base_reads_boot_parts_not_one_file(self):
        src = read_text(os.path.join(ROOT, 'tools', 'clean_base.py'))
        self.assertIn('BOOT_PARTS', src)
        self.assertIn('body = boot_source()', src)
        self.assertNotIn("or 'src/lua/lab_boot.lua'", src,
                         'load_body_page 不能再退回单文件')

    def test_missing_part_dies(self):
        orig = C.BOOT_PARTS
        tmp = tempfile.mkdtemp()
        try:
            C.BOOT_PARTS = orig[:-1] + (os.path.join(tmp, 'boot_pump.lua'),)
            with self.assertRaises(SystemExit) as cm:
                C.boot_source()
            self.assertIn('boot_pump.lua', str(cm.exception))
        finally:
            C.BOOT_PARTS = orig
            shutil.rmtree(tmp, ignore_errors=True)

    def test_legacy_file_present_dies(self):
        tmp = tempfile.mkdtemp()
        legacy = os.path.join(tmp, 'lab_boot.lua')
        with open(legacy, 'w', encoding='utf-8') as f:
            f.write('-- legacy\n')
        orig = C.paths.BODY_LUA
        try:
            C.paths.BODY_LUA = legacy
            with self.assertRaises(SystemExit) as cm:
                C.boot_source()
            self.assertIn('lab_boot.lua', str(cm.exception))
        finally:
            C.paths.BODY_LUA = orig
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    unittest.main()
