import contextlib
import copy
import io
import json
import tempfile
import unittest
from pathlib import Path

from engine_compare import TraceError, compare, main, make_trace


START = "2024-01-02T00:00:00Z"
SIGNAL = "2024-01-02T00:01:00Z"
END = "2024-01-02T00:02:00Z"
EVENTS = [
    dict(at=START, type="bar", open="100", high="101", low="99", close="101", volume="1"),
    dict(at=SIGNAL, type="calculation", name="sma_1", value="101"),
    dict(at=SIGNAL, type="signal", name="enter_long", active=True),
    dict(at=SIGNAL, type="entry", price="102", quantity="0.01", execution_cost="0.10"),
    dict(at=END, type="exit", price="103", quantity="0.01", execution_cost="0.1",
         round_trip_cost="0.2", net="-0.19"),
]


def trace(engine="example-a", events=None, **overrides):
    values = dict(engine={"name": engine, "version": "1"}, data_sha256="a"*64,
                  strategy_sha256="b"*64,
                  source=dict(provider="binance", symbol="BTCUSDT", timeframe="1m",
                              scope="spot", price_basis="trade"),
                  window=dict(start=START, end=END),
                  execution=dict(fill_model="next-open-final-close", fee_bps=10, spread_bps=0,
                                 slippage_bps=5, initial_cash="1", quote_currency="USDT",
                                 size_model_sha256="c"*64, risk_policy_sha256="d"*64,
                                 contract_sha256="e"*64),
                  events=copy.deepcopy(EVENTS) if events is None else events)
    values.update(overrides)
    return make_trace(**values)


