# -*- coding: utf-8 -*-
"""LAN MW2023 命中/击杀音效触发判据的源码契约（2026-12-18，runtime）。"""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class SndLanTriggerTest(unittest.TestCase):
    def setUp(self):
        self.src = read('src', 'js', 'snd_replace.js')

    def test_local_client_num_is_read_per_event(self):
        self.assertIn('base.add(0xe9b48d8).readPointer()', self.src)
        self.assertIn('c.add(0x107a70).add(0x2c0).readS32()', self.src)
        self.assertIn('ps.add(0x2c0).readS32()!==localClientNum()', self.src)
        self.assertIn('this.context.x1.toInt32()!==localClientNum()', self.src)
        self.assertNotIn('ps.add(0x2c0).readS32()!==0', self.src)

    def test_guest_hit_uses_hit_alias_before_mute(self):
        # 客机 0x40a4a90 看不到本机出手；原版 hit alias 仍经替换后的 C alias 入口。
        self.assertIn("const HIT_ALIASES=['2381426184993ea7'", self.src)
        self.assertIn('Interceptor.attach(cm.snd_alias_voice', self.src)
        self.assertIn('HIT_ALIASES.indexOf(id)<0', self.src)
        self.assertIn('state.aliasHits=', self.src)
        self.assertIn("if(now-lastHit<12)return;", self.src)
        self.assertIn('if(!ensureLive())return;', self.src)


if __name__ == '__main__':
    unittest.main()
