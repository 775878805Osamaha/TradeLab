import unittest
from dataclasses import replace
from datetime import datetime, timedelta, timezone

from forecast_ablation import Checkpoint, Close
from forecast_grid import (HORIZONS, THRESHOLDS_BPS, ResearchGrid,
                           close_series_fingerprint, evaluate_research_grid)


class ForecastGridTests(unittest.TestCase):
    def setUp(self):
        self.t0 = datetime(2025, 1, 1, tzinfo=timezone.utc)
        self.dt = timedelta(minutes=1)
        date = lambda n: self.t0 + n * self.dt
        self.checkpoint = Checkpoint("checkpoint", "a" * 64, "b" * 64, date(-3), date(-2), "receipt")
        self.bars = tuple(Close(date(i), 100 + i * .1) for i in range(445))
        self.design = ResearchGrid("BTCUSDT", "Binance Spot", "c" * 64,
                                   close_series_fingerprint(self.bars), "d" * 64,
                                   date(-1), date(4), date(444), date(445), self.dt, 3)
        self.pin = self.design.fingerprint(self.checkpoint)

    def run_grid(self, predictor, **overrides):
        return evaluate_research_grid(**({"design": self.design, "checkpoint": self.checkpoint,
                                         "registration_sha256": self.pin, "bars": self.bars,
                                         "predictor": predictor} | overrides))

    def test_all_cells_share_one_causal_prediction_per_nonoverlapping_origin(self):
        calls = []
        def predictor(prefix, targets):
            self.assertEqual(len(prefix), 3)
            self.assertEqual(len(targets), 22)
            self.assertEqual(targets[0] - prefix[-1].time, self.dt)
            self.assertLessEqual(targets[-1], self.design.research_through)
            if calls:
                self.assertEqual(calls[-1], prefix[-1].time)
            calls.append(targets[-1])
            return (prefix[-1].price * 1.002,) * 22
        result = self.run_grid(predictor)
        self.assertEqual(len(calls), 20)
        self.assertEqual(len(result["cells"]), 550)
        self.assertEqual({(c["horizon"], c["threshold_bps"]) for c in result["cells"]},
                         {(h, t) for h in HORIZONS for t in THRESHOLDS_BPS})
        self.assertTrue(all(c["origins"] == len(calls) for c in result["cells"]))
        self.assertEqual(result["cells"][0]["conditional_direction_accuracy"], 1)
        self.assertIsNone(result["cells"][24]["conditional_direction_accuracy"])
        self.assertFalse(result["trade_evidence"])
        self.assertFalse(result["holdout_evaluated"])

    def test_unsafe_inputs_rejected_before_inference(self):
        def fail(*args):
            self.fail("unsafe design must not reach predictor")
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            self.run_grid(fail, design=replace(self.design, context=2))
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            self.run_grid(fail, checkpoint=replace(self.checkpoint, weights_sha256="f" * 64))
        with self.assertRaisesRegex(ValueError, "bounded research archive"):
            self.run_grid(fail, bars=(*self.bars, Close(self.design.reserved_from, 150)))
        with self.assertRaisesRegex(ValueError, "close scoring view fingerprint"):
            self.run_grid(fail, bars=self.bars[:4] + (replace(self.bars[4], price=50),) + self.bars[5:])
        gap = self.bars[:40] + self.bars[41:]
        gapped_design = replace(self.design, close_series_sha256=close_series_fingerprint(gap))
        with self.assertRaisesRegex(ValueError, "noncontiguous"):
            self.run_grid(fail, design=gapped_design,
                          registration_sha256=gapped_design.fingerprint(self.checkpoint), bars=gap)
        with self.assertRaisesRegex(ValueError, "non-prospective"):
            replace(self.design, registered_at=self.design.research_from).fingerprint(self.checkpoint)
        with self.assertRaisesRegex(ValueError, "non-prospective"):
            replace(self.design, reserved_from=self.design.research_through).fingerprint(self.checkpoint)
        with self.assertRaisesRegex(ValueError, "non-prospective"):
            replace(self.design, min_origins=19).fingerprint(self.checkpoint)

    def test_bad_predictions_and_sparse_samples_fail_instead_of_dropping(self):
        with self.assertRaisesRegex(ValueError, "selective omission forbidden"):
            self.run_grid(lambda *_: [100] * 21)
        short = replace(self.design, research_through=self.bars[-2].time,
                        close_series_sha256=close_series_fingerprint(self.bars[:-1]))
        with self.assertRaisesRegex(ValueError, "insufficient predeclared"):
            self.run_grid(lambda *_: self.fail("insufficient sample must not run"),
                          design=short, registration_sha256=short.fingerprint(self.checkpoint),
                          bars=self.bars[:-1])
