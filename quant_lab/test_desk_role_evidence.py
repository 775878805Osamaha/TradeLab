from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

from experiment_identity import read_record
from quant_desk_evidence import read_desk_evidence
from role_risk_followup import followup
from role_runtime import read
import test_intent_backtest as fixture


class DeskRoleEvidenceTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.identifier, self.revision = self.h.freeze()

    def cli(self, task, root=None, identifier=None):
        return subprocess.run(
            [sys.executable, str(Path(__file__).with_name("quant_desk_evidence.py")),
             "--root", str(self.h.root if root is None else root), "--task", task,
             self.identifier if identifier is None else identifier],
            check=False, capture_output=True, text=True, timeout=10,
        )

    def projection(self, task):
        result = self.cli(task)
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        return json.loads(result.stdout)

    @staticmethod
    def roles(payload):
        return {row["id"]: row for row in payload["roles"]}

    def run_real(self):
        completed = self.h.invoke("run-research", self.identifier)
        self.assertEqual((completed.returncode, completed.stderr), (0, ""))
        return json.loads(completed.stdout)

    def disk_identity(self):
        return {
            f.name: (f.stat().st_mtime_ns, sha256(f.read_bytes()).hexdigest())
            for f in self.h.root.iterdir() if f.is_file()
        }

    def test_real_pine_history_reopens_without_market_data_or_mutation(self):
        before = self.projection("development_timeline")
        roles = self.roles(before)
        self.assertEqual(len(roles), 24)
        self.assertEqual(sum(role["selected"] for role in roles.values()), 3)
        self.assertEqual(roles["chief_quant"]["state"], "not_run")
        self.assertEqual(roles["backtesting"]["state"], "unrelated")
        self.assertEqual(roles["forecasting"]["state"], "catalog_only")
        original = self.run_real()
        intent = read_record(self.h.lab, self.identifier)
        (self.h.root / intent["development_data_sha256"]).unlink()
        files = self.disk_identity()

        result = self.projection("development_timeline")
        self.assertEqual(self.projection("development_timeline"), result)
        roles = self.roles(result)
        hashes = [row["receipt_sha256"] for key in result["selected_roles"]
                  for row in roles[key]["tasks"]]
        self.assertEqual(hashes, [step["evidence_sha256"] for step in original["stages"]])
        self.assertTrue(all(roles[key]["state"] == "recorded_deterministic"
                            for key in result["selected_roles"]))
        self.assertIn("related_receipt_sha256", roles["market_scout"]["tasks"][0])
        self.assertEqual(result["intent_pins"]["strategy_revision_sha256"],
                         self.revision["revision_sha256"])
        self.assertTrue(all(result[key] is False for key in
                            ("new_execution", "model_provider_used", "qualification",
                             "risk_approval", "paper_eligible", "live_order_authority")))
        self.assertEqual(self.disk_identity(), files)
        self.assertEqual(read(self.h.lab, self.identifier), original)
        self.assertEqual(self.h.lab.queue.status(self.h.job)["state"], "queued")
        for private in (str(self.h.root), "threshold", "local-author", "strategy(", self.h.job):
            self.assertNotIn(private, self.cli("development_timeline").stdout)

    def test_only_selected_adapter_and_risk_review_never_grants_authority(self):
        original = self.run_real()
        pending = self.projection("terminal_risk_followup")
        self.assertEqual(self.roles(pending)["risk_management"]["state"], "not_run")
        self.assertEqual(self.roles(pending)["chief_quant"]["state"], "unrelated")
        sealed = followup(self.h.lab, self.identifier, persist=True)
        projected = self.projection("terminal_risk_followup")
        risk = self.roles(projected)["risk_management"]
        self.assertEqual(risk["state"], "recorded_deterministic")
        self.assertEqual(risk["tasks"][0]["disposition"], "blocked_no_authority")
        self.assertEqual(risk["tasks"][0]["receipt_sha256"], sealed["risk_evidence"]["sha256"])
        self.assertEqual(risk["tasks"][0]["related_receipt_sha256"],
                         original["stages"][-1]["evidence_sha256"])
        self.assertFalse(projected["risk_approval"])
        self.assertFalse(projected["paper_eligible"])
        with patch("quant_desk_evidence.read", side_effect=AssertionError("timeline read")), \
                patch("quant_desk_evidence.followup", side_effect=AssertionError("risk read")):
            backtest = read_desk_evidence(self.h.root, self.identifier, task="backtest_receipt")
        self.assertEqual(self.roles(backtest)["backtesting"]["tasks"][0]["disposition"], "BACKTESTED")
        self.assertEqual(self.roles(backtest)["strategy_research"]["state"], "unrelated")

    def test_wrong_receipt_or_unknown_experiment_never_prints_projection(self):
        self.run_real()
        with self.h.lab.queue._transaction() as db:
            db.execute("UPDATE local_role_steps_v1 SET previous=? WHERE intent=? AND phase=2",
                       ("0" * 64, self.identifier))
        for identifier in (self.identifier, "0" * 64):
            result = self.cli("development_timeline", identifier=identifier)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, "")
            self.assertIn("linked local development evidence unavailable", result.stderr)
            self.assertNotIn(str(self.h.root), result.stderr)

    def test_compile_rejection_is_recorded_without_claiming_backtest_ran(self):
        rejected = self.h.lab.strategy_registry().freeze(
            "rejected-desk-witness", fixture.STRATEGY + "\nplot(unknown_desk_identifier)\n",
            {}, author="local-author", engine_version="test",
        )
        identifier = self.h.lab.record_development_intent(
            rejected["revision_sha256"], self.h.job,
        )["experiment_sha256"]
        result = self.h.invoke("run-research", identifier)
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        for task, role in (("development_timeline", "strategy_research"),
                           ("backtest_receipt", "backtesting")):
            reply = self.cli(task, identifier=identifier)
            self.assertEqual((reply.returncode, reply.stderr), (0, ""))
            row = self.roles(json.loads(reply.stdout))[role]
            self.assertEqual(row["state"], "rejected")
            self.assertEqual(row["tasks"][0]["disposition"], "COMPILE_REJECTED")

    def test_no_implicit_workspace_or_default_task(self):
        target = self.h.root / "not-created"
        self.assertNotEqual(self.cli("development_timeline", root=target).returncode, 0)
        self.assertNotEqual(self.cli("all", root=target).returncode, 0)
        self.assertFalse(target.exists())


if __name__ == "__main__":
    unittest.main()
