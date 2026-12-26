"""Independent arithmetic and public Pine-language integration tests."""
from fractions import Fraction
import math
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_runtime import Bar, PineRuntime


def covariance_oracle(pairs, sample):
    rows = [(Fraction(x), Fraction(y)) for x, y in pairs if x is not None and y is not None]
    n = len(rows)
    sx = sum(x for x, _ in rows)
    sy = sum(y for _, y in rows)
    return (sum(x * y for x, y in rows) - sx * sy / n) / (n - sample)


class DistributionTests(unittest.TestCase):
    def test_covariance_matches_exact_oracle_without_losing_integer_differences(self):
        a = 2**53
        rows = [(a + 3, -a - 4), (a + 5, None), (a + 7, -a - 13),
                (None, -a - 77), (a + 11, -a - 15), (a + 13, -a - 20)]
        x, y = (PineArray("int", column) for column in zip(*rows))
        for sample in (False, True):
            expected = float(covariance_oracle(rows, sample))
            self.assertAlmostEqual(dispatch_array("covariance", x, y, not sample), expected)
            self.assertAlmostEqual(dispatch_array("covariance", y, x, not sample), expected)
        self.assertEqual(x.values, tuple(a for a, _ in rows))
        self.assertEqual(y.values, tuple(b for _, b in rows))

    def test_covariance_units_zero_variance_missing_and_invalid_inputs(self):
        x = PineArray("float", [-1e308, 1e308])
        tiny = PineArray("float", [-1e-308, 1e-308])
        self.assertAlmostEqual(dispatch_array("covariance", x, tiny), 1)
        self.assertEqual(dispatch_array("covariance", x, PineArray("int", (3, 3))), 0)
        self.assertIsNone(dispatch_array("covariance", x, PineArray("float", (None, None))))
        self.assertIsNone(dispatch_array("covariance", x, PineArray("int", (1, None)), False))
        self.assertEqual(dispatch_array("covariance", x, PineArray("int", (1, None))), 0)
        orthogonal = PineArray("float", [-1e308, -1e308, 1e308, 1e308])
        alternate = PineArray("float", [-1e308, 1e308, -1e308, 1e308])
        self.assertEqual(dispatch_array("covariance", orthogonal, alternate), 0)
        for bad in (x, PineArray("float", [0]), PineArray("string", ["3", "3"]), None):
            with self.assertRaises(PineCollectionError):
                dispatch_array("covariance", x, bad)
        with self.assertRaises(PineCollectionError):
            dispatch_array("covariance", x, tiny, 1)

    def test_nearest_rank_boundaries_and_modes_do_not_mutate_source(self):
        a = 2**53
        source = [a + 7, a + 3, None, a + 1, a + 7, a + 3]
        arr = PineArray("int", source)
        for pct, exact in ((0, a + 1), (20, a + 1), (20.01, a + 3),
                           (60, a + 3), (60.01, a + 7), (100, a + 7)):
            self.assertEqual(dispatch_array("percentile_nearest_rank", arr, pct), exact)
        self.assertEqual(dispatch_array("mode", arr), a + 3)
        self.assertEqual(dispatch_array("mode", PineArray("float", [None, 1, 2])), 1.0)
        self.assertIsNone(dispatch_array("mode", PineArray("int")))
        self.assertIsNone(dispatch_array("percentile_nearest_rank", PineArray("int", [None]), 50))
        self.assertEqual(arr.values, tuple(source))
        for pct in (-1, 101, True, float("inf"), float("nan")):
            with self.assertRaises(PineCollectionError):
                dispatch_array("percentile_nearest_rank", arr, pct)

    def test_v5_v6_named_and_postfix_calls_use_same_runtime_over_multiple_bars(self):
        script = """
indicator("Paired window distributions")
var array<float> x = array.from(1.0, 3.0, 3.0)
var array<float> y = array.from(5.0, 2.0, 2.0)
array.set(x, 0, close)
plot(array.covariance(id2=y, id1=x, biased=false))
plot((x).covariance(id2=y))
plot(array.percentile_nearest_rank(percentage=50, id=x))
plot(x.mode())
"""
        for version in (5, 6):
            runtime = PineRuntime(f"//@version={version}" + script)
            for index, close in enumerate((1, 8, 10)):
                row = Bar(60_000 * index, 60_000 * (index + 1), close, close, close, close, 1)
                out = tuple(value for _, value in runtime.step(row).plots)
                rows = [(close, 5), (3, 2), (3, 2)]
                for actual, expected in zip(out, (covariance_oracle(rows, True),
                                                   covariance_oracle(rows, False), 3, 3)):
                    self.assertTrue(math.isclose(actual, float(expected), rel_tol=1e-13))

    def test_provisional_updates_and_checkpoint_restore_preserve_paired_history(self):
        from pine_replay_checkpoint import capture, restore

        script = """
indicator("Paired rolling distribution")
var array<float> x = array.new_float()
var array<float> y = array.new_float()
x.push(close)
y.push(volume)
plot(array.covariance(x,y))
plot(x.percentile_nearest_rank(75))
plot(x.size())
"""
        for version in (5, 6):
            code = f"//@version={version}" + script
            reference, live, replay, restored = (PineRuntime(code) for _ in range(4))
            for i, close in enumerate((2, 8, 3, 2, 4, 4, 5)):
                start = i * 60_000
                row = Bar(start, start + 60_000, close, 50, close, close, i + 4)
                wrong = Bar(start, start + 60_000, close, 50, close, 50, i + 1)
                provisional = live.step(wrong, mode="realtime", confirmed=False)
                self.assertEqual(provisional.plots[-1][1], i + 1)
                answer = reference.step(row).plots
                self.assertEqual(live.step(row, mode="realtime").plots, answer)
                replay.chart_meta["chart.right_visible_bar_time"] = start
                actual = replay.step(row, mode="replay")
                self.assertEqual(actual.plots, answer)
                if i == 3:
                    state = capture(4, (("paired", replay),), (("paired", actual, None),))
                    restore(state, 4, (("paired", restored),), row)
                elif i > 3:
                    restored.chart_meta["chart.right_visible_bar_time"] = start
                    self.assertEqual(restored.step(row, mode="replay"), actual)
