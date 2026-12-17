from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from intent_backtest import execute, read_report
from local_worker import LocalLab
from test_local_worker import sample_for_api

STRATEGY = '''//@version=6
strategy("local witness")
trigger = input.int(10, "threshold")
if bar_index == trigger
    strategy.entry("L", strategy.long)
if bar_index == 30
    strategy.close("L")
'''


class IntentBacktestTest(unittest.TestCase):
    def setUp(self):
        self.temp = self.enterContext(TemporaryDirectory())
        self.root = Path(self.temp) / "lab"
        self.lab = LocalLab(self.root)
        raw, manifest = sample_for_api(Path(self.temp))
        self.job = self.lab.enqueue_development("test-development", raw, manifest, 500)
        raw.unlink()
        manifest.unlink()

    def freeze(self, source=STRATEGY, params=None):
        row = self.lab.strategy_registry().freeze(
            "witness", source, params or {}, author="local-author", engine_version="test",
        )
        intent = self.lab.record_development_intent(row["revision_sha256"], self.job)
        return intent["experiment_sha256"], row

    def invoke(self, command, identifier):
        entry = Path(__file__).with_name("local_worker.py")
        return subprocess.run([sys.executable, str(entry), "--root", str(self.root),
                              command, identifier], capture_output=True, text=True, timeout=10)

    def test_cli_runs_real_fills_and_reads_persistent_private_evidence(self):
        identifier, row = self.freeze(params={"threshold": 12})
        self.assertIsNone(read_report(self.lab, identifier))
        proc = self.invoke("backtest-intent", identifier)
        self.assertEqual((proc.returncode, proc.stderr), (0, ""))
        wire = json.loads(proc.stdout)
        self.assertEqual(wire["sha256"], sha256(wire["body"].encode()).hexdigest())
        proof = json.loads(wire["body"])
        self.assertEqual(proof["status"], "BACKTESTED")
        self.assertTrue(proof["executed"])
        self.assertFalse(proof["paper_eligible"])
        self.assertFalse(proof["validation_performed"])
        self.assertEqual(proof["backtest"]["bars"], 400)
        self.assertEqual(proof["backtest"]["fills"], 2)
        self.assertEqual(proof["backtest"]["closed_trades"], 1)
        self.assertEqual(proof["backtest"]["source_sha256"], row["source_sha256"])
        self.assertEqual(self.lab.strategy_registry().get(row["revision_sha256"])["state"], "DRAFT")
        self.assertEqual(self.lab.queue.status(self.job)["state"], "queued")
        for hidden in (str(self.root), "threshold", "local-author", "strategy(", self.job):
            self.assertNotIn(hidden, proc.stdout)
        self.assertEqual(json.loads(self.invoke("read-backtest", identifier).stdout), wire)
        reopened = LocalLab(self.root)
        with patch("intent_backtest.run_backtest", side_effect=AssertionError("unneeded run")):
            self.assertEqual(execute(reopened, identifier), wire)
        (self.root / proof["development_data_sha256"]).unlink()
        self.assertNotEqual(self.invoke("backtest-intent", identifier).returncode, 0)
        self.assertEqual(read_report(reopened, identifier), wire)

    def test_compile_rejection_is_durable_and_never_invokes_engine(self):
        identifier, _ = self.freeze('//@version=6\nstrategy("x")\nplot(\n')
        with patch("intent_backtest.run_backtest", side_effect=AssertionError("ran")):
            evidence = execute(self.lab, identifier)
        proof = json.loads(evidence["body"])
        self.assertEqual(proof["status"], "COMPILE_REJECTED")
        self.assertFalse(proof["executed"])
        self.assertIsNone(proof["backtest"])
        self.assertEqual(read_report(self.lab, identifier), evidence)
        self.assertEqual(self.lab.queue.status(self.job)["state"], "queued")

    def test_indicator_cannot_run_as_strategy(self):
        identifier, _ = self.freeze('//@version=5\nindicator("x")\nplot(close)\n')
        with patch("intent_backtest.run_backtest", side_effect=AssertionError("ran")):
            proof = json.loads(execute(self.lab, identifier)["body"])
        self.assertEqual(proof["status"], "BACKTEST_REJECTED")
        self.assertEqual(proof["compile"]["script_kind"], "indicator")
        self.assertFalse(proof["executed"])
