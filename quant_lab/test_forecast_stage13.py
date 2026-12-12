from copy import deepcopy
import unittest

from quant_lab.forecast_stage13 import geometry_change, research_decision, signed_move_panel


class TestStage13(unittest.TestCase):
    def test_inverted_range_diagnostic_preserves_raw_and_emits_no_candles(self):
        raw = [dict(open=100, high=98, low=103, close=101),
               dict(open=100, high=104, low=99, close=102)]
        before = deepcopy(raw)
        g = geometry_change(raw)
        self.assertEqual(raw, before)
        self.assertEqual(g["changed"], 1)
        self.assertEqual(g["original_malformed"], 1)
        self.assertFalse(g["tradable_ohlc_emitted"])
        self.assertFalse(g["close_scores_change_by_construction"])
        self.assertGreater(g["mean_envelope_width_bps"], g["mean_native_signed_width_bps"])

    def test_invalid_geometry_input_is_not_sanitized(self):
        with self.assertRaisesRegex(ValueError, "positive finite"):
            geometry_change([dict(open=100, high=float("inf"), low=99, close=101)])
        with self.assertRaisesRegex(ValueError, "at least one"):
            geometry_change([])

    def test_cost_scenario_preserves_selected_and_opportunity_denominators(self):
        # selected long gains 100 bps; selected short loses 100 bps;
        # the absent and insignificant forecasts are not silently omitted.
        p = signed_move_panel([(100,101,101),(100,101,99),(100,100,None),(100,102,100.01)])
        self.assertEqual((p["opportunities"],p["forecast_available"],p["selected"]), (4,3,2))
        self.assertEqual(p["positive_direction_count"], 1)
        k = p["scores"][1]
        self.assertEqual(k["round_trip_sensitivity_bps"], 10)
        self.assertEqual(k["selected_mean_signed_move_less_haircut_bps"], -10)
        self.assertEqual(k["per_opportunity_mean_signed_move_less_haircut_bps"], -5)

    def test_no_selections_is_unscoreable_selected_not_zero(self):
        p = signed_move_panel([(100,101,100), (100,100,None)])
        self.assertEqual(p["selected"], 0)
        self.assertIsNone(p["scores"][0]["selected_mean_signed_move_less_haircut_bps"])
        self.assertEqual(p["scores"][0]["per_opportunity_mean_signed_move_less_haircut_bps"], 0)

    def test_even_complete_availability_is_not_permission_to_trade(self):
        r = {"available_origin_contexts":{"strict_retry":1}, "coverage":[{}],
             "synthetic_only":True, "holdout_opened":False, "eligible_for_trade_simulation":False}
        d = research_decision(r)
        for flag in ("paper_execution", "live_execution", "strategy_acceptance", "holdout_authorization"):
            self.assertFalse(d[flag])
        self.assertEqual(d["integration_default"], "off")
        r["eligible_for_trade_simulation"] = True
        with self.assertRaisesRegex(ValueError, "scope"):
            research_decision(r)
