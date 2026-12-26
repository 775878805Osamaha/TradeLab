import csv
from dataclasses import replace
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic
import unittest
from unittest.mock import patch

import desk_agent_ablation as ablation
from experiment_identity import load_verified_record
from history_engine.backtest import BacktestCancelled
from local_worker import LocalLab
from research_worker_lease import ResearchWorkerBusy, own_research_worker
from test_local_worker import sample_for_api


class DeskAgentAblationTest(unittest.TestCase):
    def setUp(self):
        folder = Path(self.enterContext(TemporaryDirectory()))
        self.raw, self.manifest = sample_for_api(folder)
        rows = list(csv.reader(self.raw.read_text().splitlines()))
        for j, row in enumerate(rows):
            price = 100 + ((j % 40) if (j // 40) % 2 == 0 else 40 - j % 40)
            row[1:6] = [price, price + 2, price - 2, price + 1, 1]
        with self.raw.open("w", newline="") as fp:
            csv.writer(fp).writerows(rows)
        self.meta = json.loads(self.manifest.read_text())
        self.meta.update(tick_size="0.01", sha256=sha256(self.raw.read_bytes()).hexdigest())
        self.manifest.write_text(json.dumps(self.meta))
        self.lab = LocalLab(folder / "lab")
        self.identity = self.seed("fixed-ablation")

    def seed(self, name):
        job = self.lab.enqueue_development(name, self.raw, self.manifest, 500)
        strategy = self.lab.strategy_registry().freeze(
            "draft-ablation", '//@version=6\nstrategy("unrelated draft")\n', {},
            author="owner", engine_version="fixture")
        return self.lab.record_development_intent(strategy["revision_sha256"], job)["experiment_sha256"]

    def test_real_three_arm_pine_comparison_is_reproducible(self):
        first = ablation.compare_development(self.lab.root, self.identity)
        self.assertEqual(sha256(first["body"].encode()).hexdigest(), first["sha256"])
        self.assertEqual(first, ablation.compare_development(self.lab.root, self.identity))
        report = json.loads(first["body"])
        self.assertEqual(report["train_range"], [0, 240])
        self.assertEqual(report["embargo_range"], [240, 245])
        self.assertEqual(report["forward_range"], [245, 400])
        self.assertEqual(report["forward_start_ms"] - report["train_cutoff_ms"], 300_000)
        self.assertEqual(report["terms"]["commission_pct_per_fill"], "0.1")
        self.assertEqual(report["terms"]["slippage_ticks"], 1)
        self.assertEqual(set(report["forward"]), {"zero", "single", "multi"})
        self.assertEqual(len({r["market_tape_sha256"] for r in report["forward"].values()}), 1)
        self.assertGreater(report["forward"]["zero"]["fills"], 0)
        for row in report["forward"].values():
            self.assertEqual(row["bars"], 155)
        for key in ("holdout_read", "paper_eligible", "execution_allowed",
                    "live_order_authority", "external_model_used", "cross_engine_parity"):
            self.assertIs(report[key], False)
        cli = subprocess.run([sys.executable, str(Path(ablation.__file__)), "--root",
                              str(self.lab.root), self.identity], capture_output=True,
                             timeout=15, check=True)
        self.assertEqual(json.loads(cli.stdout), first)

    def test_forward_price_replacement_changes_scores_but_not_training_decisions(self):
        intent, data = load_verified_record(self.lab, self.identity)
        original = json.loads(ablation._compare(intent, data, deadline=monotonic() + 10)["body"])
        delayed = replace(data, bars=tuple(
            bar if i < 240 else replace(bar, open=bar.open+100*i, close=bar.close+100*i,
                                        high=bar.high+100*i, low=bar.low+100*i)
            for i, bar in enumerate(data.bars)))
        perturbed = json.loads(ablation._compare(intent, delayed, deadline=monotonic() + 10)["body"])
        self.assertEqual(original["training"], perturbed["training"])
        self.assertEqual(original["decision"], perturbed["decision"])
        self.assertNotEqual(original["forward"]["zero"]["market_tape_sha256"],
                            perturbed["forward"]["zero"]["market_tape_sha256"])

    def test_disagreement_and_veto_can_choose_different_arm(self):
        d = Decimal
        out = ablation._decision((ablation.TrainingEvidence(8, d(30), d(120), 3),
                                  ablation.TrainingEvidence(16, d(5), d(1), 3),
                                  ablation.TrainingEvidence(32, d(10), d(7), 0)))
        self.assertTrue(out["conflict"])
        self.assertEqual(out["single_nomination"], 8)
        self.assertEqual(out["multi_selection"], 16)
        self.assertEqual({r["window"] for r in out["vetoed"]}, {8, 32})
        self.assertIsNone(ablation._decision(tuple(
            ablation.TrainingEvidence(w, d(30), d(120), 3)
            for w in (8, 16, 32)))["multi_selection"])

    def test_no_tick_or_worker_deadline_does_not_supply_partial_evidence(self):
        meta = dict(self.meta)
        del meta["tick_size"]
        self.manifest.write_text(json.dumps(meta))
        with self.assertRaisesRegex(ValueError, "audited tick"):
            ablation.compare_development(self.lab.root, self.seed("missing-tick"))
        with own_research_worker(self.lab), self.assertRaises(ResearchWorkerBusy):
            ablation.compare_development(self.lab.root, self.identity)
        with patch.object(ablation, "run_backtest", side_effect=BacktestCancelled):
            with self.assertRaises(BacktestCancelled):
                ablation.compare_development(self.lab.root, self.identity)


if __name__ == "__main__":
    unittest.main()
