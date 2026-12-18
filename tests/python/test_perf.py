# -*- coding: utf-8 -*-
"""tools/perf.py 的纯函数测试：帧时间口径必须固定，不然 A/B 对比没有意义。

    python tests/python/test_perf.py
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import perf  # noqa: E402

F = 16_666_667          # 60 Hz 一帧（纳秒）
BASE = 1_000_000_000


def _rows(ts, refresh=F):
    text = str(refresh) + '\n' + '\n'.join('1 %d 2' % t for t in ts)
    return perf.parse_latency(text)


class ParseLatency(unittest.TestCase):
    def test_header_and_rows(self):
        refresh, rows = _rows([BASE, BASE + F, BASE + 2 * F])
        self.assertEqual(refresh, F)
        self.assertEqual(len(rows), 3)
        self.assertEqual(rows[1], (1, BASE + F, 2))

    def test_pending_frames_dropped(self):
        """未上屏（INT64_MAX）的帧不能算进统计，否则等待会被当成卡顿。"""
        _, rows = _rows([BASE, BASE + F, perf.INVALID, BASE + 2 * F])
        self.assertEqual(len(rows), 3)
        self.assertTrue(all(r[1] != perf.INVALID for r in rows))

    def test_garbage_ignored(self):
        refresh, rows = perf.parse_latency('abc\nnonsense line here\n1 2\n')
        self.assertEqual(refresh, 0)
        self.assertEqual(rows, [])

    def test_empty(self):
        self.assertEqual(perf.parse_latency(''), (0, []))


class Stats(unittest.TestCase):
    """一路 5 帧 + 一次 3 帧的等待 + 4 帧：p50 必须是 16.67 ms，jank 10%。"""

    def ts(self):
        return ([BASE + i * F for i in range(6)]
                + [BASE + 8 * F]
                + [BASE + 8 * F + (i + 1) * F for i in range(4)])

    def test_counts(self):
        st = perf.stats(self.ts(), F)
        self.assertEqual(st['frames'], 11)
        self.assertAlmostEqual(st['seconds'], 0.2, places=6)
        self.assertAlmostEqual(st['fps'], 50.0, delta=1e-3)   # F 不是精确的 1/60 s

    def test_percentiles(self):
        st = perf.stats(self.ts(), F)
        self.assertAlmostEqual(st['p50_ms'], 16.666667, places=5)
        self.assertAlmostEqual(st['max_ms'], 50.0, places=5)
        self.assertAlmostEqual(st['refresh_hz'], 60.0, places=3)

    def test_jank(self):
        st = perf.stats(self.ts(), F)
        self.assertAlmostEqual(st['jank_pct'], 10.0, places=6)
        self.assertAlmostEqual(st['big_jank_pct'], 10.0, places=6)

    def test_no_refresh_falls_back_to_median(self):
        st = perf.stats(self.ts(), 0)
        self.assertAlmostEqual(st['refresh_hz'], 60.0, places=3)

    def test_degenerate(self):
        self.assertEqual(perf.stats([], 0)['frames'], 0)
        self.assertEqual(perf.stats([BASE], 0)['frames'], 1)
        self.assertEqual(perf.stats([BASE, BASE], 0)['fps'], 0.0)


class Swappy(unittest.TestCase):
    def test_two_spellings(self):
        got = perf.parse_swappy('I Swappy: CPU frame time: 3.5ms\nW Swappy: GPU frame time = 7')
        self.assertEqual(got['cpu_ms'], [3.5])
        self.assertEqual(got['gpu_ms'], [7.0])

    def test_none(self):
        self.assertEqual(perf.parse_swappy('nothing'), {'cpu_ms': [], 'gpu_ms': []})


class Percentile(unittest.TestCase):
    def test_nearest_rank(self):
        vals = [1.0, 2.0, 3.0, 4.0]
        self.assertEqual(perf.percentile(vals, 0.0), 1.0)
        self.assertEqual(perf.percentile(vals, 0.5), 3.0)
        self.assertEqual(perf.percentile(vals, 1.0), 4.0)
        self.assertEqual(perf.percentile([], 0.5), 0.0)


if __name__ == '__main__':
    unittest.main()