class EngineComparisonTests(unittest.TestCase):
    def test_same_config_normalizes_offsets_and_numeric_spellings(self):
        other = copy.deepcopy(EVENTS)
        other[1].update(at="2024-01-02T03:01:00+03:00", value=101)
        other[-1].update(net="-0.190000", price=103.0)
        a, b = trace(), trace("example-b", other)
        self.assertEqual(a["rules_sha256"], b["rules_sha256"])
        self.assertNotEqual(a["trace_sha256"], b["trace_sha256"])
        result = compare(a, b)
        self.assertEqual(result["status"], "matched_observed_events")
        self.assertEqual(result["events_compared"], 5)
        self.assertEqual(result["observed_stages"], ["bar", "calculation", "entry", "exit", "signal"])
        self.assertIsNone(result["first_divergence"])

    def test_first_calculation_not_later_fill_or_net(self):
        events = copy.deepcopy(EVENTS)
        events[1]["value"] = "101.000000002"
        events[3]["price"] = 105
        events[-1]["net"] = 100
        result = compare(trace(), trace("example-b", events))
        self.assertEqual(result["events_compared"], 1)
        self.assertEqual(result["first_divergence"], dict(
            index=1, at="2024-01-02T00:01:00.000000Z", stage="calculation",
            field="value", left="101", right="101.000000002", delta="0.000000002",
            allowed="0.000000001"))

    def test_absolute_tolerance_boundary_and_field_precision(self):
        other = copy.deepcopy(EVENTS)
        other[1]["value"] = "101.000000001"
        self.assertEqual(compare(trace(), trace("example-b", other))["status"], "matched_observed_events")
        other[1]["value"] = "101.0000000010000000000000000000000000001"
        self.assertEqual(compare(trace(), trace("example-b", other))["status"], "divergent")
        self.assertEqual(compare(trace(), trace("example-b", other), rel_tol="0.00000000002")["status"],
                         "matched_observed_events")

    def test_compact_exact_decimals_round_trip_through_trace_and_json(self):
        from decimal import Decimal
        a_events, b_events = copy.deepcopy(EVENTS), copy.deepcopy(EVENTS)
        a_exact = "1." + "2345678901" * 8 + "2e-50"
        b_exact = "1." + "2345678901" * 8 + "3e-50"
        self.assertLessEqual(len(a_exact), 96)
        a_events[1]["value"] = a_exact
        b_events[1]["value"] = b_exact
        a = json.loads(json.dumps(trace("vectorbt", a_events)))
        b = json.loads(json.dumps(trace("freqtrade", b_events)))
        result = compare(a, b, abs_tol="0")
        self.assertEqual(result["status"], "divergent")
        delta = result["first_divergence"]
        self.assertEqual((delta["index"], delta["field"]), (1, "value"))
        self.assertEqual(Decimal(delta["left"]), Decimal(a_exact))
        self.assertEqual(Decimal(delta["right"]), Decimal(b_exact))
        self.assertEqual(Decimal(delta["delta"]), Decimal("1e-131"))
        self.assertTrue(all(len(t["events"][1]["value"]) <= 96 for t in (a, b)))

        # Re-expressing the same number and round-tripping cannot change
        # canonical trace identity or invent a value difference.
        a_events[1]["value"] = a["events"][1]["value"]
        self.assertEqual(trace("vectorbt", a_events), a)
        self.assertEqual(compare(a, b, abs_tol="1e-50")["status"],
                         "matched_observed_events")

    def test_metadata_difference_before_any_events(self):
        a = trace()
        for field, b in (
            ("data_sha256", trace("b", data_sha256="f"*64)),
            ("strategy_sha256", trace("b", strategy_sha256="c"*64)),
            ("source.price_basis", trace("b", source=dict(provider="ctrader", symbol="BTCUSDT",
                 timeframe="1m", scope="demo-pseudonym-1", price_basis="bid"))),
            ("execution.fee_bps", trace("b", execution={**a["execution"], "fee_bps": 11})),
            ("window.end", trace("b", window={"start": START, "end": "2024-01-02T00:03:00Z"})),
        ):
            with self.subTest(field=field):
                report = compare(a, b)
                self.assertEqual(report["status"], "incompatible_metadata")
                self.assertEqual(report["events_compared"], 0)
                self.assertEqual(report["first_divergence"]["field"], field)

    def test_same_clock_event_order_and_missing_exit(self):
        swapped = [EVENTS[i] for i in (0, 1, 3, 2, 4)]
        a = trace()
        self.assertEqual(compare(a, trace("b", swapped))["first_divergence"]["field"], "type")
        result = compare(a, trace("b", EVENTS[:-1]))
        self.assertEqual(result["first_divergence"]["field"], "event_count")
        self.assertEqual(result["first_divergence"]["stage"], "exit")

    def test_timestamp_even_one_microsecond_is_exact(self):
        shifted = copy.deepcopy(EVENTS)
        shifted[1]["at"] = "2024-01-02T00:00:59.999999Z"
        result = compare(trace(), trace("b", shifted))
        self.assertEqual(result["first_divergence"]["field"], "at")
        self.assertEqual(result["first_divergence"]["at"], shifted[1]["at"])

    def test_empty_and_same_engine_never_attest_parity(self):
        self.assertEqual(compare(trace(events=[]), trace("b", []))["status"], "inconclusive_empty")
        self.assertEqual(compare(trace(), trace())["status"], "inconclusive_same_engine_identity")

    def test_missing_deceptive_and_tampered_fields_are_errors(self):
        a = trace()
        bad = copy.deepcopy(a)
        bad["events"][0]["volume"] = "2"
        with self.assertRaisesRegex(TraceError, "trace_sha256"):
            compare(a, bad)
        bad = copy.deepcopy(a)
        bad["execution"]["slippage_bps"] = "0"
        with self.assertRaisesRegex(TraceError, "rules_sha256"):
            compare(a, bad)
        for case in (
            dict(at="2024-01-02T00:00:00", type="signal", name="entry", active=True),
            dict(at=START, type="signal", name="entry", active=1),
            dict(at=START, type="calculation", name="rsi", value="NaN"),
            dict(at=START, type="entry", price="-3", quantity="1", execution_cost="0"),
            dict(at=START, type="bar", open=100, high=90, low=99, close=100, volume="1"),
            dict(at=END, type="exit", price=100, quantity="1", execution_cost="0"),
        ):
            with self.subTest(case=case), self.assertRaises(TraceError):
                trace(events=[case])
        with self.assertRaises(TraceError):
            trace(events=list(reversed(EVENTS)))
        with self.assertRaises(TraceError):
            trace(data_sha256="pretend-hash")
        with self.assertRaises(TraceError):
            trace(source={**a["source"], "provider": "synthetic"})

    def test_cli_comparison_rejects_duplicate_keys_and_nonfinite_json(self):
        with tempfile.TemporaryDirectory() as directory:
            a, b = (Path(directory) / name for name in ("left.json", "right.json"))
            a.write_text(json.dumps(trace()))
            b.write_text(json.dumps(trace("b")))
            result = io.StringIO()
            with contextlib.redirect_stdout(result):
                self.assertEqual(main([str(a), str(b)]), 0)
            self.assertEqual(json.loads(result.getvalue())["status"], "matched_observed_events")
            for attack in ('{"schema": 1,"schema":2}', '{"volume":NaN}', '{"volume":Infinity}'):
                b.write_text(attack)
                result = io.StringIO()
                with contextlib.redirect_stdout(result):
                    self.assertEqual(main([str(a), str(b)]), 2)
                self.assertEqual(json.loads(result.getvalue())["status"], "invalid_trace")
