from dataclasses import replace
import unittest

from pine_strategy_evidence import Observation, RunIdentity, _PROPERTIES, compare


class PineStrategyEvidenceTest(unittest.TestCase):
    def setUp(self):
        self.ident = RunIdentity("a"*64, "TEST:EX", "60", "standard", "regular",
                                 "America/New_York", "UTC", "0.001", "1", {"tf": "120"},
                                 {key: 0 for key in _PROPERTIES}, {"TEST:EX/60":"b"*64},
                                 1000, "historical", "script_evaluation")

    def run_tapes(self, a, b, ident=None, **kwargs):
        return compare(self.ident, ident or self.ident, a, b,
                       expected_chart_opens=[1000, 2000], prior_closed_count=0, **kwargs)

    @staticmethod
    def state(t, **fields):
        return Observation(t, "bar", 0, dict(time_close=t+500, closed_count=0, open_count=0,
                           position_size=0, position_avg_price=None, netprofit=0, openprofit=0,
                           equity="10000") | fields)

    @staticmethod
    def trade(n=0, **fields):
        return Observation(2000, "closed", n, dict(entry_time=1000, exit_time=2000,
                           entry_id="L", exit_id="L X", size=1, entry_price=21, exit_price=20,
                           commission=0, profit=-1) | fields)

    def test_session_short_closes_and_multiple_trades(self):
        rows = [self.state(1000), self.state(2000, closed_count=2), self.trade(), self.trade(1)]
        out = self.run_tapes(rows, list(reversed(rows)))
        self.assertEqual(("matched_observed_fields",4,34), (out.status,out.compared_records,out.compared_fields))

    def test_setting_provenance_rejects_different_history_and_phase(self):
        for key, value in (("state_origin_ms",500), ("bar_evaluation_phase","post_fill"),
                           ("inputs",{"tf":"60"}), ("execution_mode","replay")):
            with self.subTest(key=key):
                out = self.run_tapes([], [], replace(self.ident, **{key:value}))
                self.assertEqual(("incompatible_context",key), (out.status,out.first_difference.field))

    def test_missing_properties_are_not_assumed(self):
        out = self.run_tapes([], [], replace(self.ident, properties={"currency":"USD"}))
        self.assertEqual("invalid_context", out.status)
        self.assertIn("properties.margin_long", out.first_difference.actual)

    def test_missing_no_signal_bar_and_closes_rejected(self):
        a = self.state(1000)
        b = self.state(2000, closed_count=1)
        for seq in ([a], [a,b]):
            out = self.run_tapes(seq, seq)
            self.assertEqual("incomplete_tape", out.status)
            self.assertEqual(2000, out.first_difference.key[0])

    def test_equal_trade_count_does_not_mask_fill_difference(self):
        rows = [self.state(1000), self.state(2000, closed_count=1)]
        left = rows + [self.trade()]
        right = rows + [self.trade(exit_price="20.001")]
        diff = self.run_tapes(left,right)
        self.assertEqual("exit_price",diff.first_difference.field)
        self.assertEqual("matched_observed_fields",self.run_tapes(left,right,tolerances={"exit_price":".001"}).status)

    def test_duplicate_and_nonfinite_values_rejected(self):
        row = self.state(1000)
        with self.assertRaisesRegex(ValueError,"duplicate"):
            self.run_tapes([row,row],[row])
        with self.assertRaisesRegex(ValueError,"non-finite"):
            self.state(1000,equity="NaN")

    def test_requested_na_is_distinct_from_absent(self):
        ref = [self.state(1000,raw_stop=None), self.state(2000)]
        mismatch = self.run_tapes(ref, [self.state(1000), self.state(2000)])
        self.assertEqual("raw_stop",mismatch.first_difference.field)

    def test_trade_ordinal_hole_is_incomplete(self):
        rows = [self.state(1000),self.state(2000,closed_count=1),self.trade(2)]
        self.assertEqual("incomplete_tape",self.run_tapes(rows,rows).status)
