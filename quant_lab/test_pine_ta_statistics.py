from copy import deepcopy
from decimal import Decimal, localcontext
from math import isclose, nextafter
import unittest

from pine_ta_statistics import TAStatisticsCall, TA_STATISTICS_NAMES


def sequence(name, values, *args):
    call = TAStatisticsCall(name)
    return [call.update(value, *args) for value in values]


class PineTAStatisticsTests(unittest.TestCase):
    def test_dmi_reference_manual_direction_and_wilder_adx(self):
        bars = [(11, 9, 10), (13, 10, 12), (14, 11, 13), (13, 9, 10), (11, 8, 9)]
        expected = [(None, None, None), (None, None, None), (50, 0, None),
                    (150/7, 200/7, 400/7), (150/13, 400/13, .5*(400/7 + 500/11))]
        state = TAStatisticsCall("dmi")
        for bar, target in zip(bars, expected):
            actual = state.update(*bar, 2, 2)
            for x, y in zip(actual, target):
                if y is None:
                    self.assertIsNone(x)
                else:
                    self.assertAlmostEqual(x, y)
        self.assertNotIn("adx", TA_STATISTICS_NAMES)

    def test_dmi_directional_ties_zero_range_and_missing(self):
        call = TAStatisticsCall("dmi")
        self.assertEqual(call.update(10, 10, 10, 1, 1), (None, None, None))
        self.assertEqual(call.update(10, 10, 10, 1, 1), (None, None, None))
        self.assertEqual(call.update(12, 8, 11, 1, 1), (0, 0, 0))
        self.assertEqual(call.update(14, 9, 12, 1, 1), (40, 0, 100))
        self.assertEqual(call.update(None, 9, 12, 1, 1), (40, 0, 100))
        self.assertEqual(call.update(15, 9, 12, 1, 1), (40, 0, 100))

    def test_population_and_sample_statistics_ignore_na_observations(self):
        self.assertEqual(sequence("variance", [1, None, 3, None, 5], 2),
                         [None, None, 1, 1, 1])
        self.assertEqual(sequence("variance", [1, 3], 2, False)[-1], 2)
        self.assertEqual(sequence("stdev", [1, 3], 2)[-1], 1)
        self.assertIsNone(sequence("stdev", [1], 1, False)[-1])
        self.assertEqual(sequence("bb", [1, 3], 2, -1)[-1], (2, 1, 3))
        self.assertEqual(sequence("bb", [1, 3], 2, 2), [(None,)*3, (2, 4, 0)])
        self.assertEqual(sequence("wma", [1, None, 4, 7], 2), [None, None, 3, 6])

    def test_bandwidth_and_mean_deviation_share_non_na_window(self):
        rows = [1, None, 3, None, 7, 8]
        widths = sequence("bbw", rows, 2, 2)
        bands = sequence("bb", rows, 2, 2)
        self.assertEqual(widths, [(hi-lo)/mid if mid else None for mid, hi, lo in bands])
        self.assertEqual(widths[:5], [None, None, 2, 2, 1.6])
        self.assertEqual(sequence("dev", rows, 2), [None, None, 1, 1, 2, .5])
        self.assertIsNone(sequence("bbw", [-1, 1], 2, 2)[-1])
        self.assertIsNone(sequence("bbw", [1, 2], 2, None)[-1])
        for i in range(len(rows)):
            self.assertEqual(sequence("bbw", rows[:i], 2, 2), widths[:i])

    def test_finite_extreme_dispersion_does_not_lose_individual_outputs(self):
        self.assertEqual(sequence("stdev", [-1.7e308, 1.7e308], 2)[-1], 1.7e308)
        self.assertEqual(sequence("dev", [-1.7e308, 1.7e308], 2)[-1], 1.7e308)
        self.assertIsNone(sequence("variance", [-1.7e308, 1.7e308], 2)[-1])
        self.assertIsNone(sequence("stdev", [-1.7e308, 1.7e308], 2, False)[-1])
        self.assertEqual(sequence("bb", [1e308, 1e308], 2, 2)[-1], (1e308,)*3)
        mid, upper, lower = sequence("bb", [1e308, 1.6e308], 2, 2)[-1]
        self.assertTrue(isclose(mid, 1.3e308))
        self.assertIsNone(upper)  # specifically this band is unrepresentable
        self.assertTrue(isclose(lower, 7e307))
        self.assertTrue(isclose(sequence("bbw", [1e308, 1.6e308], 2, 2)[-1], 12/13))

        self.assertTrue(isclose(sequence("dev", [-9e307, -9e307, 1.7e308], 3)[-1], (26/22.5)*1e308))

    def test_scaled_deviation_against_independent_decimal_oracle(self):
        for rows in ([1e-200, 3e-200], [1e-161, 2e-161], [1e160, 1.01e160, 9.8e159],
                     [1e308, nextafter(1e308, float("inf"))], [5e-324, 1.5e-323]):
            for biased in (False, True):
                with self.subTest(rows=rows, biased=biased), localcontext() as ctx:
                    ctx.prec = 100
                    samples = list(map(Decimal.from_float, rows))
                    mean = sum(samples) / len(samples)
                    exact = sum((x-mean)**2 for x in samples) / (len(samples) - (not biased))
                    got = sequence("stdev", rows, len(rows), biased)[-1]
                    expected = float(exact.sqrt())
                    self.assertTrue(isclose(got, expected, rel_tol=1e-14), (got, expected))
        self.assertEqual(sequence("variance", [1e-200, 3e-200], 2)[-1], 0.0)

    def test_real_runtime_rollback_and_replay_checkpoint_preserve_extreme_window(self):
        from pine_replay_checkpoint import capture, restore
        from pine_runtime import Bar, PineRuntime
        body = """
indicator("Dispersion near binary extremes")
src = bar_index == 1 ? na : close * 1e307
[center, top, bottom] = ta.bb(src, 2, 2)
plot(ta.stdev(src, 2))
plot(ta.variance(src, 2))
plot(ta.dev(src, 2))
plot(ta.bbw(src, 2, 2))
plot(center)
plot(top)
plot(bottom)
"""
        for version in (5, 6):
            live, replay, resumed = (PineRuntime(f"//@version={version}" + body) for _ in range(3))
            for i, price in enumerate((10, 12, 16, 10, 10)):
                start = i * 60_000
                closed = Bar(start, start+60_000, price, price+1, price-1, price, 100)
                tick = Bar(start, start+60_000, price, price+1, price-1, price-1, 80)
                live.step(tick, mode="realtime", confirmed=False)
                accepted = live.step(closed, mode="realtime", confirmed=True)
                replay.chart_meta["chart.right_visible_bar_time"] = start
                reference = replay.step(closed, mode="replay")
                self.assertEqual(accepted.plots, reference.plots)
                if i == 2:
                    sd, var, dev, width, center, top, bottom = [v for _,v in reference.plots]
                    self.assertTrue(isclose(sd, 3e307))
                    self.assertIsNone(var)
                    self.assertTrue(isclose(dev, 3e307))
                    self.assertTrue(isclose(width, 12/13))
                    self.assertTrue(isclose(center, 1.3e308))
                    self.assertIsNone(top)
                    self.assertTrue(isclose(bottom, 7e307))
                    checkpoint = capture(i+1, (("amp", replay),), (("amp", reference, None),))
                    restore(checkpoint, i+1, (("amp", resumed),), closed)
                elif i > 2:
                    resumed.chart_meta["chart.right_visible_bar_time"] = start
                    self.assertEqual(resumed.step(closed, mode="replay"), reference)

    def test_roc_and_linreg_are_positional(self):
        self.assertEqual(sequence("roc", [2, None, 3, 5, 6], 2), [None, None, 50, None, 100])
        self.assertIsNone(sequence("roc", [0, 3], 1)[-1])
        self.assertEqual(sequence("linreg", [1, 3, 5, None, 7, 9, 11], 3, 1),
                         [None, None, 3, None, None, None, 9])
        self.assertEqual(sequence("linreg", [1, 3, 5], 3, -1)[-1], 7)
        self.assertIsNone(sequence("linreg", [1], 1, 0)[-1])

    def test_copy_validation_and_prefix_invariance(self):
        call = TAStatisticsCall("variance")
        call.update(1, 2)
        fork = deepcopy(call)
        self.assertEqual(fork.update(3, 2), 1)
        with self.assertRaises(ValueError):
            call.update(3, 3)
        self.assertEqual(call.update(5, 2), 4)
        rows = [5, None, 6, 8, 2, 11]
        actual = sequence("linreg", rows, 3, 0)
        for i in range(len(rows)):
            self.assertEqual(sequence("linreg", rows[:i], 3, 0), actual[:i])


if __name__ == "__main__":
    unittest.main()
