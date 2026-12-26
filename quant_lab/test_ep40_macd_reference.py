"""Regression evidence for the chart and Pine MACD initialization mismatch."""
import unittest

from ep40_price_reference import compare, compare_scalars
from pine_ta_extended import MACDCall
from pine_ta import TACall
from pine_runtime import Bar, PineRuntime
from pine_replay_checkpoint import capture, restore


class MACDReference(unittest.TestCase):
    def test_saved_v2_closed_prefix_with_reordered_arguments(self):
        for version in (5, 6):
            rows = compare(version)['rows']
            for k, row in rows.items():
                self.assertEqual(row['different'], 0, (version, k, row['first_difference']))
                self.assertEqual(row['numeric'] + row['both_missing'],
                                 5325 if k in ('supertrend', 'direction') else 5334)
            self.assertEqual([rows[k]['both_missing'] for k in ('macd','signal','histogram')],
                             [25, 33, 33])

    def test_scalar_reference_window_and_disclosed_warmup(self):
        for version in (5, 6):
            result = compare_scalars(version)
            self.assertEqual(result['warmup'], 300)
            for name, stats in result['rows'].items():
                self.assertEqual(stats['compared'], 698)
                self.assertIsNone(stats['first_difference'], (name, stats))
                self.assertEqual(stats['different'], 0)
                self.assertLessEqual(stats['max_error'], 1e-6)
                self.assertLessEqual(stats['warmup_differences'], result['warmup'])

    def test_reject_stale_smoothers_and_dynamic_lengths(self):
        old = MACDCall()
        old.fast, old.slow, old.line = (TACall('ema') for _ in range(3))
        with self.assertRaisesRegex(ValueError, 'restart'):
            old.update(1., 2, 3, 2)
        current = MACDCall()
        self.assertEqual(current.update(10, 2, 3, 2), (None, None, None))
        for widths in ((2, 4, 2), (2, 3, True), (2, 3, 0), (2, 3, 10001)):
            with self.assertRaises(ValueError):
                current.update(100, *widths)
        self.assertEqual(current.update(None, 2, 3, 2), (None, None, None))
        self.assertEqual(current.update(12, 2, 3, 2), (None, None, None))
        self.assertAlmostEqual(current.update(9, 2, 3, 2)[0], -2/3)

    def test_replay_restores_before_each_seed_and_retains_standalone_ema(self):
        code = """//@version=6
indicator("Seed continuation")
[m,s,h]=ta.macd(close,2,4,3)
plot(m)
plot(s)
plot(h)
plot(ta.ema(close,4))
"""
        engine = PineRuntime(code)
        resumes = []
        for i in range(10):
            stamp = i*180000
            row = Bar(stamp, stamp+180000, 10, 22, 9, 10+i, 1)
            engine.chart_meta['chart.right_visible_bar_time'] = stamp
            step = engine.step(row, mode='replay')
            if i == 0:
                self.assertEqual(tuple(x[1] for x in step.plots), (None, None, None, 10))
            for existing in resumes:
                existing.chart_meta['chart.right_visible_bar_time'] = stamp
                self.assertEqual(existing.step(row, mode='replay'), step)
            if i <= 5:
                state = capture(i+1, (('macd', engine),), (('macd', step, None),))
                current = PineRuntime(code)
                restore(state, i+1, (('macd', current),), row)
                resumes.append(current)
