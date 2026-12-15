"""Pine arrays: rank, interpolated quantiles, and immutable standardization."""
import unittest

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_runtime import Bar, PineRuntime


class ArrayQuantileTests(unittest.TestCase):
    def test_rank_includes_ties_at_the_inspected_position(self):
        sample = PineArray("float", [9, 5, None, 5, 3])
        self.assertEqual(dispatch_array("percentrank", sample, 1), 75)
        self.assertEqual(dispatch_array("percentrank", sample, 4), 25)
        self.assertIsNone(dispatch_array("percentrank", sample, 2))
        self.assertIsNone(dispatch_array("percentrank", PineArray("float"), 0))
        with self.assertRaises(PineCollectionError):
            dispatch_array("percentrank", sample, 5)

    def test_quantile_interpolates_safely_and_preserves_integer_order(self):
        sample = PineArray("float", [-1e308, None, 1e308])
        for pct, outcome in [(0, -1e308), (25, -5e307), (50, 0), (75, 5e307), (100, 1e308)]:
            self.assertEqual(dispatch_array("percentile_linear_interpolation", sample, pct), outcome)
        n = 2**53
        precise = PineArray("int", [n, n + 3, None])
        self.assertEqual(dispatch_array("percentile_linear_interpolation", precise, 50), n + 1)
        self.assertEqual(dispatch_array("percentile_nearest_rank", precise, 50), n)

    def test_standardization_preserves_order_and_missing_positions_without_mutation(self):
        sample = PineArray("float", [1e308, None, -1e308])
        derived = dispatch_array("standardize", sample)
        self.assertEqual(derived.values, (1.0, None, -1.0))
        self.assertEqual(sample.values, (1e308, None, -1e308))
        equal = dispatch_array("standardize", PineArray("float", [9.0, 9.0, None]))
        self.assertEqual(equal.values, (None, None, None))
        self.assertEqual(dispatch_array("standardize", PineArray("int", [10, 20])).values, (-1, 1))

    def test_actual_pine_v5_and_v6_named_method_and_replay(self):
        source = '''indicator("Quantile witness")
a = array.from(1.0, 3.0, 7.0, 9.0)
array<float> z = array.standardize(id=a)
plot(array.percentile_linear_interpolation(percentage=25, id=a))
plot(a.percentrank(index=2))
plot(z.get(0))
plot(a.get(0))
'''
        for version in (5, 6):
            for mode in ("historical", "replay"):
                e = PineRuntime(f"//@version={version}\n" + source)
                frame = e.step(Bar(0, 60000, 1, 1, 1, 1, 1), mode=mode)
                observed = [v for _,v in frame.plots]
                self.assertEqual(observed[:2], [2.5, 75])
                self.assertAlmostEqual(observed[2], -4 / (10**0.5))
                self.assertEqual(observed[3], 1)


if __name__ == "__main__":
    unittest.main()
