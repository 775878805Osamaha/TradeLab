from hashlib import sha256
import json
import unittest
from unittest.mock import patch

import test_intent_backtest as fixture
from intent_backtest import execute
from intent_validation import read_validation, validate


class IntentValidationTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.identifier, self.revision = self.h.freeze()

    def test_real_forward_diagnostic_and_reopen(self):
        prior = execute(self.h.lab, self.identifier)
        first = self.h.invoke("validate-intent", self.identifier)
        self.assertEqual((first.returncode, first.stderr), (0, ""))
        report = json.loads(first.stdout)
        self.assertEqual(report["sha256"], sha256(report["body"].encode()).hexdigest())
        body = json.loads(report["body"])
        self.assertEqual(body["status"], "DEVELOPMENT_DIAGNOSTIC")
        self.assertEqual(body["evaluation_range"], [205, 400])
        self.assertEqual(body["embargo_range"], [200, 205])
        self.assertEqual(body["result"]["bars"], 195)
        self.assertEqual(body["result"]["closed_trades"], 1)
        self.assertEqual(body["evaluation_open_ms"], 1735689600000 + 205 * 60000)
        self.assertEqual(body["backtest_receipt_sha256"], prior["sha256"])
        self.assertEqual(body["selection_warning"], "full_development_already_available_not_out_of_sample")
        self.assertFalse(any(body[k] for k in ("independent_holdout", "qualification", "paper_eligible")))
        self.assertEqual(self.h.lab.queue.status(self.h.job)["state"], "queued")
        with patch("intent_validation.run_backtest", side_effect=AssertionError("unexpected rerun")):
            self.assertEqual(validate(self.h.lab, self.identifier), report)
        (self.h.root / body["development_data_sha256"]).unlink()
        self.assertEqual(self.h.invoke("read-validation", self.identifier).stdout, first.stdout)
        self.assertNotEqual(self.h.invoke("validate-intent", self.identifier).returncode, 0)

    def test_missing_evidence_does_not_run(self):
        self.assertIsNone(read_validation(self.h.lab, self.identifier))
        with patch("intent_validation.run_backtest", side_effect=AssertionError("unexpected run")):
            with self.assertRaisesRegex(ValueError, "completed development backtest"):
                validate(self.h.lab, self.identifier)
