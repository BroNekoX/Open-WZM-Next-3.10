# -*- coding: utf-8 -*-
"""多人（非 BR）人机难度来源 / bot→玩家 2x 伤害的源码与行为测试。

    python tests/python/test_bot_damage.py
"""
import os
import re
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class DifficultySourceTest(unittest.TestCase):
    def test_mp_uses_its_own_difficulty_not_br(self):
        src = read('src', 'lua', 'boot_match.lua')
        self.assertIn('if state.mode=="br" then', src)
        self.assertIn('state.difficulty=state.brDifficulty', src)
        self.assertIn('state.difficulty=tonumber(selection.botDifficulty) or 0', src)
        # 旧的单行覆盖（不管 mode 都 state.difficulty=state.brDifficulty）必须消失。
        self.assertNotIn('\n  state.difficulty=state.brDifficulty\n', src)
        self.assertIn('elseif state.difficulty>3 then state.difficulty=3 end', src)

    def test_br_difficulty_survives_restart(self):
        core = read('src', 'lua', 'boot_core.lua')
        page = read('src', 'lua', 'boot_page.lua')
        self.assertIn('local bd=tonumber(lab.brDifficulty) or 0', core)
        self.assertIn("bd~=0 and (',\"brDifficulty\":'..bd) or ''", core)
        self.assertIn("if type(ss.brDifficulty)=='number' then lab.brDifficulty=ss.brDifficulty end", page)

    def test_start_callback_contains_lua_error(self):
        src = read('src', 'lua', 'boot_match.lua')
        self.assertIn('local ok,res=pcall(start,menu)', src)
        self.assertIn('state.lastStartError=tostring(res)', src)
        self.assertIn('registerEventHandler("button_action",onStartClick)', src)
        self.assertIn('registerEventHandler("button_action_disable",onStartClick)', src)
        self.assertIn('return state.phase~="idle"', src)


class BotDamageTest(unittest.TestCase):
    def test_block_is_wired_and_allowed(self):
        clean = read('tools', 'clean_base.py')
        self.assertIn("JS_BOTDAMAGE = js_src('src', 'js', 'bot_damage.js')", clean)
        self.assertIn("made['labbotdmg'] = splice_js_block(js, 'labbotdmg', JS_ANCHOR_BOOT, JS_BOTDAMAGE)", clean)
        self.assertIn("allowed.add('labbotdmg')", clean)
        self.assertIn("'labbotdmg'", read('tests', 'python', 'test_clean_base.py'))
        self.assertIn("'labbotdmg'", read('tests', 'python', 'test_kbm.py'))

    def test_only_mp_bot_damage_to_local_player_doubled(self):
        js = read('src', 'js', 'bot_damage.js')
        self.assertIn('0x40a4a90', js)
        self.assertIn('setTimeout(function(){', js)
        self.assertLess(js.index('setTimeout(function(){'), js.index('Interceptor.attach('))
        self.assertIn("m!=='mp_mgl_escape4'&&m!=='mp_mgl_verdansk'", js)
        self.assertIn('if(id<1||id>63)return;', js)
        self.assertIn('a[0].equals(q.ent)', js)
        self.assertIn('a[0].equals(q.ps)', js)
        self.assertIn('Math.round(d*1.5)', js)
        self.assertIn('a[5]=ptr(out)', js)
        self.assertIn('out>2000', js)

    def test_behavior(self):
        env = dict(os.environ, PYTHONIOENCODING='utf-8')
        r = subprocess.run(['node', os.path.join(ROOT, 'tests', 'js', 'bot_damage_test.js')],
                           cwd=ROOT, env=env, capture_output=True, text=True, encoding='utf-8', errors='replace')
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('OK 13 checks', r.stdout)


if __name__ == '__main__':
    unittest.main()
