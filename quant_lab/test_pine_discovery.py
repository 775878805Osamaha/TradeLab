import csv
import hashlib
import json
from pathlib import Path
import random
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from intent_backtest import read_report
from local_worker import LocalLab
from pine_discovery import discover
from research_worker_lease import own_research_worker
from test_local_worker import sample_for_api


class PineDiscoveryTest(unittest.TestCase):
    def test_actual_cli_generated_pine_and_immutable_reopen(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            src, manifest = sample_for_api(root)
            noise = random.Random(194)
            close = 100
            with src.open("w", newline="") as handle:
                out = csv.writer(handle)
                for idx in range(400):
                    opening = close
                    close += noise.choice((-6, -3, -1, 1, 3, 6))
                    ts = 1735689600000 + idx * 60000
                    out.writerow([ts, opening, max(opening, close)+1, min(opening, close)-1,
                                  close, 1, ts+59999, close, 2, 1, close, 0])
            meta = json.loads(manifest.read_text())
            meta["sha256"] = hashlib.sha256(src.read_bytes()).hexdigest()
            manifest.write_text(json.dumps(meta))
            lab = LocalLab(root / "lab")
            job = lab.enqueue_development("ema-catalog-fixture", src, manifest, 500)
            cli = [sys.executable, str(Path(__file__).with_name("pine_discovery.py")),
                   "--root", str(lab.root), job]
            with own_research_worker(lab):
                busy = subprocess.run(cli, capture_output=True, timeout=15)
                self.assertEqual(busy.returncode, 2)
                self.assertEqual(busy.stdout, b"")
                self.assertIn(b"local research worker busy", busy.stderr)
                self.assertNotIn(b"Traceback", busy.stderr)
            first = subprocess.check_output(cli, timeout=15)
            self.assertEqual(first, subprocess.check_output(cli, timeout=15))
            result = json.loads(first)
            self.assertEqual(result["catalog_version"], "ema-cross-development-v1")
            self.assertFalse(result["qualification"])
            self.assertFalse(result["paper_eligible"])
            candidates = result["candidates"]
            self.assertEqual([c["period"] for c in candidates], [5, 12])
            self.assertEqual(len({c["experiment_sha256"] for c in candidates}), 2)
            for candidate in candidates:
                stored = read_report(lab, candidate["experiment_sha256"])
                report = json.loads(stored["body"])
                self.assertEqual(stored["sha256"], candidate["receipt_sha256"])
                self.assertEqual(report["status"], "BACKTESTED")
                self.assertEqual(candidate["backtest"], {k: report["backtest"][k]
                    for k in ("bars", "fills", "closed_trades")})
                self.assertEqual(report["backtest"]["bars"], 400)
                self.assertGreater(report["backtest"]["closed_trades"], 0)
            for metric in ("fills", "closed_trades"):
                self.assertNotEqual(candidates[0]["backtest"][metric], candidates[1]["backtest"][metric])
            self.assertEqual(lab.queue.status(job)["state"], "queued")

    def test_out_of_scope_seeds_do_not_generate_or_execute(self):
        for job, plan in ((None, None),
                          ({"kind": "holdout"}, None),
                          ({"kind": "development", "receipt_sha256": "plan"},
                           {"study_bars": 4001}),
                          ({"kind": "development", "receipt_sha256": "plan"},
                           {"study_bars": 500, "receipt": {"provider": "ctrader"}})):
            with self.subTest(job=job), patch("pine_discovery.execute") as execute:
                lab = Mock()
                lab.queue.status.return_value = job
                lab.get.return_value = json.dumps(plan).encode()
                with self.assertRaises(ValueError):
                    discover(lab, "0" * 64)
                lab.strategy_registry.assert_not_called()
                execute.assert_not_called()
