import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from freqtrade_order_audit import compare_order_fixture


def event(state, minute, price="100", quantity="1", reason=None, side="buy"):
    return dict(at_ms=1735689600000 + minute*60000, state=state, side=side,
                price=price, quantity=quantity, reason=reason or state)


class OrderEvidenceTests(unittest.TestCase):
    def compare(self, name, expected, external, sha=None):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"orders.json"
            raw = json.dumps(external).encode()
            path.write_bytes(raw)
            return compare_order_fixture(name, expected, path,
                                         external_sha256=sha or hashlib.sha256(raw).hexdigest())

    def test_pending_fill_and_timeout_are_distinct(self):
        expected = [event("placed", 0), event("filled", 1)]
        self.assertEqual(self.compare("pending_limit", expected, expected)["matched_events"], 2)
        timeout = [expected[0], event("cancelled", 2, None, None)]
        report = self.compare("pending_limit", expected, timeout)
        self.assertEqual(report["first_difference"]["field"], "at_ms")
        self.assertEqual(report["status"], "divergent")
        self.assertFalse(report["paper_or_live_activation"])

    def test_gap_stop_compares_actual_price(self):
        expected = [event("placed", 0, side="sell"), event("filled", 1, "95", side="sell")]
        outcome = [expected[0], event("filled", 1, "100", side="sell")]
        report = self.compare("stop", expected, outcome)
        self.assertEqual(report["first_difference"]["field"], "price")
        self.assertFalse(report["full_parity_certified"])

    def test_rejected_order_is_not_equal_to_resized_fill(self):
        expected = [event("rejected", 0, None, None, "min_notional")]
        outcome = [event("placed", 0), event("filled", 0)]
        report = self.compare("minimum_order", expected, outcome)
        self.assertEqual(report["first_difference"]["field"], "state")
        self.assertEqual(report["matched_events"], 0)

    def test_native_feature_gate(self):
        for case in ("nonzero_market_slippage", "volume_constrained_partial_fill"):
            report = compare_order_fixture(case, None, None, external_sha256=None)
            self.assertEqual(report["status"], "not_native")
            self.assertFalse(report["full_parity_certified"])

    def test_absence_partial_or_tampering_do_not_pass(self):
        expected = [event("placed", 0), event("filled", 1)]
        with self.assertRaisesRegex(ValueError, "partial"):
            self.compare("pending_limit", expected, [expected[0], event("filled", 1, quantity=".5")])
        with self.assertRaisesRegex(ValueError, "missing its explicit outcome"):
            self.compare("pending_limit", expected, expected[:1])
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            self.compare("pending_limit", expected, expected, "a"*64)


class OrderReferenceTests(unittest.TestCase):
    def test_stop_gap_uses_open_even_if_high_later_crosses_stop(self):
        from types import SimpleNamespace
        from freqtrade_order_audit import conservative_long_stop_price
        self.assertEqual(conservative_long_stop_price(SimpleNamespace(open=91, low=90, high=98), 95), 91)
        self.assertEqual(conservative_long_stop_price(SimpleNamespace(open=98, low=90, high=100), 95), 95)
        self.assertIsNone(conservative_long_stop_price(SimpleNamespace(open=98, low=96, high=100), 95))

    def test_pending_reference_detects_fill_and_refuses_missing_coverage(self):
        from datetime import datetime, timedelta, timezone
        from types import SimpleNamespace
        from freqtrade_order_audit import reference_pending_buy
        start = datetime(2025, 1, 1, tzinfo=timezone.utc)
        step = timedelta(minutes=1)
        bars = [SimpleNamespace(time=start+i*step, close_time=start+(i+1)*step, low=low, high=101)
                for i, low in enumerate([100, 99, 90])]
        params = dict(placement_ms=1735689600000, expires_ms=1735689720000, price=99, quantity=1)
        self.assertEqual(reference_pending_buy(bars, **params)[-1]["state"], "filled")
        params["price"] = 98
        self.assertEqual(reference_pending_buy(bars, **params)[-1]["state"], "cancelled")
        with self.assertRaisesRegex(ValueError, "contiguous"):
            reference_pending_buy(bars[::2], **params)
        with self.assertRaisesRegex(ValueError, "missing"):
            reference_pending_buy(bars[:2], **params)
