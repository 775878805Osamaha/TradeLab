"""Bounded Pine v5/v6 linear series quantile qualification."""
import unittest
from math import isfinite
from pathlib import Path

from pine_frontend import PineError
from pine_replay_checkpoint import capture, restore
from pine_runtime import PineRuntime
from pine_ta_statistics import TAStatisticsCall
from test_pine_series_percentile import VALUES, candle

PROGRAM = """
indicator("Interpolated quartiles")
src = bar_index == 2 or bar_index == 8 ? na : close
plot(ta.percentile_linear_interpolation(source=src, percentage=25, length=4), "Q1")
plot(ta.percentile_linear_interpolation(src,4,50), "Q2")
plot(ta.percentile_linear_interpolation(src,4,75), "Q3")
plot(ta.percentile_nearest_rank(src,4,25), "Nearest")
"""


class LinearSeriesPercentileTest(unittest.TestCase):
    def test_sparse_windows_and_independent_sorted_quartiles(self):
        # Bars 3..6 are 8,12,3,7; bars 4..7 are 12,3,7,12.
        expected = [(None,) * 3] * 6 + [
            (6.0, 7.5, 9.0), (6.0, 9.5, 12.0), (None,) * 3, (None,) * 3,
        ]
        for ver in (5, 6):
            vm = PineRuntime(f"//@version={ver}" + PROGRAM)
            outputs = [tuple(value for _, value in vm.step(candle(i)).plots)
                       for i in range(len(VALUES))]
            self.assertEqual([values[:3] for values in outputs], expected)
            self.assertEqual(outputs[3], (None, None, None, None))
            self.assertEqual(outputs[4][-1], 5.0)

    def test_native_capture_probe_runs_locally_with_distinct_witness_rows(self):
        probe = Path(__file__).with_name("pine_linear_percentile_probe.pine").read_text()
        vm = PineRuntime(probe)
        rows = [vm.step(candle(i)).logs for i in range(len(VALUES))]
        self.assertEqual(rows[6], ("tl-lin1 idx=6 q0=3 q25=6 q50=7.5 q75=9 q100=12",))
        self.assertEqual(rows[7], ("tl-lin1 idx=7 q0=3 q25=6 q50=9.5 q75=12 q100=12",))
        self.assertIn("q25=NaN", rows[8][0])

    def test_endpoints_singleton_and_opposite_finite_extremes(self):
        def both(p):
            kernel = TAStatisticsCall("percentile_linear_interpolation")
            self.assertIsNone(kernel.update(-1.7e308, 2, p))
            return kernel.update(1.7e308, 2, p)
        self.assertEqual(tuple(both(p) for p in (0, 50, 100)), (-1.7e308, 0.0, 1.7e308))
        self.assertTrue(isfinite(both(1)))
        one = TAStatisticsCall("percentile_linear_interpolation")
        self.assertEqual(one.update(31, 1, 17.5), 31.0)
        self.assertIsNone(one.update(None, 1, 17.5))
        self.assertEqual(one.update(19, 1, 100), 19.0)

    def test_replay_restore_and_unconfirmed_update_do_not_duplicate_samples(self):
        live, replay, resumed = (PineRuntime("//@version=6" + PROGRAM) for _ in range(3))
        for i in range(len(VALUES)):
            bar = candle(i)
            tick = type(bar)(bar.time, bar.time_close, bar.open, bar.high, bar.low,
                             bar.close + 1, bar.volume)
            live.step(tick, mode="realtime", confirmed=False)
            actual = live.step(bar, mode="realtime", confirmed=True)
            replay.chart_meta["chart.right_visible_bar_time"] = bar.time
            expected = replay.step(bar, mode="replay")
            self.assertEqual(actual.plots, expected.plots)
            if i == 5:
                state = capture(i + 1, (("lin", replay),), (("lin", expected, None),))
                restore(state, i + 1, (("lin", resumed),), bar)
            elif i > 5:
                resumed.chart_meta["chart.right_visible_bar_time"] = bar.time
                self.assertEqual(resumed.step(bar, mode="replay"), expected)

    def test_explicit_bounds_and_dynamic_length_remain_fail_closed(self):
        for args in ("close,0,25", "close,10001,25", "close,4,-0.01",
                     "close,4,100.01", "close,4,true", "close,4,60,1"):
            with self.subTest(args=args), self.assertRaises(PineError):
                vm = PineRuntime("//@version=6\nindicator(\"Q\")\n"
                                 "plot(ta.percentile_linear_interpolation(" + args + "))")
                vm.step(candle(0))
        kernel = TAStatisticsCall("percentile_linear_interpolation")
        kernel.update(1, 1, 0)
        with self.assertRaisesRegex(ValueError, "dynamic"):
            kernel.update(2, 2, 0)
