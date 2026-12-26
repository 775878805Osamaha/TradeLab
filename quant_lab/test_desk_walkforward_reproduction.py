import json
from hashlib import sha256
import subprocess
import sys
import unittest

import desk_walkforward_reproduction as repro
import intent_walkforward as worker
from pipeline import canonical
from research_worker_lease import ResearchWorkerBusy, own_research_worker
import test_intent_backtest as fixtures


class DeskWalkforwardReproductionTest(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.IntentBacktestTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.identifier, _ = self.fixture.freeze()
        self.lab = self.fixture.lab

    def test_exact_real_refits_and_report_read_only(self):
        original = worker.run(self.lab, self.identifier)
        db = self.lab.root / "jobs.sqlite"
        before = db.read_bytes(), db.stat().st_mtime_ns
        command = [sys.executable, repro.__file__, "--root",
                   str(self.lab.root), self.identifier]
        output = subprocess.run(command, capture_output=True, check=True, timeout=30)
        result = json.loads(output.stdout)
        self.assertEqual(result, repro.reproduce(self.lab.root, self.identifier))
        self.assertEqual(result["receipt_sha256"], original["sha256"])
        self.assertTrue(result["exact_reproduction"])
        self.assertEqual(len(result["folds"]), 4)
        self.assertEqual(
            [(x["training_range"], x["excluded_embargo_range"], x["forward_scoring_range"])
             for x in result["folds"]],
            [([0, 200], [200, 205], [205, 250]),
             ([50, 250], [250, 255], [255, 300]),
             ([100, 300], [300, 305], [305, 350]),
             ([150, 350], [350, 355], [355, 400])],
        )
        self.assertTrue(all(x["train_trial_count"] > 0 for x in result["folds"]))
        for k in ("intent_strategy_executed", "holdout_read", "qualification",
                  "paper_eligible", "execution_allowed", "cross_engine_parity"):
            self.assertIs(result[k], False)
        self.assertEqual((db.read_bytes(), db.stat().st_mtime_ns), before)
        self.assertEqual(worker.read(self.lab, self.identifier), original)

    def test_resealed_bogus_validation_metric_passes_structure_only(self):
        original = worker.run(self.lab, self.identifier)
        doc = json.loads(original["body"])
        report = doc["report"]
        families = report["folds"][0]["families"]
        cell = next(iter(families.values()))
        cell["validation_1_5x"]["daily_halts"] += 1
        cell["fixed_first_fold"]["validation"]["validation_1_5x"]["daily_halts"] += 1
        report.pop("report_sha256")
        report["report_sha256"] = sha256(canonical(report).encode()).hexdigest()
        body = canonical(doc)
        digest = self.lab.put(body.encode())
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE intent_walkforward_v1 SET digest=? WHERE id=?",
                       (digest, self.identifier))
        self.assertEqual(worker.read(self.lab, self.identifier)["sha256"], digest)
        with self.assertRaisesRegex(ValueError, "disagrees with deterministic refit"):
            repro.reproduce(self.lab.root, self.identifier)

    def test_missing_receipt_removed_data_and_worker_budget_fail_closed(self):
        with self.assertRaisesRegex(ValueError, "existing rolling diagnostic"):
            repro.reproduce(self.lab.root, self.identifier)
        receipt = worker.run(self.lab, self.identifier)
        with own_research_worker(self.lab):
            with self.assertRaises(ResearchWorkerBusy):
                repro.reproduce(self.lab.root, self.identifier)
        pin = json.loads(receipt["body"])["development_data_sha256"]
        data_path = self.lab.root / pin
        data_path.unlink()
        with self.assertRaises(OSError):
            repro.reproduce(self.lab.root, self.identifier)
        self.assertEqual(worker.read(self.lab, self.identifier), receipt)


if __name__ == "__main__":
    unittest.main()
