from copy import deepcopy
from math import inf, nan, sqrt

import unittest

from pine_ta_stage12 import TAStage12Call


class Stage12TATests(unittest.TestCase):
    def test_invalid_length_does_not_initialize_kernel(self):
        for bad in [-1, 0, True, 1.5, 10_001]:
            with self.subTest(bad=bad):
                call = TAStage12Call("hma")
                with self.assertRaisesRegex(ValueError, "lookback"):
                    call.update(4, bad)
                assert call.update(4, 1) == 4
    
    
    def test_vwma_weighting_warmup_and_zero_volume_denominator(self):
        call = TAStage12Call("vwma")
        assert call.update(4, 3, 0) is None
        assert call.update(12, 3, 0) is None
        assert call.update(300, 3, 0) is None
        assert call.update(8, 3, 2) == 8
        self.assertAlmostEqual(call.update(11, 3, 5), 71 / 7)
        self.assertAlmostEqual(call.update(None, 3, 99), 71 / 106)
        self.assertAlmostEqual(call.update(30, 3, None), 71 / 106)
        self.assertAlmostEqual(call.update(2, 3, 1), 73 / 105)
        with self.assertRaisesRegex(ValueError, "changing lookback"):
            call.update(8, 4, 2)
    
    
    def test_hma_even_odd_integer_period_and_na_warmup(self):
        call = TAStage12Call("hma")
        # Period 4: WMA2, WMA4 and final WMA2. Missing source occupies a
        # carry-forward inner position but contributes no midpoint/output.
        actual = [call.update(x, 4) for x in [1, None, 2, 3, 4, 5, None, 6]]
        expected = [None, None, None, None, 119 / 30, 5, None, 29 / 5]
        for got, want in zip(actual, expected, strict=True):
            if want is None:
                self.assertIsNone(got)
            else:
                self.assertAlmostEqual(got, want)
        # Period 7 uses WMA3 and a final WMA2 (truncated sqrt(7)).
        odd = TAStage12Call("hma")
        ys = [odd.update(float(x), 7) for x in range(1, 11)]
        assert ys[:7] == [None] * 7
        for i in range(7, 10):
            self.assertAlmostEqual(ys[i], i + 1 + 1 / 3)
    
    
    def test_mfi_classifies_ties_as_neutral_and_missing_prior_as_dual_flow(self):
        call = TAStage12Call("mfi")
        rows = [(10, 9), (12, 2), (11, 1), (11, 999), (13, None),
                (14, 1), (None, 8), (15, 1), (16, 0), (17, 1)]
        ys = [call.update(p, 2, v) for p, v in rows]
        self.assertAlmostEqual(ys[2], 2400 / 35)
        assert ys[0] is None
        self.assertAlmostEqual(ys[1], 11400 / 204)
        assert ys[3:7] == [0, 0, 100, 100]
        self.assertAlmostEqual(ys[7], 2900 / 44)
        assert ys[8] == 50
        assert ys[9] == 100
        flat = TAStage12Call("mfi")
        assert [flat.update(5, 2, 1) for _ in range(4)] == [None, 50, None, None]
        zero = TAStage12Call("mfi")
        assert [zero.update(x, 2, 0) for x in (5, 6, 7)] == [None] * 3
    
    
    def test_anchored_vwap_reset_and_zero_or_missing_observations(self):
        call = TAStage12Call("vwap")
        assert call.update(1000, False, 100) is None
        assert call.update(10, True, 2) == 10
        assert call.update(40, False, 1) == 20
        assert call.update(None, False, 100) == 20
        assert call.update(60, False, 0) == 20
        assert call.update(90, True, 0) is None
        assert call.update(22, False, None) is None
        assert call.update(33, False, 1) == 33
    
    
    def test_anchored_vwap_bands_stable_near_large_price_baseline(self):
        call = TAStage12Call("vwap")
        p = 1e10
        assert call.update(p, False, 2, 2) == (None, None, None)
        assert call.update(p, True, 1, 2) == (p, p, p)
        mid, upper, lower = call.update(p + 4, False, 3, 2)
        assert mid == p + 3
        self.assertAlmostEqual(upper - mid, 2 * sqrt(3), delta=1e-6)
        self.assertAlmostEqual(mid - lower, 2 * sqrt(3), delta=1e-6)
        assert call.update(p + 8, True, 1, None) == (p + 8, None, None)
    
    
    def test_vwap_first_sample_does_not_form_infinite_times_zero(self):
        call = TAStage12Call("vwap")
        self.assertEqual(call.update(1e200, True, 1e200, 2), (1e200,) * 3)
        # Optional raw accumulators cannot enter the checkpoint as infinity.
        from pine_replay_checkpoint_codec import decode_graph, encode_graph
        resume = decode_graph(encode_graph(call))
        self.assertEqual(vars(resume), vars(call))
        self.assertEqual(resume.update(1e200, False, 1e100, 2), (1e200,) * 3)
        # Reset clears both the raw and central accumulators exactly.
        self.assertEqual(resume.update(11, True, 2, 2), (11, 11, 11))

    def test_vwap_failed_update_preserves_state_including_overload(self):
        call = TAStage12Call("vwap")
        call.update(1, True, 1e308, 1)
        before = dict(vars(call))
        # Weighted sum overflow after a first valid, enormous weight.
        with self.assertRaisesRegex(ValueError, "accumulator overflow"):
            call.update(1, False, 1e308, 1)
        self.assertEqual(vars(call), before)
        # A second input can make the running moment nonrepresentable.
        call.update(0, True, 1, 1)
        before = dict(vars(call))
        with self.assertRaisesRegex(ValueError, "accumulator overflow"):
            call.update(1e300, False, 1, 1)
        self.assertEqual(vars(call), before)
        self.assertEqual(call.update(2, False, 1, 1), (1, 2, 0))
        fresh = TAStage12Call("vwap")
        # A malformed multiplier fails before attaching this kernel to the
        # three-output overload. The subsequent scalar anchor is legal.
        with self.assertRaises(ValueError):
            fresh.update(3, True, 1, inf)
        self.assertEqual(fresh.update(3, True, 1), 3)

    def test_vwap_rejects_overflowed_offset_without_commit(self):
        call = TAStage12Call("vwap")
        call.update(0, True, 1, 2)
        before = dict(vars(call))
        with self.assertRaisesRegex(ValueError, "band overflow"):
            call.update(4, False, 1, 1e308)
        self.assertEqual(vars(call), before)
        self.assertEqual(call.update(2, False, 1, 1), (1, 2, 0))

    def test_vwap_rejects_overflowed_band_without_commit(self):
        call = TAStage12Call("vwap")
        price = 1e307
        self.assertEqual(call.update(price, True, 1, 1), (price,) * 3)
        before = deepcopy(call)
        source = 1.00000000000001e307
        weight = 1e-300
        # The spread is finite, but adding 1e307 to it is not. Preserve
        # the old accumulator instead of publishing inf or adding the row.
        sigma = (weight * (source - price) * (source - price)) ** .5
        mult = 1.75e308 / sigma
        with self.assertRaisesRegex(ValueError, "band overflow"):
            call.update(source, False, weight, mult)
        self.assertEqual(vars(call), vars(before))
        self.assertEqual(call.update(source, False, weight, 1),
                         before.update(source, False, weight, 1))

    def test_bad_argument_rejected(self):
        for name, args in [
            ("vwap", (1, 1, 2)), ("vwap", (1, True, nan)), ("vwap", (1, True, 1, inf)),
            ("vwma", (4, 2, -1)), ("mfi", (True, 2, 5)), ("hma", (1,)),
        ]:
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError):
                    TAStage12Call(name).update(*args)
    
    
    def test_checkpoint_rollback_and_context_state_are_independent(self):
        base = TAStage12Call("vwap")
        assert base.update(10, True, 2) == 10
        provisional = deepcopy(base)
        assert provisional.update(42, False, 2) == 26
        assert base.update(20, False, 2) == 15
        remote = TAStage12Call("vwap")
        assert remote.update(33, False, 50) is None
        assert remote.update(33, True, 50) == 33
        assert base.update(15, False, 1) == 15
        with self.assertRaisesRegex(ValueError, "overload"):
            base.update(100, True, 5, 2)
        assert base.update(15, False, 1) == 15
