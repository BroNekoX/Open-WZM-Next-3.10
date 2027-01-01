# -*- coding: utf-8 -*-
"""Regression contracts for BR director state recovery and the settled infil pump."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
C = (ROOT / 'src/native/cmodule/br_director.c').read_text(encoding='utf-8')
JS = (ROOT / 'src/js/br_infil.js').read_text(encoding='utf-8')


class BrDirectorRecoveryTest(unittest.TestCase):
    def test_refused_goal_releases_each_director_mode(self):
        self.assertIn('if (!ok && q->type == 4) S.brb[q->id].mode = 0;', C)
        self.assertIn('if (!ok && q->type == 5) S.brb[q->id].mode = 0;', C)
        self.assertIn('int ok = brd_goal(id, b->goal, 256.f, 5, 0); b->mode = ok ? 1 : 0;', C)
        self.assertIn('if (!bot || !RD64(bot)) { if (!q->kind && q->type >= 4) S.brb[q->id].mode = 0; continue; }', C)

    def test_death_clears_only_the_director_goal_state(self):
        start = C.index('    if (hp <= 0) {')
        end = C.index('    if (S.dd_on && bot', start)
        body = C[start:end]
        self.assertIn('if (b->mode) { brd_clear(id); b->mode = 0;', body)
        self.assertIn('b->next_t = now + 500 + (id & 15) * 25;', body)
        self.assertIn('b->last_move_t = now;', body)
        self.assertNotIn('brd_teleport', body)

    def test_gulag_wait_uses_only_local_enemy_goals_and_keeps_map_timer_off(self):
        start = C.index('    if (b->stg) {')
        end = C.index('    if (b->stage_t) {', start)
        body = C[start:end]
        self.assertIn('if (!bot || (!b->dead && !b->stage_t))', body)
        self.assertIn('b->stage_t = now ? now : 1; b->dead = 0;', body)
        self.assertIn('brd_arena_enemy(j, team, pos, a, n)', body)
        self.assertIn('brd_goal(id, b->goal, 96.f, 4, 0)', body)
        self.assertIn('b->last_move_t = now;', body)
        self.assertNotIn('brd_teleport', body)
        self.assertNotIn('type, 5', body)
        tail = C[end:C.index('    if (!b->deployed)', end)]
        self.assertIn('b->mode = 0; b->stage_t = 0; b->rival = -1;', tail)

    def test_node_index_and_candidate_scans_share_one_snapshot(self):
        nearest = C[C.index('static int brd_nearest('):C.index('/* ---- safe circle:')]
        self.assertNotIn('brd_nodes(', nearest)
        self.assertIn('int kn = brd_nearest(a, n, q);', C)
        self.assertEqual(C.count('brd_staging_at(a, n, q)'), 2)
        self.assertNotIn('brd_staging(q)', C)
        stage = C[C.index('    if (b->stg) {'):C.index('    if (b->stage_t) {')]
        self.assertIn('if (!target && a)', stage)
        self.assertIn('a && k >= 0 && k < mc', stage)

    def test_map_decision_reuses_circle_and_node_snapshot(self):
        decision = C.split('    b->next_t = now + 2500;', 1)[1].split('void brd_', 1)[0]
        self.assertEqual(decision.count('brd_circle('), 1)
        self.assertEqual(decision.count('brd_nodes('), 1)
        self.assertNotIn('brd_circle(', C.split('static int brd_inside(', 1)[1].split('void brd_circle_tick', 1)[0])

    def test_hot_callback_reuses_the_client_snapshot(self):
        self.assertIn('int mc = brd_maxc(), id = *(short *)entp;', C)
        self.assertIn('u64 botp = brd_bot(id);', C)
        self.assertIn('u64 bs0 = botp;', C)
        self.assertIn('u64 bs = botp; if (!bs) return;', C)
        self.assertNotIn('u64 bs = brd_bot(id); if (!bs) return;', C)


class InfilPumpSettledTest(unittest.TestCase):
    def test_settled_pump_skips_registry_walk(self):
        start = JS.index('  function pump(){')
        end = JS.index('  /* 设备自检', start)
        body = JS[start:end]
        marker = "if(S.done&&S.supDone&&S.locale===(S.locWant>0?String(S.locWant):''))"
        self.assertIn(marker, body)
        self.assertLess(body.index(marker), body.index('ensureNodes();'))


    def test_optional_support_failure_backs_off_without_hiding_success(self):
        self.assertIn('else S.supNext=Date.now()+5000;', JS)
        self.assertIn('if(S.supDone||!S.fns)return;', JS)
        self.assertIn('if(all){S.supDone=true;S.supNext=0;}', JS)

    def test_match_tick_still_revalidates_nodes(self):
        start = JS.index('  function tick(m){')
        end = JS.index('  /* off/auto/', start)
        self.assertIn('if(!ensureNodes())return', JS[start:end])


if __name__ == '__main__':
    unittest.main()
