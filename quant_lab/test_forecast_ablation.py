import unittest
from dataclasses import replace
from datetime import datetime, timedelta, timezone

from forecast_ablation import Checkpoint, Close, evaluate_paired


DAY = datetime(2026, 1, 1, tzinfo=timezone.utc)
STEP = timedelta(minutes=5)
BARS = tuple(Close(DAY+i*STEP, 101.0+i) for i in range(12))
FIXTURE = Checkpoint("synthetic-test-only", "a"*64, "b"*64, DAY-timedelta(days=2),
                     DAY-timedelta(days=1), "synthetic unit test; not a released model")


class ForecastAblationTest(unittest.TestCase):
    def run_pair(self, predictor, **overrides):
        options = dict(bars=BARS, predictor=predictor, checkpoint=FIXTURE,
                       oos_from=BARS[3].time, oos_through=BARS[-1].time,
                       interval=STEP, context=4, horizon=2, min_origins=4)
        return evaluate_paired(**(options | overrides))

    def test_synthetic_paths_use_causal_context_and_identical_horizons(self):
        def predict(history, targets):
            self.assertEqual(len(history), 4)
            self.assertEqual(targets[0], history[-1].time+STEP)
            self.assertNotIn(targets[1], [bar.time for bar in history])
            return (history[-1].price+1, history[-1].price+2)
        result = self.run_pair(predict)
        self.assertEqual(result["origins"], 4)
        self.assertEqual(len({p["target"] for p in result["rows"]}), 8)
        self.assertEqual(result["by_lead"][2]["forecast_mae_bps"], 0)
        self.assertGreater(result["by_lead"][2]["persistence_mae_bps"], 0)
        self.assertFalse(result["trade_evidence"])

    def test_leaky_checkpoint_fails_before_predictor(self):
        for checkpoint in (replace(FIXTURE, weights_sha256=""),
                           replace(FIXTURE, available_from=BARS[3].time),
                           replace(FIXTURE, training_cutoff=DAY)):
            with self.assertRaisesRegex(ValueError, "provenance"):
                self.run_pair(lambda *_: self.fail("unexpected call"), checkpoint=checkpoint)

    def test_gapped_missing_or_too_short_oos_cannot_shrink(self):
        with self.assertRaisesRegex(ValueError, "noncontiguous"):
            self.run_pair(lambda *_: (), bars=BARS[:5]+BARS[6:])
        with self.assertRaisesRegex(ValueError, "endpoints"):
            self.run_pair(lambda *_: (), oos_through=BARS[-1].time+STEP)
        with self.assertRaisesRegex(ValueError, "insufficient"):
            self.run_pair(lambda *_: (), min_origins=5)

    def test_incomplete_or_invalid_prediction_fails_entire_comparison(self):
        for values in ((), (1,), (1, 2, 3), (1, float("nan")), (0, 1), (True, 1)):
            with self.assertRaisesRegex(ValueError, "invalid prediction"):
                self.run_pair(lambda *_: values)

    def test_flat_baseline_does_not_claim_infinite_skill(self):
        result = self.run_pair(lambda *_: (100, 100),
                               bars=tuple(replace(bar, price=100) for bar in BARS))
        self.assertIsNone(result["by_lead"][2]["skill_vs_persistence"])
