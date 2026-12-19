from copy import deepcopy
import unittest

from pine_ta import TACall


def sequence(name, samples, *rest):
    call = TACall(name)
    return [call.update(sample, *rest) for sample in samples]


class PineTATest(unittest.TestCase):
    def test_moving_averages_warmup_seed_and_gaps(self):
        samples = [2, None, 4, 8, None, 10]
        self.assertEqual(sequence("sma", samples, 2), [None, None, 3, 6, 6, 9])
        self.assertEqual(sequence("rma", samples, 2), [None, None, 3, 5.5, 5.5, 7.75])
        expected = [2, 2, 3 + 1 / 3, 6 + 4 / 9, 6 + 4 / 9, 8 + 22 / 27]
        for actual, value in zip(sequence("ema", samples, 2), expected):
            self.assertAlmostEqual(actual, value)

    def test_atr_uses_prior_close_and_first_range(self):
        call = TACall("atr")
        self.assertIsNone(call.update(12, 10, 11, 2))
        self.assertEqual(call.update(17, 15, 16, 2), 4)
        self.assertEqual(call.update(16, 14, 15, 2), 3)

    def test_rsi_preserves_wilder_smoothing(self):
        self.assertEqual(sequence("rsi", [10, 12, 11, 12, 9], 2),
                         [None, None, 100 * 1 / 1.5, 80.0, 100 * .5 / 2.125])
        self.assertEqual(sequence("rsi", [1, 2, 3], 2)[-1], 100)
        self.assertEqual(sequence("rsi", [3, 2, 1], 2)[-1], 0)
        self.assertIsNone(sequence("rsi", [2, 2, 2], 2)[-1])

    def test_extrema_and_negative_offsets_at_ties_and_gaps(self):
        samples = [3, None, 3, 1, 1, None]
        self.assertEqual(sequence("highest", samples, 3), [None, None, 3, 3, 3, 1])
        self.assertEqual(sequence("highestbars", samples, 3), [None, None, 0, -1, -2, -1])
        self.assertEqual(sequence("lowest", samples, 3), [None, None, 3, 1, 1, 1])
        self.assertEqual(sequence("lowestbars", samples, 3), [None, None, 0, 0, 0, -1])
        self.assertEqual(sequence("highest", [None, None], 2), [None, None])

    def test_pivot_confirmation_is_causal_and_latest_equal_wins(self):
        samples = [1, 3, 3, 2, 1, 2]
        full = sequence("pivothigh", samples, 1, 1)
        self.assertEqual(full, [None, None, None, 3, None, None])
        self.assertEqual(sequence("pivotlow", samples, 1, 1), [None, None, None, None, None, 1])
        for i in range(len(samples)):
            self.assertEqual(sequence("pivothigh", samples[:i], 1, 1), full[:i])
        self.assertEqual(sequence("pivothigh", [1, 3, None, 1], 1, 1), [None] * 4)

    def test_change_and_crosses_use_positions_not_last_non_na(self):
        self.assertEqual(sequence("change", [2, None, 4, 5, 6], 2),
                         [None, None, 2, None, 2])
        self.assertEqual(sequence("change", [True, False, False]), [None, True, False])
        inputs = [0, 1, 2, None, 0, 1, 0, 1, 2]
        self.assertEqual(sequence("crossover", inputs, 1),
                         [False, False, True, False, False, False, False, False, True])
        self.assertEqual(sequence("crossunder", inputs, 1),
                         [False, False, False, False, False, False, True, False, False])
        self.assertEqual(sequence("cross", inputs, 1),
                         [False, False, True, False, False, False, True, False, True])

    def test_invalid_lookbacks_and_independent_realtime_snapshots(self):
        call = TACall("ema")
        self.assertEqual(call.update(10, 3), 10)
        for args in [(12, 4), (12, True), (12, 0), (float("inf"), 3), (3,)]:
            with self.assertRaises(ValueError):
                call.update(*args)
        speculative = deepcopy(call)
        self.assertEqual(speculative.update(30, 3), 20)
        self.assertEqual(call.update(14, 3), 12)
        for length in {-1, 10_001, 1.5}:
            with self.assertRaises(ValueError):
                TACall("highest").update(5, length)


if __name__ == "__main__":
    unittest.main()
