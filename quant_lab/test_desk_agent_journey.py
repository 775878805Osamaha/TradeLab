"""Integrated local workflow. All market inputs are labeled test fixtures."""
import subprocess
import sys
import unittest
from unittest.mock import patch

import desk_agent_journey as journey
from history_engine.backtest import BacktestCancelled
import test_desk_agent_ablation as fixture
from test_intent_backtest import STRATEGY


class DeskAgentJourneyTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.DeskAgentAblationTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.lab = self.h.lab
        seed = self.lab.enqueue_development("journey-fixture", self.h.raw, self.h.manifest, 500)
        revision = self.lab.strategy_registry().freeze(
            "journey-witness", STRATEGY, {}, author="owner", engine_version="fixture"
        )["revision_sha256"]
        self.intent = self.lab.record_development_intent(revision, seed)["experiment_sha256"]

    def test_actual_full_journey_and_immutable_restore(self):
        report = journey.run(self.lab, self.intent)
        self.assertEqual(report["state"], "complete")
        context = report["session"]["context"]
        self.assertIsNotNone(context["pine_backtest_sha256"])
        opinions = {row["alias"]: row for row in report["session"]["opinions"]}
        self.assertEqual(len(opinions), 10)
        self.assertGreater(opinions["signal"]["details"]["closed_trades"], 0)
        self.assertEqual(opinions["chief"]["disposition"], "further_research_only")
        self.assertEqual(opinions["risk"]["disposition"], "veto")
        self.assertEqual(report["comparison"]["development_data_sha256"], context["data_sha256"])
        self.assertEqual(set(report["comparison"]["forward"]), {"zero", "single", "multi"})
        self.assertFalse(report["comparison"]["registered_strategy_executed"])
        self.assertFalse(any(report[k] for k in journey._BLOCKED))
        identifier = report["session"]["session_sha256"]
        with patch.object(journey.desk_agent_ablation, "compare_development",
                          side_effect=AssertionError("comparison rerun")):
            self.assertEqual(journey.run(self.lab, self.intent, resume=identifier), report)
        response = subprocess.run([sys.executable, journey.__file__, "--root", str(self.lab.root),
                                   "read", identifier], capture_output=True, timeout=10, check=True)
        self.assertEqual(response.stdout, journey.canonical(report).encode() + b"\n")

    def test_comparison_deadline_keeps_resumable_session(self):
        with patch.object(journey.desk_agent_ablation, "compare_development", side_effect=BacktestCancelled):
            interrupted = journey.run(self.lab, self.intent)
        self.assertEqual(interrupted["state"], "comparison_pending")
        self.assertEqual(interrupted["retry_reason"], "comparison_deadline")
        identifier = interrupted["session"]["session_sha256"]
        report = journey.run(self.lab, self.intent, resume=identifier)
        self.assertEqual(report["session"], interrupted["session"])
        self.assertEqual(report["state"], "complete")

    def test_mismatched_persisted_artifact_rejected(self):
        report = journey.run(self.lab, self.intent)
        identifier = report["session"]["session_sha256"]
        other = {**report["comparison"], "paper_eligible": True}
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE desk_agent_journeys_v1 SET digest=? WHERE session=?",
                       (self.lab.put(journey.canonical(other).encode()), identifier))
        with self.assertRaisesRegex(ValueError, "does not match"):
            journey.read(self.lab, identifier)
