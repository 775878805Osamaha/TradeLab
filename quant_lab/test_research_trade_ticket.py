from concurrent.futures import ThreadPoolExecutor
import json
from threading import Barrier
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

from intent_backtest import execute
from intent_risk_review import review
from pipeline import canonical
from research_trade_ticket import read, record
import test_intent_backtest as fixtures


class ResearchTradeTicketTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.IntentBacktestTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.root, self.lab = self.fixture.root, self.fixture.lab
        self.experiment, self.revision = self.fixture.freeze()

    def _qualify(self):
        backtest = execute(self.lab, self.experiment)
        risk = review(self.lab, self.experiment, persist=True)
        return {"backtest_sha256": backtest["sha256"], "risk_sha256": risk["sha256"]}

    def _record(self, **kwargs):
        return record(self.lab, self.experiment, **kwargs)

    def _read(self, pin, now):
        return read(self.root, self.experiment, expected_sha256=pin, now=now)

    def test_real_pine_links_dedup_and_expiry_boundary(self):
        pins = self._qualify()
        ticket = self._record(**pins, now=10_000)
        body = json.loads(ticket["body"])
        self.assertEqual(body["strategy_revision_sha256"], self.revision["revision_sha256"])
        self.assertEqual(body["confirmed_closed_trades"], 1)
        self.assertEqual(body["backtest_receipt_sha256"], pins["backtest_sha256"])
        self.assertEqual(body["risk_review_sha256"], pins["risk_sha256"])
        self.assertEqual((body["issued_at_utc_seconds"], body["expires_at_utc_seconds"]),
                         (10_000, 10_900))
        self.assertIsNone(body["proposal"])
        self.assertIsNone(body["market_snapshot"])
        self.assertIn("entry", body["unknown_fields"])
        self.assertIn("development_only_no_independent_validation", body["risk_review_reasons"])
        for key in ("qualification", "risk_approval", "paper_eligible", "execution_allowed",
                    "live_order_authority"):
            self.assertIs(body[key], False)
        self.assertEqual(self._record(**pins, now=10_899), ticket)
        self.assertEqual(self._read(ticket["sha256"], 10_899), ticket)
        expired = self._read(ticket["sha256"], 10_900)
        self.assertEqual(expired, {**ticket, "freshness": "expired"})
        self.assertEqual(self._record(**pins, now=10_901), expired)
        with self.assertRaisesRegex(ValueError, "later than"):
            self._read(ticket["sha256"], 9999)
        with self.lab.queue._transaction() as db:
            self.assertEqual(db.execute("SELECT count(*) FROM research_trade_tickets_v1").fetchone()[0], 1)

    def test_concurrent_record_is_one_immutable_ticket(self):
        pins = self._qualify()
        ready = Barrier(4)

        def issue(_):
            ready.wait(timeout=5)
            return self._record(**pins, now=12_000)

        with ThreadPoolExecutor(max_workers=4) as pool:
            records = list(pool.map(issue, range(4)))
        self.assertTrue(all(ticket == records[0] for ticket in records))
        with self.lab.queue._transaction() as db:
            self.assertEqual(db.execute("SELECT count(*) FROM research_trade_tickets_v1").fetchone()[0], 1)
        self.assertEqual(self._read(records[0]["sha256"], 12_001), records[0])

    def test_read_only_reopen_does_not_touch_db_or_need_original_market_data(self):
        ticket = self._record(**self._qualify(), now=5000)
        body = json.loads(ticket["body"])
        (self.root / body["development_data_sha256"]).unlink()
        db = self.root / "jobs.sqlite"
        original = db.read_bytes(), db.stat().st_mtime_ns
        with patch("intent_backtest.run_backtest", side_effect=AssertionError("recomputed")):
            self.assertEqual(self._read(ticket["sha256"], 5100), ticket)
        self.assertEqual((db.read_bytes(), db.stat().st_mtime_ns), original)

    def test_missing_risk_rejected_report_and_wrong_link_create_no_table(self):
        backtest = execute(self.lab, self.experiment)
        with self.assertRaisesRegex(ValueError, "Risk Officer"):
            self._record(backtest_sha256=backtest["sha256"], risk_sha256="0" * 64, now=50)
        with self.assertRaisesRegex(ValueError, "completed backtest"):
            self._record(backtest_sha256="0" * 64, risk_sha256="0" * 64, now=50)
        with self.lab.queue._transaction() as db:
            self.assertIsNone(db.execute("SELECT 1 FROM sqlite_master WHERE name='research_trade_tickets_v1'").fetchone())
        invalid = self.lab.strategy_registry().freeze(
            "bad-witness", '//@version=6\nstrategy("x")\nplot(\n',
            {}, author="local-author", engine_version="test",
        )
        bad = self.lab.record_development_intent(
            invalid["revision_sha256"], self.fixture.job)["experiment_sha256"]
        bad_test = execute(self.lab, bad)
        bad_risk = review(self.lab, bad, persist=True)
        with self.assertRaisesRegex(ValueError, "completed strategy"):
            record(self.lab, bad, backtest_sha256=bad_test["sha256"], risk_sha256=bad_risk["sha256"], now=50)

    def test_rehashed_replaced_ticket_fails_retained_pin_and_evidence(self):
        ticket = self._record(**self._qualify(), now=8000)
        forged = json.loads(ticket["body"])
        forged["paper_eligible"] = True
        forged["proposal"] = {"entry": "fabricated"}
        digest = self.lab.put(canonical(forged).encode())
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE research_trade_tickets_v1 SET ticket_sha256=? WHERE experiment=?",
                       (digest, self.experiment))
        with self.assertRaisesRegex(ValueError, "retained pin"):
            self._read(ticket["sha256"], 8200)
        with self.assertRaisesRegex(ValueError, "linked evidence"):
            self._read(digest, 8200)

    def test_cli_reopens_without_disclosing_paths_and_never_bootstraps(self):
        pins = self._qualify()
        command = [sys.executable, str(Path(__file__).with_name("research_trade_ticket.py"))]
        missing = self.root.parent / "not-created"
        args = ["record", self.experiment, "--backtest-sha256", pins["backtest_sha256"],
                "--risk-sha256", pins["risk_sha256"]]
        rejected = subprocess.run([*command, "--root", str(missing), *args],
                                  capture_output=True, text=True, timeout=10)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertNotIn(str(missing), rejected.stderr)
        self.assertFalse(missing.exists())
        base = [*command, "--root", str(self.root)]
        wrong = subprocess.run(
            [*base, "record", self.experiment, "--backtest-sha", "named-private-value",
             "--risk-sha256", pins["risk_sha256"]],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(wrong.returncode, 2)
        self.assertNotIn("named-private-value", wrong.stderr)
        with self.lab.queue._transaction() as db:
            self.assertIsNone(db.execute("SELECT 1 FROM sqlite_master WHERE name='research_trade_tickets_v1'").fetchone())
        first = subprocess.check_output([*base, *args], text=True, timeout=10)
        ticket = json.loads(first)
        same = subprocess.check_output([*base, "read", self.experiment,
                                        "--expected-sha256", ticket["sha256"]], text=True, timeout=10)
        self.assertEqual(first, same)
        self.assertNotIn(str(self.root), same)
        self.assertNotIn('strategy("local witness")', same)


if __name__ == "__main__":
    unittest.main()
