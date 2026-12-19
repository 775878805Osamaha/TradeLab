import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

import role_runtime
from role_risk_followup import followup
import test_intent_backtest as fixture


class RoleRiskFollowupTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.identifier, _ = self.h.freeze()

    def test_explicit_terminal_followup_reopens_without_running_or_rewriting_timeline(self):
        with patch("role_risk_followup.review") as review:
            with self.assertRaisesRegex(ValueError, "terminal"):
                followup(self.h.lab, self.identifier, persist=True)
            review.assert_not_called()
        terminal = self.h.invoke("export-research", self.identifier)
        self.assertEqual(terminal.returncode, 0)
        self.assertEqual(self.h.invoke("run-research", self.identifier).returncode, 0)
        terminal = self.h.invoke("export-research", self.identifier).stdout
        self.assertIsNone(followup(self.h.lab, self.identifier))
        cli = [sys.executable, str(Path(__file__).with_name("role_risk_followup.py")),
               "--root", str(self.h.lab.root)]
        raw = subprocess.check_output([*cli, "review", self.identifier], timeout=10)
        self.assertEqual(raw, subprocess.check_output([*cli, "read", self.identifier], timeout=10))
        result = json.loads(raw)
        timeline = json.loads(json.loads(terminal)["body"])
        evidence = json.loads(result["risk_evidence"]["body"])
        self.assertEqual(result["timeline_terminal_sha256"], timeline["stages"][-1]["evidence_sha256"])
        self.assertEqual(evidence["closed_trades"], 1)
        self.assertIn("insufficient_trades", result["reason_codes"])
        self.assertFalse(result["paper_eligible"] or result["qualification"] or evidence["risk_approval"])
        self.assertEqual(terminal, self.h.invoke("export-research", self.identifier).stdout)
        with patch("intent_backtest.execute", side_effect=AssertionError("reran")):
            self.assertEqual(followup(self.h.lab, self.identifier), result)

    def test_rejected_program_has_no_completed_backtest(self):
        row = self.h.lab.strategy_registry().freeze(
            "rejected-followup", fixture.STRATEGY + "\nplot(\n", {},
            author="local-author", engine_version="test")
        identifier = self.h.lab.record_development_intent(
            row["revision_sha256"], self.h.job)["experiment_sha256"]
        self.assertEqual(role_runtime.run(self.h.lab, identifier)["state"], "rejected")
        report = followup(self.h.lab, identifier, persist=True)
        self.assertIn("no_completed_backtest", report["reason_codes"])
        self.assertEqual(report["decision"], "blocked_no_authority")
        self.assertIsNone(json.loads(report["risk_evidence"]["body"])["closed_trades"])
