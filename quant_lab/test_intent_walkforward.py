import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

import intent_walkforward as worker
from research_worker_lease import own_research_worker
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
        with own_research_worker(lab):
            busy = subprocess.run(cmd + ["run", self.identifier], capture_output=True, timeout=10)
            self.assertEqual(busy.returncode, 2)
            self.assertIn(b"local research worker busy", busy.stderr)
            self.assertEqual(busy.stdout, b"")
            self.assertIsNone(worker.read(lab, self.identifier))
        result = subprocess.run(cmd + ["run", self.identifier], capture_output=True,
                                check=True, timeout=30)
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
        with own_research_worker(lab):
            other = subprocess.run(cmd + ["read", self.identifier], capture_output=True,
                                   check=True, timeout=10)
            self.assertEqual(result.stdout, other.stdout)
            self.assertEqual(worker.run(lab, self.identifier), receipt)

    def test_legacy_adapter_pin_preserves_prior_outcome_but_not_changed_engine(self):
        lab = self.fixture.lab
        receipt = worker.run(lab, self.identifier)
        doc = json.loads(receipt["body"])
        doc["engine_sources"]["intent_walkforward.py"] = worker._PRE_LEASE_ADAPTER
        body = worker.canonical(doc)
        digest = lab.put(body.encode())
        with lab.queue._transaction() as db:
            db.execute("UPDATE intent_walkforward_v1 SET digest=?", (digest,))
        self.assertEqual(worker.read(lab, self.identifier), {"body": body, "sha256": digest})
        doc["engine_sources"]["lab.py"] = "0" * 64
        digest = lab.put(worker.canonical(doc).encode())
        with lab.queue._transaction() as db:
            db.execute("UPDATE intent_walkforward_v1 SET digest=?", (digest,))
        with self.assertRaisesRegex(ValueError, "linkage"):
            worker.read(lab, self.identifier)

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
