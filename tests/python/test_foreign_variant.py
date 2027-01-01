# -*- coding: utf-8 -*-
"""老外版变体（tools/foreign_variant.py）的离线回归：桥区间、loader 标记、版本名。"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
os.chdir(ROOT)
import foreign_variant as F  # noqa: E402
import game_version  # noqa: E402


class ForeignVariantTest(unittest.TestCase):
    def test_harness_replaces_only_the_lua_bridge(self):
        with open(os.path.join(ROOT, 'unpacked', 'harness', 'baseline.js'), encoding='utf-8') as f:
            base = f.read()
        bundle = F.adapt_bundle(F.load_bundle())
        js = F.foreign_harness(base, bundle)
        self.assertNotIn('const defaultLua=', js)
        self.assertNotIn('const LAB_PAGE_LUA=', js)
        self.assertIn("log('lua-probe-installed');", js)
        self.assertIn("const nxb=", js)
        self.assertIn(str(bundle["build"]), js)
        self.assertNotIn("File.readAllText(dir+'wzm_bundle.json')", js)
        self.assertIn('globalThis.lab310CreateMatch=function(){', js)
        self.assertNotIn("dir + 'wzm_bundle.json'", bundle['js'])
        self.assertIn('请在 WZM NEXTER 里更新', bundle['launcher'])
        self.assertGreater(len(js), len(base))
        self.assertIn("(0,eval)(nxb.js)(X)", js)

    def test_launcher_is_localized(self):
        raw = F.load_bundle()
        bundle = F.adapt_bundle(raw)
        page = bundle['launcher']
        for text in ('<h2>更新日志</h2>', '<b>开始游戏</b>', '<h2>附加内容</h2>', '<h3>图形驱动</h3>',
                     "'正在检查更新...'", "'全部内容已安装'", "'正在载入地图列表...'"):
            self.assertIn(text, page)
        # 品牌、单位、按键名保留英文
        for text in ('RECOMP MOD', "' GB'", 'WZMK-XXXX-XXXX-XXXX', 'YOUTUBE'):
            self.assertIn(text, page)
        # 界面文字只翻界面：代码字段不动（js 只由更新器适配改动，不参与汉化）
        for key in ('defaultLua', 'gfx'):
            self.assertEqual(bundle[key], raw[key])
        self.assertFalse(any('\u4e00' <= c <= '\u9fff' for c in bundle['js']))
        self.assertLess(len(page), len(raw['launcher']))

    def test_newest_notes_localized(self):
        bundle = F.adapt_bundle(F.load_bundle())
        head = bundle['notes'].split('\n\n# ')[0]
        self.assertTrue(head.startswith('# 构建 '))
        self.assertIn('- 修复：', head)
        self.assertEqual(len(head.split('\n')), 22)
        # 历史日志保持原文
        self.assertEqual(bundle['notes'].split('\n\n# ')[1:],
                         F.load_bundle()['notes'].split('\n\n# ')[1:])

    def test_loader_page_carries_variant_mark(self):
        html = F.loader_page('70003(v7.0.0-beta3-otherwzm)').decode('utf-8')
        self.assertIn('<meta name="wzm-next" content="70003(v7.0.0-beta3-otherwzm)">', html)
        self.assertIn("jsBridge.query('wzm', 'page', 'wzmPage')", html)
        self.assertNotIn('passPreloginFence', html)
        self.assertNotIn('closeWebView', html)
        self.assertEqual(game_version.parse('70003(v7.0.0-beta3-otherwzm)')[0], 70003)

    def test_variant_label_extends_current_version(self):
        code, name = game_version.current()
        self.assertEqual(F.variant_label(202612280205), f'{code}({name}-recomp.202612280205-otherwzm)')

    def test_unknown_updater_rejected(self):
        with self.assertRaises(ValueError):
            F.adapt_bundle({'js': 'unknown'})


if __name__ == '__main__':
    unittest.main()
