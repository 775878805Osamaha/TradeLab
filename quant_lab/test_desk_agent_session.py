"""Tests use a labeled local development fixture, never live accounts or Holdout."""
import json
from pathlib import Path
import subprocess
import sys
import threading
import time
import unittest
from unittest.mock import patch

import desk_agent_session as desk
import intent_backtest
import test_intent_backtest as fixture


class DeskAgentSessionTest(unittest.TestCase):
    def setUp(self):
        self.h = fixture.IntentBacktestTest()
        self.h.setUp()
        self.addCleanup(self.h.doCleanups)
        self.intent, _ = self.h.freeze()
        self.lab = self.h.lab

    def test_closed_bar_run_reopens_and_reports_missing_capabilities(self):
        result = desk.run(self.lab, self.intent)
        self.assertEqual(result["state"], "complete")
        opinions = {x["alias"]: x for x in result["opinions"]}
        self.assertEqual(len(opinions), 10)
        self.assertEqual({a for a, x in opinions.items() if x["status"] == "blocked"},
                         {"rug", "whale", "shill", "exit", "signal"})
        self.assertEqual(opinions["scout"]["details"]["atr14_simple_price_units"], 3)
        self.assertEqual(opinions["risk"]["disposition"], "veto")
        self.assertFalse(any(result[k] for k in desk._AUTHORITY))
        self.assertEqual(desk.read(self.lab, result["session_sha256"]), result)
        with patch.object(desk, "_inputs", side_effect=AssertionError("reopened source")):
            self.assertEqual(desk.run(self.lab, self.intent, session_id=result["session_sha256"]), result)

    def test_pine_evidence_and_opposed_positions(self):
        pin = intent_backtest.execute(self.lab, self.intent)["sha256"]
        result = desk.run(self.lab, self.intent)
        opinions = {x["alias"]: x for x in result["opinions"]}
        self.assertGreater(opinions["signal"]["details"]["closed_trades"], 0)
        self.assertEqual(opinions["signal"]["evidence_sha256"], [pin])
        self.assertEqual(opinions["chief"]["details"]["conflicts"], [
            {"subject": "advance_candidate", "support": "sniper", "objection": "risk"}])
        self.assertEqual(opinions["journal"]["details"]["decision"], "further_research_only")
        self.assertEqual(opinions["chief"]["consumed"]["risk"], opinions["risk"]["artifact_sha256"])
        self.assertFalse(any(x["paper_eligible"] or x["risk_approval"] for x in opinions.values()))

    def test_cancel_checkpoint_resume_and_parallel_dispatch(self):
        abort = threading.Event()
        parallel = threading.Barrier(4, timeout=3)
        original = desk._op

        def boundary(alias, captures, parents):
            if alias in {"scout", "rug", "whale", "shill"}:
                parallel.wait()
            if alias == "signal":
                abort.set()
            return original(alias, captures, parents)

        with patch.object(desk, "_op", side_effect=boundary):
            first = desk.run(self.lab, self.intent, cancelled=abort.is_set)
        self.assertEqual(first["state"], "cancelled")
        self.assertEqual(len(first["opinions"]), 4)

        def resumed(alias, captures, parents):
            self.assertNotIn(alias, {"scout", "rug", "whale", "shill"})
            return original(alias, captures, parents)

        with patch.object(desk, "_op", side_effect=resumed):
            final = desk.run(self.lab, self.intent, session_id=first["session_sha256"])
        self.assertEqual(first["opinions"], final["opinions"][:4])
        self.assertEqual(len(final["opinions"]), 10)

    def test_deadline_discards_late_work_and_resume_rejects_context_changes(self):
        original = desk._op

        def slow(alias, captures, parents):
            if alias == "signal":
                time.sleep(0.5)
            return original(alias, captures, parents)

        with patch.object(desk, "_op", side_effect=slow):
            result = desk.run(self.lab, self.intent, timeout_seconds=0.3)
        self.assertEqual(result["state"], "timed_out")
        self.assertEqual(len(result["opinions"]), 4)
        with self.assertRaisesRegex(ValueError, "cannot replace"):
            desk.run(self.lab, self.intent, session_id=result["session_sha256"], onchain={})
        self.assertEqual(desk.run(self.lab, self.intent, session_id=result["session_sha256"])["state"],
                         "complete")

    def test_corrupt_checkpoint_rejected(self):
        result = desk.run(self.lab, self.intent)
        identifier = result["session_sha256"]
        with self.lab.queue._transaction() as db:
            db.execute("UPDATE desk_agent_steps_v1 SET digest=? WHERE id=? AND ordinal=1",
                       (result["opinions"][0]["artifact_sha256"], identifier))
        with self.assertRaisesRegex(ValueError, "checkpoint chain"):
            desk.read(self.lab, identifier)

    def test_input_without_original_onchain_capture_rejected(self):
        with self.assertRaisesRegex(ValueError, "original on-chain capture"):
            desk.run(self.lab, self.intent, onchain={"risk_approval": True})

    def test_redacted_solana_observations_never_become_binance_opinions(self):
        from test_desk_onchain_comparison import _pins, _samples

        mint, args = _samples()
        pins = _pins(mint, args)
        result = desk.run(self.lab, self.intent, onchain={"mint_capture": mint, **args, **pins})
        opinions = {x["alias"]: x for x in result["opinions"]}
        self.assertEqual(result["context"]["scope"], "local_binance_spot_development_only")
        self.assertEqual(opinions["rug"]["details"]["source_disposition"], "disqualifying_observations")
        for alias in ("rug", "whale"):
            self.assertEqual(opinions[alias]["disposition"], "separate_solana_context")
            self.assertEqual(opinions[alias]["reason_codes"], ["no_verified_spot_to_mint_association"])
            self.assertFalse(opinions[alias]["risk_approval"])
        self.assertEqual(opinions["risk"]["disposition"], "veto")


    def test_cli_round_trip_is_byte_identical_across_processes(self):
        command = [sys.executable, str(Path(desk.__file__).resolve()),
                   "--root", str(self.lab.root)]

        def invoke(*args):
            result = subprocess.run(command + list(args), capture_output=True, timeout=15)
            self.assertEqual((result.returncode, result.stderr), (0, b""))
            return result.stdout

        first = invoke("run", self.intent)
        identifier = json.loads(first)["session_sha256"]
        self.assertEqual(invoke("read", identifier), first)
        self.assertEqual(invoke("run", self.intent, "--resume", identifier), first)
