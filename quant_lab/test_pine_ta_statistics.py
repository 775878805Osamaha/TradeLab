from copy import deepcopy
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
