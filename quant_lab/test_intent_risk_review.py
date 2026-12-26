"""Offline Risk Officer bridge tests with actual recorded Pine evidence."""
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import unittest

from intent_backtest import execute
from intent_risk_review import review
from pipeline import canonical
import test_intent_backtest as fixtures


class IntentRiskReviewTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.IntentBacktestTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)

    def cli(self, verb, identifier):
        return subprocess.run(
            [sys.executable, str(Path(__file__).with_name("intent_risk_review.py")),
             "--root", str(self.fixture.root), verb, identifier],
            capture_output=True, text=True, timeout=10,
        )

    def test_persisted_review_of_actual_pine_fills_without_reopening_market_data(self):
        identifier, revision = self.fixture.freeze()
        self.assertNotEqual(self.cli("review", identifier).returncode, 0)
        prior = execute(self.fixture.lab, identifier)
        first = self.cli("review", identifier)
        self.assertEqual((first.returncode, first.stderr), (0, ""))
        wire = json.loads(first.stdout)
        body = json.loads(wire["body"])
        self.assertEqual(wire["sha256"], sha256(wire["body"].encode()).hexdigest())
        self.assertEqual(body["backtest_receipt_sha256"], prior["sha256"])
        self.assertEqual(body["closed_trades"], 1)
        self.assertIn("insufficient_trades", body["reason_codes"])
        self.assertIn("drawdown_fraction", body["not_assessed"])
        self.assertFalse(body["risk_approval"])
        self.assertFalse(body["paper_eligible"])
        self.assertEqual(self.fixture.lab.strategy_registry().get(
            revision["revision_sha256"])["state"], "DRAFT")
        self.assertEqual(self.fixture.lab.queue.status(self.fixture.job)["state"], "queued")
        (self.fixture.root / json.loads(prior["body"])["development_data_sha256"]).unlink()
        self.assertEqual(self.cli("read", identifier).stdout, first.stdout)
        self.assertEqual(self.cli("review", identifier).stdout, first.stdout)
        body["risk_approval"] = True
        digest = self.fixture.lab.put(canonical(body).encode())
        with self.fixture.lab.queue._transaction() as db:
            db.execute("UPDATE intent_risk_review_v1 SET digest=? WHERE intent=?",
                       (digest, identifier))
        self.assertNotEqual(self.cli("read", identifier).returncode, 0)

    def test_compile_rejection_is_not_a_zero_trade_execution(self):
        identifier, _ = self.fixture.freeze('//@version=6\nstrategy("x")\nplot(\n')
        execute(self.fixture.lab, identifier)
        data = json.loads(review(self.fixture.lab, identifier, persist=True)["body"])
        self.assertEqual(data["backtest_status"], "COMPILE_REJECTED")
        self.assertIsNone(data["closed_trades"])
        self.assertIn("no_completed_backtest", data["reason_codes"])
        self.assertNotIn("insufficient_trades", data["reason_codes"])
