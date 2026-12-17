import unittest
from unittest.mock import patch

from lab import acceptable, research, simulate
from pipeline import development, digest
from test_pipeline import dataset


class TrialCensusTests(unittest.TestCase):
    def test_every_registered_trial_matches_independent_real_simulation(self):
        dev = dataset(0, 401)
        report = development(dev, 502)
        census = report["trial_census"]
        rows = census["rows"]
        self.assertEqual(len(rows), 800)
        self.assertEqual(census["sha256"], digest(rows))
        self.assertEqual(len({digest(r["idea"]) for r in rows}), 800)
        for row, idea in zip(rows, research(), strict=True):
            expected = simulate(dev.bars[:301], idea)
            self.assertEqual(row["train"], {key: expected[key] for key in row["train"]})
            self.assertEqual(row["stage"] != "train_rejected", acceptable(expected))
        self.assertEqual(census, development(dev, 502)["trial_census"])

    def test_ranking_cutoff_and_rejections_are_accounted_without_more_runs(self):
        sample = dataset(0, 400)
        def train(bars, idea):
            self.assertEqual(len(bars), 300)
            return dict(trades=100, max_monthly_trades=1, profit_factor=2,
                        max_drawdown=.05, **{"return": 1})
        def validate(bars, idea):
            self.assertEqual(len(bars), 100)
            return {"passed": False}
        with patch("pipeline.simulate", side_effect=train) as simulator, \
                patch("pipeline.assess", side_effect=validate) as assess:
            result = development(sample, 500)
        stages = [r["stage"] for r in result["trial_census"]["rows"]]
        self.assertEqual((simulator.call_count, assess.call_count), (800, 12))
        self.assertEqual(stages.count("validation_rejected"), 12)
        self.assertEqual(stages.count("train_passed_unselected"), 788)
        self.assertIsNone(result["selected"])
        self.assertFalse(result["risk_approval"])
