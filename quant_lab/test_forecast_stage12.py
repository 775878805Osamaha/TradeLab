from dataclasses import asdict, replace
import unittest

from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, make_fixtures
from quant_lab.forecast_stage11 import audit_ensemble
from quant_lab.forecast_stage12 import close_ensemble, direction_grid, paired_diagnostics
from quant_lab.kronos_grid_adapter import Candle


class ForecastStage12Test(unittest.TestCase):
    def test_close_only_deliberately_does_not_project_geometry(self):
        b = Candle(100, 17, 16, 14, 17, 2, 100)
        self.assertEqual(close_ensemble(((b,),), (100,)), ((17,),))
        self.assertEqual(b.high, 16)
        for x in (0, -1, float("nan"), float("inf")):
            with self.assertRaisesRegex(ValueError, "invalid close-only"):
                close_ensemble(((replace(b, close=x),),), (100,))
        with self.assertRaisesRegex(ValueError, "invalid close-only"):
            close_ensemble(((b,),), (200,))

    def test_550_coverage_preserves_missing_origin(self):
        cases = [(origin, 32, h, 100, 110, (110,) if origin == 1 else ())
                 for origin in (1, 2) for h in range(1, 23)]
        g = direction_grid(cases)
        self.assertEqual(len(g), 550)
        self.assertTrue(all(c["opportunities"] == 2 and c["forecast_available"] == 1
                            and c["direction_hits"] == 1 and c["selection_coverage"] == .5 for c in g))
        self.assertEqual((g[0]["horizon"], g[0]["threshold_bps"]), (1, 5))
        self.assertEqual((g[-1]["horizon"], g[-1]["threshold_bps"]), (22, 125))
        with self.assertRaisesRegex(ValueError, "balanced"):
            direction_grid(cases[:-1])
        with self.assertRaisesRegex(ValueError, "duplicate"):
            direction_grid(cases + cases[:1])

    def test_tie_is_not_a_selected_forecast_and_flat_outcome_is_a_miss(self):
        g = direction_grid([(1, 32, i, 100, 100, (90,)) for i in range(1, 23)])
        self.assertTrue(all(c["direction_accuracy"] == 0 for c in g))
        g = direction_grid([(1, 32, i, 100, 100, (100,)) for i in range(1, 23)])
        self.assertTrue(all(c["direction_accuracy"] is None for c in g))

    def test_matched_scores_and_strict_retry_never_route_to_execution(self):
        groups = []
        for index, f in enumerate(make_fixtures()):
            fut = f.bars[max(CONTEXTS):]
            bad = (replace(fut[0], high=fut[0].low-1), *fut[1:])
            for ctx in CONTEXTS:
                paths = ((11, fut), (12, bad if index % 3 else fut), (13, fut))
                # Stop once strict minimum is met; third candidate is an opt-in retry.
                a = audit_ensemble(paths, [b.close_at_ms for b in fut], minimum_valid=2, resample_budget=1)
                groups.append(dict(origin=f.origin, context=ctx, base_paths=2,
                                   attempts=[dict(seed=s, bars=[asdict(b) for b in p])
                                             for s, p in paths[:len(a["attempts"])]],
                                   audit=a["attempts"]))
        r = paired_diagnostics(groups)
        self.assertEqual(r["available_origin_contexts"], {
            "geometry_free_close": 24, "strict_base": 8, "strict_retry": 24})
        self.assertEqual(r["fully_matched_origin_contexts"], 8)
        self.assertEqual(r["coverage_sensitivity_on_captured_attempts"][2]["all"],
                         {"opportunities": 24, "strict_base": 8, "strict_retry": 24})
        self.assertFalse(r["eligible_for_trade_simulation"])
        self.assertFalse(r["execution_grid_executed"])
        self.assertFalse(r["holdout_opened"])
        self.assertEqual(r["non_trading_direction_grid"]["strict_base"][0]["opportunities"], 24)
        groups[0]["audit"][0]["raw_sha256"] = "tampered"
        with self.assertRaisesRegex(ValueError, "digests"):
            paired_diagnostics(groups)
