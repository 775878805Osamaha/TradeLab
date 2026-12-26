import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

import role_runtime as runtime
import test_intent_backtest as fixture


class RoleRuntimeTest(unittest.TestCase):
    def test_unstarted_reports_all_seven_roles_not_executed(self):
        report = runtime.read(self.h.lab, self.identifier)
        self.assertEqual(report["state"], "not_started")
        self.assertEqual(len(report["roles_not_executed"]), 7)
        self.assertEqual(report["stages"], [])
        self.assertFalse(report["qualification"])
        self.assertFalse(report["paper_eligible"])

    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.identifier, _ = self.h.freeze()

    def test_cli_runs_real_adapters_and_reopens_same_evidence(self):
        reply = self.h.invoke("run-research", self.identifier)
        self.assertEqual((reply.returncode, reply.stderr), (0, ""))
        result = json.loads(reply.stdout)
        self.assertEqual(result["state"], "complete")
        self.assertEqual([s["status"] for s in result["stages"]],
                         ["accepted", "observed", "BACKTESTED", "DEVELOPMENT_DIAGNOSTIC"])
        self.assertIn("independent_validator", result["roles_not_executed"])
        self.assertFalse(result["paper_eligible"] or result["qualification"])
        self.assertEqual(self.h.lab.queue.status(self.h.job)["state"], "queued")
        self.assertEqual(self.h.invoke("read-research", self.identifier).stdout, reply.stdout)
        with patch("role_runtime.load_verified_record", side_effect=AssertionError("reopened data")):
            self.assertEqual(runtime.run(self.h.lab, self.identifier), result)

    def test_resumes_at_failed_handoff_and_refuses_corrupt_chain(self):
        with patch("intent_validation.validate", side_effect=ValueError("transient")):
            with self.assertRaisesRegex(ValueError, "transient"):
                runtime.run(self.h.lab, self.identifier)
        partial = runtime.read(self.h.lab, self.identifier)
        self.assertEqual(partial["state"], "in_progress")
        self.assertEqual(len(partial["stages"]), 3)
        with patch("intent_backtest.execute", side_effect=AssertionError("resent prior phase")):
            self.assertEqual(runtime.run(self.h.lab, self.identifier)["stages"][:3], partial["stages"])
        with self.h.lab.queue._transaction() as db:
            db.execute("UPDATE local_role_steps_v1 SET previous=? WHERE intent=? AND phase=2",
                       ("0" * 64, self.identifier))
        with self.assertRaisesRegex(ValueError, "progress chain"):
            runtime.read(self.h.lab, self.identifier)

    def test_parallel_cli_cannot_start_and_worker_exit_releases_lock(self):
        runner = """
import sys
from local_worker import LocalLab
from role_runtime import _own_research_worker
with _own_research_worker(LocalLab(sys.argv[1])):
    print("owned", flush=True)
    sys.stdin.read()
"""
        with subprocess.Popen(
            [sys.executable, "-c", runner, str(self.h.lab.root)],
            # unittest discovery adds this directory to the parent process's
            # sys.path, but the child interpreter does not inherit that change.
            cwd=Path(__file__).resolve().parent,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True,
        ) as active:
            try:
                self.assertEqual(active.stdout.readline().strip(), "owned")
                contender = self.h.invoke("run-research", self.identifier)
                self.assertNotEqual(contender.returncode, 0)
                self.assertIn("local research worker busy", contender.stderr)
                self.assertEqual(contender.stdout, "")
                self.assertEqual(runtime.read(self.h.lab, self.identifier)["stages"], [])
            finally:
                active.kill()
                active.communicate(timeout=5)
        recovered = self.h.invoke("run-research", self.identifier)
        self.assertEqual((recovered.returncode, recovered.stderr), (0, ""))
        state = json.loads(recovered.stdout)
        self.assertEqual(state["state"], "complete")
        self.assertFalse(state["qualification"] or state["paper_eligible"])

    def test_offline_draft_requires_scout_and_reopens_immutable_source_bound_receipt(self):
        with self.assertRaisesRegex(ValueError, "Market Scout"):
            runtime.draft_hypothesis(self.h.lab, self.identifier, token_budget=64)
        with patch("intent_backtest.execute", side_effect=ValueError("stop after scout")):
            with self.assertRaisesRegex(ValueError, "stop after scout"):
                runtime.run(self.h.lab, self.identifier)
        original = runtime.read(self.h.lab, self.identifier)
        self.assertEqual([s["status"] for s in original["stages"]], ["accepted", "observed"])
        self.assertIsNone(runtime.read_hypothesis(self.h.lab, self.identifier))
        with self.assertRaisesRegex(ValueError, "within budget"):
            runtime.draft_hypothesis(self.h.lab, self.identifier, token_budget=63)
        self.assertIsNone(runtime.read_hypothesis(self.h.lab, self.identifier))
        cli = Path(__file__).with_name("local_worker.py")
        created = subprocess.run(
            [sys.executable, str(cli), "--root", str(self.h.root),
             "draft-research-hypothesis", self.identifier, "--token-budget", "64"],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual((created.returncode, created.stderr), (0, ""))
        saved = json.loads(created.stdout)
        evidence = json.loads(saved["body"])
        self.assertEqual(evidence["experiment_sha256"], self.identifier)
        self.assertEqual(evidence["mode"], "deterministic_offline_no_model")
        self.assertEqual(evidence["hypothesis"], {"family": "trend", "feature": "close", "window": 20})
        self.assertFalse(evidence["qualification"] or evidence["paper_eligible"])
        with patch("research_model_router.offline_baseline", side_effect=AssertionError("reexecuted")), \
                patch("role_runtime.load_verified_record", side_effect=AssertionError("reopened data")):
            self.assertEqual(runtime.draft_hypothesis(self.h.lab, self.identifier, token_budget=0), saved)
        self.assertEqual(self.h.invoke("read-research-hypothesis", self.identifier).stdout, created.stdout)
        self.assertEqual(runtime.read(self.h.lab, self.identifier), original)
        evidence["hypothesis"]["window"] = 21
        forged = self.h.lab.put(runtime.canonical(evidence).encode())
        with self.h.lab.queue._transaction() as db:
            db.execute("UPDATE local_role_hypotheses_v1 SET digest=? WHERE intent=?",
                       (forged, self.identifier))
        with self.assertRaisesRegex(ValueError, "immutable context"):
            runtime.read_hypothesis(self.h.lab, self.identifier)

    def test_rejected_program_stops_before_diagnostic(self):
        row = self.h.lab.strategy_registry().freeze(
            "rejected-witness", fixture.STRATEGY + "\nplot(unknown_fixture_identifier)\n",
            {}, author="local-author", engine_version="test")
        identifier = self.h.lab.record_development_intent(row["revision_sha256"], self.h.job)["experiment_sha256"]
        with patch("intent_validation.validate", side_effect=AssertionError("unexpected diagnostic")):
            result = runtime.run(self.h.lab, identifier)
        self.assertEqual(result["state"], "rejected")
        self.assertEqual(len(result["stages"]), 3)
        self.assertEqual(result["stages"][-1]["status"], "COMPILE_REJECTED")
