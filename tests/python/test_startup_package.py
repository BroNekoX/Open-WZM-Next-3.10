# -*- coding: utf-8 -*-
"""Guard the installable split's bootstrap page and the shared credits."""
import os
import sys
import unittest
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


sys.path.insert(0, os.path.join(ROOT, 'tools'))
import game_version


def read(*parts, mode='r'):
    if 'b' in mode:
        with open(os.path.join(ROOT, *parts), mode) as f:
            return f.read()
    with open(os.path.join(ROOT, *parts), mode, encoding='utf-8') as f:
        return f.read()


class BootstrapPackageTest(unittest.TestCase):
    def test_credits_in_both_about_pages(self):
        html = read('src', 'web', 'index.html')
        lua = read('src', 'lua', 'part_settings.lua')
        self.assertIn('<b>WZM3.10-KSR（iOS）</b>：参考 iOS 版实现。作者：KingSoftRain', html)
        self.assertIn("'WZM3.10-KSR（iOS）：参考 iOS 版实现。作者：KingSoftRain'", lua)
        # The new line is in the credits list after the existing acknowledgements, not stray text.
        self.assertLess(html.index('WZM工具箱'), html.index('WZM3.10-KSR（iOS）'))
        self.assertLess(lua.index('WZM工具箱'), lua.index("WZM3.10-KSR（iOS）：参考 iOS 版实现"))

    def test_current_html_is_multi_page_with_start_button(self):
        html = read('src', 'web', 'index.html')
        for marker in ('id="labStart"', '开始游戏', 'data-page="about"', 'id="optAbout"', 'id="optName"', 'id="optRes"', 'id="optMod"'):
            self.assertIn(marker, html)
        self.assertGreaterEqual(html.count('class="optitem'), 5)

    def test_installable_base_split_embeds_current_html_and_offline_script(self):
        base = os.path.join(ROOT, 'unpacked', 'splits', 'base.apk')
        if not os.path.isfile(base):
            self.skipTest('unpacked/splits not extracted')
        html = game_version.render(read('src', 'web', 'index.html', mode='rb'))
        offline = read('src', 'web', 'offline.js', mode='rb')
        with zipfile.ZipFile(base) as z:
            got_html = z.read('assets/bootstrap/index.html')
            got_offline = z.read('assets/bootstrap/offline.js')
        self.assertEqual(len(got_html), len(html), 'packaged bootstrap HTML is stale: run python tools/clean_base.py page')
        self.assertEqual(got_html, html, 'packaged bootstrap HTML differs from src/web/index.html')
        self.assertEqual(got_offline, offline, 'packaged offline.js differs from src/web/offline.js')
        self.assertIn(b'KingSoftRain', got_html)


if __name__ == '__main__':
    unittest.main()
