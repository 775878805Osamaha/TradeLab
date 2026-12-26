from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest

from paper import Approval, OpenRequest, PaperBroker, PaperError, Quote


D = Decimal


class PaperBrokerTest(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.db = Path(folder.name) / "paper.sqlite"
        self.now = datetime(2026, 1, 1, 23, 59, 30, tzinfo=timezone.utc)
        self.rev = "a" * 64
        self.approved = (Approval("A", self.rev, "ETHUSDT", "0.001", "0.01"),)
        self.broker = self.reopen()
        self.order = OpenRequest("intent-1", "A", self.rev, "ETHUSDT", "95", "120")

    def reopen(self, **kwargs):
        return PaperBroker(self.db, **{"initial_cash":"10000", "approved":self.approved,
                                        "clock": lambda: self.now, **kwargs})

    def quote(self, bid="99", ask="100", *, age=0):
        return Quote("ETHUSDT", bid, ask, self.now - timedelta(seconds=age))

    def test_filled_quantity_respects_fee_spread_stop_and_cash(self):
        p = self.broker.submit(self.order, self.quote())
        self.assertEqual("filled", p["status"])
        basis = D(p["qty"]) * D("100") * D("1.0005") * D("1.001")
        stop_proceeds = D(p["qty"]) * D("95") * D(".9995") * D(".999")
        self.assertEqual(basis, D(p["basis"]))
        self.assertEqual(basis - stop_proceeds, D(p["risk_at_stop"]))
        self.assertLessEqual(D(p["risk_at_stop"]), D("100"))
        unit_loss = D(p["risk_at_stop"]) / D(p["qty"])
        self.assertGreater((D(p["qty"]) + D(".001")) * unit_loss, D("100"))
        self.assertEqual(D(self.broker.status()["cash"]), D("10000") - basis)

    def test_owner_approval_is_revision_and_symbol_scoped(self):
        wrong = replace(self.order, revision_sha256="b" * 64)
        self.assertEqual("not_owner_approved", self.broker.submit(wrong, self.quote())["reason"])
        with self.assertRaisesRegex(PaperError, "configuration"):
            self.reopen(approved=(Approval("A", "b"*64, "ETHUSDT", "0.001", "0.01"),))
        with self.assertRaisesRegex(PaperError, "policy"):
            self.reopen(risk_fraction="0.021")
        with self.assertRaisesRegex(PaperError, "configuration"):
            self.reopen(risk_fraction="0.02")

    def test_idempotent_result_after_restart_and_payload_conflict(self):
        result = self.broker.submit(self.order, self.quote())
        self.now += timedelta(minutes=1)
        self.assertEqual(result, self.reopen().submit(self.order, self.quote(age=60)))
        self.assertEqual(1, len(self.broker.audit()))
        with self.assertRaisesRegex(PaperError, "different order"):
            self.reopen().submit(replace(self.order, target="121"), self.quote())

    def test_parallel_same_key_has_one_fill_and_one_decision(self):
        with ThreadPoolExecutor(max_workers=8) as workers:
            results = list(workers.map(lambda _: self.broker.submit(self.order, self.quote()), range(12)))
        self.assertTrue(all(result == results[0] for result in results))
        self.assertEqual("filled", results[0]["status"])
        self.assertEqual(1, len(self.reopen().audit()))

    def test_parallel_different_keys_still_one_position(self):
        orders = [replace(self.order, request_id="trial-"+str(i)) for i in range(6)]
        with ThreadPoolExecutor(max_workers=6) as workers:
            results = list(workers.map(lambda order: self.broker.submit(order, self.quote()), orders))
        self.assertEqual(1, sum(row["status"] == "filled" for row in results))
        self.assertTrue(all(row.get("reason") == "position_already_open"
                            for row in results if row["status"] == "rejected"))

    def test_stale_crossed_future_and_off_tick_quotes_fail_closed(self):
        cases = [
            (self.quote(age=31), "stale_or_future_quote"),
            (self.quote(age=-1), "stale_or_future_quote"),
            (self.quote("100.01"), "crossed_quote"),
            (self.quote("99.001"), "invalid_tick_increment"),
        ]
        for i, (quote, expected) in enumerate(cases):
            result = self.broker.submit(replace(self.order, request_id="x-"+str(i)), quote)
            self.assertEqual(expected, result["reason"])
        self.assertIsNone(self.broker.status()["position"])
        self.assertEqual("filled", self.broker.submit(self.order, self.quote())["status"])

    def test_emergency_halt_survives_restart_and_allows_protective_exit(self):
        self.broker.submit(self.order, self.quote())
        self.broker.emergency_halt()
        other = self.reopen()
        self.assertEqual("emergency", other.status()["halt"])
        self.assertEqual("emergency",
                         other.submit(replace(self.order, request_id="next"), self.quote())["reason"])
        self.now += timedelta(seconds=1)
        closed = other.mark(self.quote("90", "91"))
        self.assertEqual("stop", closed["reason"])
        self.assertLess(D(closed["exit"]), D("90"))
        self.assertIsNone(other.mark(self.quote("90", "91")))
        self.assertEqual(["paper_open_decision", "halt", "paper_open_decision", "paper_close_fill"],
                         [row["type"] for row in self.reopen().audit()])

    def test_gap_exceeding_stop_risk_latches_daily_loss_across_midnight(self):
        opened = self.broker.submit(self.order, self.quote())
        self.now += timedelta(seconds=31)
        closed = self.broker.mark(self.quote("50", "51"))
        self.assertLess(D(closed["pnl"]), -D(opened["risk_at_stop"]))
        self.assertGreater(abs(D(closed["pnl"])), D("400"))
        self.assertEqual(self.reopen().status()["halt"], "daily_loss")
        self.assertEqual(self.reopen().status()["day"], "2026-01-02")
        self.assertEqual(self.reopen().status()["cash"], self.reopen().status()["equity"])

    def test_target_and_cash_reconciliation(self):
        opened = self.broker.submit(self.order, self.quote())
        self.now += timedelta(seconds=1)
        closed = self.reopen().mark(self.quote("121", "122"))
        self.assertEqual("target", closed["reason"])
        self.assertEqual(D(self.broker.status()["cash"]),
                         D("10000") - D(opened["basis"]) + D(closed["proceeds"]))
        self.assertGreater(D(closed["pnl"]), 0)

    def test_invalid_equity_latches_and_fails_closed(self):
        with sqlite3.connect(self.db) as db:
            db.execute("UPDATE wallet SET equity='invalid'")
        outcome = self.broker.submit(self.order, self.quote())
        self.assertEqual("invalid_equity", outcome["reason"])
        self.assertEqual("invalid_equity", self.reopen().status()["halt"])

    def test_reject_historical_or_conflicting_observed_quotes(self):
        self.broker.submit(self.order, self.quote())
        self.assertRaisesRegex(PaperError, "out_of_order_quote",
                               self.broker.mark, self.quote(age=1))
        self.assertRaisesRegex(PaperError, "conflicting_quote",
                               self.broker.mark, self.quote("50", "51"))
        self.assertIsNotNone(self.broker.status()["position"])


if __name__ == "__main__":
    unittest.main()
