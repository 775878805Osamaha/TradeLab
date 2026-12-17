import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

import intent_walkforward as worker
import test_intent_backtest as fixtures


class WalkForwardIntentTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.IntentBacktestTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.identifier, _ = self.fixture.freeze()

    def test_cli_runs_exact_folds_and_reopens_without_auditing_again(self):
        lab = self.fixture.lab
        self.assertIsNone(worker.read(lab, self.identifier))
        cmd = [sys.executable, str(Path(worker.__file__)), "--root", str(lab.root)]
        result = subprocess.run(cmd + ["run", self.identifier], capture_output=True, check=True)
        receipt = json.loads(result.stdout)
        doc = json.loads(receipt["body"])
        self.assertFalse(doc["qualification"] or doc["paper_eligible"])
        self.assertEqual(len(doc["report"]["folds"]), 4)
        self.assertEqual(doc["report"]["validation_cost_factors"], [1, 1.5, 2])
        self.assertFalse(doc["report"]["reserved_holdout_read"])
        self.assertEqual(self.fixture.lab.queue.status(self.fixture.job)["state"], "queued")
        with (patch.object(worker, "audit", side_effect=AssertionError("reran")),
                patch.object(worker, "load_verified_record", side_effect=AssertionError("reopened"))):
            self.assertEqual(worker.run(lab, self.identifier), receipt)
        other = subprocess.run(cmd + ["read", self.identifier], capture_output=True, check=True)
        self.assertEqual(result.stdout, other.stdout)

    def test_rejects_resealed_data_substitution_and_unknown_intent(self):
        lab = self.fixture.lab
        with self.assertRaisesRegex(ValueError, "unknown"):
            worker.run(lab, "e" * 64)
        receipt = worker.run(lab, self.identifier)
        doc = json.loads(receipt["body"])
        doc["development_data_sha256"] = "0" * 64
        digest = lab.put(worker.canonical(doc).encode())
        with lab.queue._transaction() as db:
            db.execute("UPDATE intent_walkforward_v1 SET digest=?", (digest,))
        with self.assertRaisesRegex(ValueError, "linkage"):
            worker.read(lab, self.identifier)
