# -*- coding: utf-8 -*-
"""玩家名块（labname）的源码契约测试。

老外 build 202612150935 的 [name]：0x143e508 的玩家名 dvar 注册钩子 + 0x531819 的
"%s(%s/%s)" 显示格式；本包同时让启动页和高级设置页只维护一份名字（resource state.name）。
"""
import json
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class PlayerNameTest(unittest.TestCase):
    def test_block_is_wired_at_boot(self):
        cb = read('tools', 'clean_base.py')
        self.assertIn("JS_PLAYERNAME = js_src('src', 'js', 'player_name.js')", cb)
        self.assertIn("splice_js_block(js, 'labname', JS_ANCHOR_BOOT, JS_PLAYERNAME)", cb)
        self.assertIn("allowed.add('labname')", cb)

    def test_native_hook_ports_foreign_logic(self):
        src = read('src', 'js', 'player_name.js')
        for token in ('0x143e508', '0x1608f16826157abe', '0xd4e4468b64a83acb',
                      '0x531819', "'%s(%s/%s)'", "f.add(2).writeU8(0)",
                      'globalThis.labPlayerName', "n==='NextUser'", 'Interceptor.attach',
                      'a[1]=s'):
            self.assertIn(token, src, token)
        # 现场踩过的坑：Frida 的 Interceptor 是对象（不能按 function 判断）；
        # 不能再直接写已注册的 dvar 节点（会绕过注册流程，真机反馈控制设置被还原）。
        self.assertNotIn("typeof Interceptor!=='function'", src)
        for banned in ('0x626ccd8', '0x143f1b0', '0x6413140', 'BigInt(',
                       "Object.defineProperty(globalThis,'labPlayerName'"):
            self.assertNotIn(banned, src, banned)
        # 旧的 Lua 包装（只改 UI 显示、引擎仍用默认名）不能继续被调用。
        self.assertNotIn('__labApplyName', read('src', 'lua', 'boot_match.lua'))

    def test_offsets_are_recorded(self):
        abi = json.loads(read('abi', '3.10-cn.json'))
        byname = {s['name']: s for s in abi['symbols']}
        self.assertEqual(byname['player_name_intern']['offset'], '0x143e508')
        self.assertEqual(byname['player_name_intern']['sig'], '0xaa0103e3')
        self.assertEqual(byname['player_name_format_page']['offset'], '0x531818')

    def test_one_name_path_for_both_uIs(self):
        boot_core = read('src', 'lua', 'boot_core.lua')
        boot_page = read('src', 'lua', 'boot_page.lua')
        settings = read('src', 'lua', 'part_settings.lua')
        page = read('src', 'web', 'index.html')
        rm = read('src', 'js', 'resource_manager.js')
        self.assertIn('core.cleanName=function', boot_core)
        self.assertIn('Lab.cleanName(nm)', boot_page)
        self.assertIn('Lab.cleanName(nm)', read('src', 'lua', 'boot_pump.lua'))
        self.assertIn("tostring(rawget(_G, 'ProjectWZMLabPlayerName') or 'NextUser')", settings)
        self.assertIn("\"name\":\"'", boot_page)
        self.assertIn('R.name=cleanName', rm)
        self.assertIn('name:R.name', rm)
        self.assertIn('syncNameFromState(s)', page)
        self.assertIn('cleanName(nameIn.value)', page)
        self.assertIn('window.labWzmPost({ a: \'name\', v: v })', page)


if __name__ == '__main__':
    unittest.main()
