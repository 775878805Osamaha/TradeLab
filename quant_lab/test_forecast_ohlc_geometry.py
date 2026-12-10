from dataclasses import asdict, replace
from unittest import TestCase

from quant_lab.forecast_ohlc_geometry import audit_ohlc_geometry
from quant_lab.kronos_grid_adapter import Candle


class TestForecastGeometry(TestCase):
    def setUp(self):
        self.clean = Candle(15, 100., 105., 98., 103., 10., 1030.)
        self.bad = Candle(20, 104., 101., 106., 102., 11., 1122.)

    def test_projection_is_opt_in_and_preserves_raw_receipt(self):
        path = self.clean, self.bad
        default = audit_ohlc_geometry(path, (15, 20))
        projection = audit_ohlc_geometry(path, (15, 20), project_for_diagnostics=True)
        self.assertIsNone(default["projection"])
        self.assertFalse(projection["eligible_for_trade_simulation"])
        self.assertEqual(default["raw_sha256"], projection["raw_sha256"])
        self.assertEqual(projection["violation_counts"], {
            "high_below_body": 1, "low_above_body": 1, "inverted_high_low": 1,
        })
        self.assertEqual(projection["body_gap_max"], 4.)
        self.assertEqual(projection["body_gap_median"], 3.5)
        self.assertEqual(projection["projection"]["breadcrumbs"], [
            asdict(self.clean), asdict(replace(self.bad, high=104., low=102.))
        ])
        self.assertEqual(path[1].high, 101.)
        self.assertEqual(path[1].low, 106.)

    def test_valid_candle_unchanged(self):
        both = audit_ohlc_geometry((self.clean,), (15,), project_for_diagnostics=True)
        self.assertEqual(both["raw_sha256"], both["projection"]["sha256"])
        self.assertFalse(both["violations"])
        self.assertFalse(both["eligible_for_trade_simulation"])

    def test_nonfinite_and_time_errors_are_not_projected(self):
        with self.assertRaisesRegex(ValueError, "timestamp mismatch"):
            audit_ohlc_geometry((self.bad,), (10,))
        with self.assertRaisesRegex(ValueError, "timestamp grid"):
            audit_ohlc_geometry((self.bad, self.bad), (20, 20))
        with self.assertRaisesRegex(ValueError, "non-finite"):
            audit_ohlc_geometry((replace(self.bad, close=float("nan")),), (20,),
                                project_for_diagnostics=True)

    def test_invalid_signs_audited_but_not_repaired(self):
        bad = replace(self.bad, close=-1, volume=-5)
        report = audit_ohlc_geometry((bad,), (20,))
        self.assertEqual(report["violation_counts"]["nonpositive_price"], 1)
        self.assertEqual(report["violation_counts"]["negative_activity"], 1)
        with self.assertRaisesRegex(ValueError, "cannot project"):
            audit_ohlc_geometry((bad,), (20,), project_for_diagnostics=True)
