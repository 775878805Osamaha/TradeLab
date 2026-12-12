from dataclasses import replace
import unittest

from quant_lab.forecast_stage11 import audit_ensemble, audit_sample_stream, evaluate_stage10_receipt
from quant_lab.kronos_grid_adapter import Candle


T = (100, 200)


def path(price):
    return tuple(Candle(t, price, price+2, price-2, price+1, 3, 12) for t in T)


class EnsembleTest(unittest.TestCase):
    def test_one_invalid_candle_rejects_entire_path_but_does_not_modify_it(self):
        p = path(100)
        bad = (p[0], replace(p[1], high=100))
        r = audit_ensemble(((1, bad), (2, path(110))), T)
        self.assertEqual(r["accepted_ensemble"], (path(110),))
        self.assertEqual(r["base_rejected_paths"], 1)
        self.assertEqual(r["invalid_candles"], 1)
        self.assertEqual(r["attempts"][0]["violations"][0]["index"], 1)
        self.assertEqual(r["distribution_shift"][0]["conditional_minus_raw_median"], 5)
        self.assertEqual(bad[-1].high, 100)
        self.assertFalse(r["eligible_for_trade_simulation"])

    def test_retry_uses_distinct_attempts_and_stops_after_success(self):
        p = path(100)
        bad = (p[0], replace(p[1], low=101))
        a = audit_ensemble(((1, bad), (2, p), (3, path(110)), (4, path(120))),
                           T, minimum_valid=2, resample_budget=2)
        self.assertEqual([r["seed"] for r in a["attempts"]], [1, 2, 3])
        self.assertEqual(a["accepted_ensemble"], (p, path(110)))
        self.assertEqual(a["retry_attempts"], 1)
        self.assertEqual(a["base_rejection_rate"], 0.5)

    def test_seeded_sampling_is_lazy_and_bounded(self):
        calls = []
        p = path(100)

        def sample(seed, times):
            calls.append((seed, times))
            return p if seed != 1 else (p[0], replace(p[1], high=100))

        a = audit_sample_stream((1, 2, 3, 4), T, sample, minimum_valid=2, resample_budget=2)
        self.assertEqual(calls, [(1, T), (2, T), (3, T)])
        self.assertEqual(a["accepted_paths"], 2)
        with self.assertRaisesRegex(ValueError, "timestamp"):
            audit_sample_stream((5,), (200, 100), sample)
        self.assertEqual(len(calls), 3)

    def test_failed_budget_is_not_emitted_as_usable(self):
        p = path(100)
        negative = (p[0], replace(p[1], volume=-1))
        a = audit_ensemble(((1, p), (2, negative)), T, minimum_valid=2, resample_budget=1)
        self.assertEqual(a["accepted_paths"], 1)
        self.assertEqual(a["shortfall"], 1)
        self.assertEqual(a["accepted_ensemble"], ())
        self.assertEqual(a["violation_counts"], {"negative_activity": 1})

    def test_no_accepted_paths_always_report_insufficient(self):
        p = path(100)
        bad = (p[0], replace(p[1], high=0))
        a = audit_ensemble(((1, bad),), T)
        self.assertEqual(a["shortfall"], 1)
        self.assertIsNone(a["distribution_shift"][1]["accepted_close_quantiles"])

    def test_rejects_timestamps_seeds_and_nonfinite_fields(self):
        with self.assertRaisesRegex(ValueError, "unique"):
            audit_ensemble(((1, path(100)), (1, path(101))), T)
        with self.assertRaisesRegex(ValueError, "timestamp"):
            audit_ensemble(((1, path(100)),), (50, 200))
        a = path(100)
        with self.assertRaisesRegex(ValueError, "non-finite"):
            audit_ensemble(((1, (replace(a[0], close=float("nan")), a[1])),), T)

    def test_tampered_receipt_fails_before_loading_paths(self):
        receipt = {"diagnostic": {}, "sha256": "bad"}
        with self.assertRaisesRegex(ValueError, "provenance"):
            evaluate_stage10_receipt(receipt)
