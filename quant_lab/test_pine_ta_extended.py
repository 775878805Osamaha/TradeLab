from copy import deepcopy
import unittest

from pine_ta_extended import TAExtendedCall, make_ta_call


class ExtendedPineTATests(unittest.TestCase):
    def test_tr_prior_close_gaps_and_na_overloads(self):
        calls = [make_ta_call("tr"), make_ta_call("tr")]
        bars = [(12, 10, 11), (17, 15, 16), (14, 13, None), (18, 16, 17),
                (None, 12, 13), (16, 14, 15)]
        self.assertEqual([calls[0].update(*bar, False) for bar in bars],
                         [None, 6, 3, None, None, 3])
        self.assertEqual([calls[1].update(*bar, True) for bar in bars],
                         [2, 6, 3, 2, None, 3])

    def test_supertrend_wilder_seed_and_two_flips(self):
        bars = [(11, 9, 10), (11, 9, 10), (14, 12, 13), (14, 12, 13), (9, 7, 8)]
        values = [(None, 1), (12, 1), (10, -1), (10.5, -1), (12.25, 1)]
        call = TAExtendedCall("supertrend")
        self.assertEqual([call.update(*row, 1, 2) for row in bars], values)

    def test_supertrend_strict_cross_and_band_equality(self):
        call = TAExtendedCall("supertrend")
        self.assertEqual(call.update(10, 10, 10, 0, 1), (10, 1))
        self.assertEqual(call.update(12, 8, 11, 0, 1), (10, -1))
        # Previous bands both equal 10; branch compares line to upper band.
        self.assertEqual(call.update(10, 10, 10, 0, 1), (10, 1))

    def test_supertrend_na_retains_previous_bands_and_recovers(self):
        call = TAExtendedCall("supertrend")
        self.assertEqual(call.update(11, 9, 10, 1, 1), (12, 1))
        self.assertEqual(call.update(None, None, None, 1, 1), (None, 1))
        self.assertEqual(call.update(13, 11, 12, 1, 1), (12, 1))
        self.assertEqual(call.update(14, 12, 13, None, 1), (None, 1))
        self.assertEqual(call.update(14, 12, 13, 1, 1), (15, 1))

    def test_rollback_clone_validation_and_causal_prefix(self):
        call = TAExtendedCall("supertrend")
        call.update(11, 9, 10, 1, 2)
        with self.assertRaises(ValueError):
            call.update(15, 12, 13, 1, 3)
        with self.assertRaises(ValueError):
            call.update(15, 12, 13, float("nan"), 2)
        provisional = deepcopy(call)
        self.assertNotEqual(provisional.update(21, 19, 20, 1, 2),
                            call.update(11, 9, 10, 1, 2))
        values = [(11, 9, 10), (11, 9, 10), (14, 12, 13), (9, 7, 8)]
        def replay(bars):
            kernel = TAExtendedCall("supertrend")
            return [kernel.update(*row, 1, 2) for row in bars]
        for n in range(len(values)):
            self.assertEqual(replay(values[:n]), replay(values)[:n])


if __name__ == "__main__":
    unittest.main()
