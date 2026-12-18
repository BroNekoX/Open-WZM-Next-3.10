# -*- coding: utf-8 -*-
"""本轮稳定性/性能修复的源码契约：去掉回退、tick 错误可见。"""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class StabilityFixTest(unittest.TestCase):
    def test_audio_does_not_fall_back_to_stock(self):
        src = read('src', 'native', 'cmodule', 'snd_out.c')
        self.assertNotIn('failed', src)
        self.assertNotIn('snd.on=0', src)
        self.assertIn('snd_set_on(int v){ snd.on=v?1:0; }', src)
        self.assertIn('snd.stop=1; for(int i=0;i<16;i++) snd.v[i].used=0; return 0;', src)

    def test_tick_error_is_surfaced(self):
        src = read('src', 'lua', 'boot_pump.lua')
        self.assertIn("local ok,err=xpcall(labHookTick,labErr)", src)
        self.assertIn("Lab.log('tick',s)", src)
        self.assertNotIn("rawset(_G,'__labHookTick',function() xpcall(labHookTick, labErr) end)", src)

    def test_game_setting_dirty_only_when_changed(self):
        src = read('src', 'lua', 'part_settings.lua')
        self.assertIn('if changed then setvDirty() end', src)
        self.assertNotIn('  if type(ro) == \'table\' and ro ~= gfx then ro[k] = v end\n  setvDirty()', src)

    def test_fixed_bots_option_is_wired(self):
        js = read('src', 'js', 'fixed_bots.js')
        page = read('src', 'lua', 'lab_page.lua')
        boot = read('src', 'lua', 'boot_page.lua')
        core = read('src', 'lua', 'boot_core.lua')
        clean = read('tools', 'clean_base.py')
        self.assertIn('0x4070b64', js)
        self.assertIn('args[0].readS16()', js)
        self.assertIn('args[1].writeU64(0)', js)
        self.assertIn('args[1].add(0xf4).writeS8(0)', js)
        self.assertIn("map==='mp_mgl_escape4'||map==='mp_mgl_verdansk'", js)
        self.assertIn("title = '固 定 人 机'", page)
        self.assertIn("ids = { 'fixed_0', 'fixed_1' }", page)
        self.assertIn('st[row.key] = row.vals[idx]', page)
        self.assertIn('freezeBots = tonumber(combat.freezeBots) or 0', page)
        self.assertIn('freezeBots=0}', boot)
        self.assertIn('freezeBots=tonumber(c.freezeBots) or 0', boot)
        self.assertIn('tonumber(c.freezeBots)==1', core)
        self.assertIn("JS_FIXEDBOTS = js_src('src', 'js', 'fixed_bots.js')", clean)
        self.assertIn("made['labfixedbots']", clean)

    def test_ammo_and_crash_export_patches_registered(self):
        import json
        d = json.loads(read('src', 'harness', 'patches.json'))
        ids = [p['id'] for p in d['patches']]
        for want in ('combat-ammo-firearms-only', 'crash-export-tail-ldir',
                     'crash-export-frames24', 'crash-export-last-ldir',
                     'combat-freeze-bots-def', 'combat-freeze-bots-default'):
            self.assertIn(want, ids)


if __name__ == '__main__':
    unittest.main()
