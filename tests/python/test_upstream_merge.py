# -*- coding: utf-8 -*-
"""v6.0.0-Beta8 对账老外最新脚本（202612150935）的源码契约。"""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class UpstreamMergeTest(unittest.TestCase):
    def test_lan_ui_is_merged_into_local_page(self):
        page = read('src', 'lua', 'lab_page.lua')
        self.assertIn("{ 'lan', '局域网' }", page)
        self.assertIn("{ 'match', '对局' }, { 'lan', '局域网' }, { 'join', '加入房间' }", page)
        self.assertNotIn("lan_foreign", page)
        self.assertNotIn("buildLanPage", page)
        self.assertNotIn("LAN_BOTS", page)
        self.assertIn("alwaysLoaded.activeParty.members.", page)
        self.assertIn("GetCurrentNumLobbyMembers", page)
        self.assertIn("'lan_host_on'", page)
        self.assertIn("'lan_host_off'", page)
        self.assertFalse(os.path.exists(os.path.join(ROOT, 'src', 'lua', 'part_lan.lua')))
        self.assertNotIn("'part_lan.lua'", read('tools', 'clean_base.py'))

    def test_lan_host_start_and_stop(self):
        match = read('src', 'lua', 'boot_match.lua')
        self.assertIn("local-play:lan-lobby-start:", match)
        self.assertIn("xstopprivatematchlobby", match)
        self.assertIn("xstartprivateparty", match)

    def test_loadout_storage_is_otherwzm_records_model(self):
        equip = read('src', 'lua', 'boot_equip.lua')
        self.assertIn('for _,op in ipairs(rawget(_G,"ProjectWZMSavedEquipment") or {}) do', equip)
        self.assertIn('if node:get()~=op.value then error("Equipment restore verification failed") end', equip)
        self.assertIn("store.pending[#store.pending+1]", equip)
        self.assertNotIn('ProjectWZMEquipFlush', equip)
        self.assertNotIn('ProjectWZMReapplyEquipment', equip)
        self.assertNotIn('key:find("killstreak")', equip)
        self.assertNotIn('key:find("equipment")', equip)
        local = read('src', 'lua', 'boot_local.lua')
        self.assertIn("MobileValidatePerkPackage=function() end", local)


if __name__ == '__main__':
    unittest.main()
