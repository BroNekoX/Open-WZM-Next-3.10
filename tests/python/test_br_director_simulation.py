# -*- coding: utf-8 -*-
"""Compile and execute the real BR director against a deterministic host image.

The game functions are fakes, so this checks director decisions, serialised native
calls, and recovery arithmetic rather than claiming that the game's bot brain moves.
Requires an x64 MSVC installation; the normal source checks still run without one.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
NATIVE = ROOT / 'tests/native'
SOURCE = ROOT / 'src/native/cmodule/br_director.c'


def vcvars64():
    vswhere = Path(os.environ.get('ProgramFiles(x86)', r'C:\Program Files (x86)')) / 'Microsoft Visual Studio/Installer/vswhere.exe'
    paths = []
    if vswhere.exists():
        try:
            r = subprocess.run([str(vswhere), '-latest', '-products', '*', '-property', 'installationPath'],
                               capture_output=True, text=True, timeout=10)
            if r.returncode == 0:
                paths.extend(Path(x.strip()) / 'VC/Auxiliary/Build/vcvars64.bat' for x in r.stdout.splitlines() if x.strip())
        except (OSError, subprocess.SubprocessError):
            pass
    return next((p for p in paths if p.is_file()), None)


def instrument(src):
    nearest = 'static int brd_nearest(u64 a, int n, const float *p) {'
    if src.count(nearest) != 1:
        raise AssertionError('nearest-node instrument anchor changed')
    src = src.replace(nearest, nearest + '\n    ++g_nearest;')
    regular = 'if (!bot || now < b->next_t) return;\n    b->next_t = now + 2500;'
    gulag = '        b->next_t = now + 1000 + (id & 15) * 25;'
    # Fail rather than silently produce a test that observes nothing after a source move.
    if src.count(regular) != 1 or src.count(gulag) != 1:
        raise AssertionError('director decision instrumentation anchor changed')
    src = src.replace(regular, 'if (!bot || now < b->next_t) return;\n    brd_sim_decision();\n    b->next_t = now + 2500;')
    return src.replace(gulag, '        b->next_t = now + 1000 + (id & 15) * 25;\n        brd_sim_stage_decision();')


def rows(stdout):
    out = []
    for line in stdout.splitlines():
        words = line.split()
        if not words or words[0] not in ('NORMAL', 'DROPS', 'LARGE', 'DROP_COST', 'LATE', 'GULAG', 'DUEL', 'GULAG_RETURN', 'REFUSAL', 'SPAWN', 'REGROUP', 'TABLE', 'REVIVE', 'LIMIT', 'JUMP'):
            continue
        out.append((words[0], dict(x.split('=', 1) for x in words[1:] if '=' in x)))
    return out


@unittest.skipUnless(os.name == 'nt' and vcvars64(), 'needs x64 MSVC to execute the native director')
class BrDirectorExecutableSimulation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='wzm-br-sim-')
        d = Path(cls.tmp.name)
        (d / 'br_director_instrumented.inc').write_text(instrument(SOURCE.read_text(encoding='utf-8')),
                                                          encoding='utf-8', newline='\n')
        shutil.copy(NATIVE / 'br_director_sim_harness.c', d / 'harness.c')
        shutil.copytree(NATIVE / 'stubs', d / 'stubs')
        command = 'call "{}" >nul && cl /nologo /O2 /W3 /Fe:sim.exe harness.c /I stubs'.format(vcvars64())
        c = subprocess.run(command, shell=True, cwd=str(d), capture_output=True, timeout=60)
        if c.returncode:
            raise AssertionError('native simulation did not compile:\n' + c.stdout.decode('utf-8', 'replace')[-4000:])
        r = subprocess.run([str(d / 'sim.exe')], capture_output=True, timeout=30)
        if r.returncode:
            raise AssertionError('native simulation exited {}:\n{}'.format(r.returncode, r.stdout.decode('utf-8', 'replace')))
        cls.stdout = r.stdout.decode('ascii', 'replace')
        cls.raw = rows(cls.stdout)
        cls.normal = [v for k, v in cls.raw if k == 'NORMAL']
        cls.drop = [v for k, v in cls.raw if k == 'DROPS']
        cls.large = next(v for k, v in cls.raw if k == 'LARGE')
        cls.gulag = next(v for k, v in cls.raw if k == 'GULAG')
        cls.back = next(v for k, v in cls.raw if k == 'GULAG_RETURN')
        cls.refusal = next(v for k, v in cls.raw if k == 'REFUSAL')
        cls.spawn = next(v for k, v in cls.raw if k == 'SPAWN')
        cls.regroup = next(v for k, v in cls.raw if k == 'REGROUP')
        cls.table = next(v for k, v in cls.raw if k == 'TABLE')
        cls.revive = next(v for k, v in cls.raw if k == 'REVIVE')
        cls.limit = next(v for k, v in cls.raw if k == 'LIMIT')

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_bots_deploy_with_full_reservation_capacity(self):
        for n, row, drops in zip((16, 120, 96), self.normal, self.drop):
            self.assertEqual(float(row['deployed']), n)
            self.assertEqual(float(drops['nused']), n)
            self.assertEqual(len(drops['first'].split('|')), min(6, n))

    def test_large_node_table_deploys_with_bounded_sampling(self):
        row = self.large
        self.assertEqual(row['deployed'], '120')
        self.assertGreater(float(row['goal_calls']), 0)
        self.assertLessEqual(float(row['goal_calls']), float(row['decisions']))
        src = SOURCE.read_text(encoding='utf-8')
        self.assertIn('k > 0x249ef', src)
        self.assertIn('#define BRD_NODE_SCAN_MAX 20000', src)
        self.assertIn('brd_node_step(n)', src)
        self.assertNotIn('k > 20000', src)

    def test_random_spawn_sampling_and_late_node_population(self):
        cost = next(v for k, v in self.raw if k == 'DROP_COST')
        self.assertEqual(cost['scans'], '0', 'spawn sampling must not scan the table for a nearest node')
        self.assertEqual(self.spawn, {'count':'120','unique':'120','bad':'0','spread_x':'29700','spread_y':'29700','used':'120'})
        self.assertEqual(self.regroup['bad'], '0')
        self.assertGreater(int(self.regroup['count']), 15)
        late = next(v for k, v in self.raw if k == 'LATE')
        self.assertEqual(late, {'initial':'0', 'recovered':'8', 'residual':'0'})

    def test_spawn_uses_one_validated_static_snapshot(self):
        self.assertEqual(self.table, {'found':'1','index':'1','stale':'0','ok':'1','again':'2','bad':'0',
                                     'used':'2','duplicate':'1','near_x':'1100'})
        src = SOURCE.read_text(encoding='utf-8')
        self.assertNotIn('float *raw = brd_node', src, 'invalid nodes must not fall back to raw coordinates')
        self.assertNotIn('int k = brd_nearest2d(pos);', src, 'the index must keep the table it came from')
        self.assertIn('brd_spawn_reserve_snapshot(id, a, na, k, q)', src)
        self.assertIn('BRD_REGROUP_RADIUS2', src)
        self.assertNotIn('S.ncand', src)
        self.assertNotIn('S.cand', src)
        self.assertNotIn('int ncand; int cand[512]', src)
        self.assertNotIn('每局最多 32 次读取', src)
        self.assertIn('每台人机最多取样 32 次', src)

    def test_airborne_player_can_return_above_an_occupied_shore_node(self):
        row = next(v for k, v in self.raw if k == 'JUMP')
        self.assertEqual(row, {'teleports':'1','x':'29700','z':'4510','used':'1','owner':'10000','guest':'0'})

    def test_death_and_redeploy_release_reserved_ground(self):
        self.assertEqual(self.revive, {'before':'4','death':'3','exit':'2','drop0':'0','drop1':'0','spot1':'0'})

    def test_team_regroup_stays_near_and_keeps_existing_safe_drop(self):
        self.assertEqual(self.limit, {'teleports':'15','used':'16'})

    def test_many_bots_do_not_turn_every_poll_into_a_native_goal(self):
        small, large, verdansk = self.normal
        self.assertEqual(verdansk['n'], '96')
        self.assertLess(float(verdansk['goal_calls']), float(verdansk['decisions']) / 8)
        self.assertGreater(float(small['decisions']), 200)
        self.assertGreater(float(large['decisions']), 6 * float(small['decisions']))
        self.assertGreater(float(large['goal_calls']), 5 * float(small['goal_calls']))
        for row in (small, large, verdansk):
            self.assertEqual(row['accepted'], row['goal_calls'], 'every simulated server-thread goal call accepted')
        # 1775 recorded decisions produce 176 server-thread goal calls in the 45 s model.
        self.assertLess(float(large['goal_calls']), float(large['decisions']) / 8)

    def test_gulag_revive_gets_local_goals_only_while_in_arena(self):
        g, back = self.gulag, self.back
        self.assertGreater(float(g['stage_decisions']), 0)
        self.assertGreater(float(g['stage_goals']), 0)
        self.assertEqual(g['distinct_bots'], '32')
        self.assertGreater(float(g['first_ms']), 0)
        self.assertLess(float(g['first_ms']), 1500)
        self.assertEqual(back['new_staging_goals'], '0')
        self.assertEqual(back['stage_state_left'], '0')
        self.assertEqual(g['teleports'], '32', 'initial drops only: no timed-out map teleport in the arena')

    def test_duel_tracks_a_live_same_floor_rival_without_goal_churn(self):
        duel = next(v for k, v in self.raw if k == 'DUEL')
        self.assertEqual(duel, dict(immediate='1', initial='4', active='2', kept='4',
                                    redundant='0', followed='1', swapped='5', last='-1', mode='0'))

    def test_refused_return_to_circle_retries_at_decision_cadence(self):
        r = self.refusal
        times = [int(x) for x in r['type5_times'].split(',')]
        self.assertEqual(len(times), 4)
        self.assertEqual(r['type5_calls'], '4')
        self.assertEqual(r['mode'], '0')
        for a, b in zip(times, times[1:]):
            self.assertGreaterEqual(b - a, 2500)
            self.assertLessEqual(b - a, 2512, '16 ms simulation frame only; not the old 25 s mode timeout')


if __name__ == '__main__':
    unittest.main()
