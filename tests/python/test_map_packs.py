# -*- coding: utf-8 -*-
"""经典地图合并的行为测试（boot_page.lua 的 mergeMapPacks）。

锁四件事：
  1. 没收到 harness 推来的 found 时，合并照常发布一张空表（页面靠它判断「未安装」）；
  2. found 到达后并进 ProjectWZMMPMaps，名字按表映射（教堂/酒店/…），不重复追加；
  3. 输入没变（同一张 found，已装集合大小不变）时**不再重建**：ProjectWZMMapPacks 还是同一个表；
     ——泵每拍都调这个函数，这是本轮加签名的目的；
  4. 单调不缩：found 变空（安装器重扫）时已装集合不缩，多人地图表也不重复追加。

为什么用 lupa：mergeMapPacks 是 Lua 5.1 源码。抽取它与 chunk 级两个计数（mapPacksKnown /
mapPacksKnownN 在测试里当全局用）之间的约定，比整段引导体跑起来更快也更直接。

运行：python -m unittest discover -s tests/python -p 'test_*.py'
"""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAGE = os.path.join(ROOT, 'src', 'lua', 'boot_page.lua')


def merge_source():
    with open(PAGE, encoding='utf-8') as f:
        src = f.read()
    start = src.index('local MAP_PACK_NAMES=')
    end = src.index('\nmergeMapPacks()\n', start)
    body = src[start:end]
    # 抽出的是「函数 + 常量 + 签名状态」这一段；两个计数在真 chunk 里是 boot_equip 的 local，
    # 这里当全局用，行为一致（只读 + 自增）。
    return body + '\n__mp_merge=mergeMapPacks\n'


class MapPacksTest(unittest.TestCase):
    def setUp(self):
        try:
            import lupa
        except ImportError:  # pragma: no cover - 环境缺 lupa 时跳过，不是代码问题
            self.skipTest('lupa 不在')
        self.L = lupa.LuaRuntime(unpack_returned_tuples=True)
        self.L.execute("mapPacksKnown={} mapPacksKnownN=0")
        self.L.execute("ProjectWZMMPMaps={{ref='mp_mgl_hardhat',name='工地'}} ProjectWZMLocalCustomization={}")
        self.L.execute(merge_source())
        self.L.execute('__count=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end')
        self.merge = self.L.globals()['__mp_merge']

    def count(self, name):
        return int(self.L.eval('__count(%s)' % name))

    def test_publishes_empty_before_found_arrives(self):
        self.merge()
        self.assertEqual(self.count('ProjectWZMMapPacks'), 0)
        # 页面读的是 lab.mapPacks：必须是同一张表，不能只在 _G 上挂一份。
        self.assertTrue(bool(self.L.eval('ProjectWZMLocalCustomization.mapPacks==ProjectWZMMapPacks')))

    def test_merges_found_into_mp_list_with_names(self):
        self.merge()
        self.L.execute("ProjectWZMOldMapsFound={'mp_mgl_catedral','mp_mgl_luxury'}")
        self.merge()
        self.assertEqual(self.count('ProjectWZMMapPacks'), 2)
        self.assertEqual(int(self.L.eval('#ProjectWZMMPMaps')), 3)  # 基础图 1 张 + 经典 2 张
        self.assertTrue(bool(self.L.eval("ProjectWZMMPMaps[2].name=='教堂' or ProjectWZMMPMaps[3].name=='教堂'")))
        self.assertTrue(bool(self.L.eval("ProjectWZMMPMaps[2].name=='酒店' or ProjectWZMMPMaps[3].name=='酒店'")))

    def test_unchanged_input_does_not_rebuild(self):
        self.L.execute("ProjectWZMOldMapsFound={'mp_mgl_catedral'}")
        self.merge()
        self.L.execute('__saved=ProjectWZMMapPacks')
        self.merge()
        self.merge()
        self.assertTrue(bool(self.L.eval('__saved==ProjectWZMMapPacks')),
                        '输入没变还在重建表：签名短路没生效')

    def test_monotonic_when_found_shrinks(self):
        self.L.execute("ProjectWZMOldMapsFound={'mp_mgl_catedral','mp_mgl_luxury'}")
        self.merge()
        self.L.execute('ProjectWZMOldMapsFound={}')  # 安装器重扫：这一刻什么都没探到
        self.merge()
        self.assertEqual(self.count('ProjectWZMMapPacks'), 2, '已装集合缩了')
        self.assertEqual(int(self.L.eval('#ProjectWZMMPMaps')), 3, '多人地图表被重复追加')

    def test_new_found_extends_without_duplicates(self):
        self.L.execute("ProjectWZMOldMapsFound={'mp_mgl_catedral'}")
        self.merge()
        self.L.execute("ProjectWZMOldMapsFound={'mp_mgl_catedral','mp_mgl_shipment_iw9'}")
        self.merge()
        self.assertEqual(self.count('ProjectWZMMapPacks'), 2)
        self.assertEqual(int(self.L.eval('#ProjectWZMMPMaps')), 3)
        self.assertEqual(int(self.L.eval('mapPacksKnownN')), 2)


if __name__ == '__main__':
    unittest.main()