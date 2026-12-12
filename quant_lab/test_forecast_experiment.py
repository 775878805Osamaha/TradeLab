import unittest
from dataclasses import replace

from quant_lab.forecast_experiment import Fixture, score_synthetic_forecasts
from quant_lab.kronos_grid_adapter import Candle, Freeze


class TestMatchedExperiment(unittest.TestCase):
    def setUp(self):
        self.freezes = tuple(Freeze(*("0" * 64,) * 5, context=c, interval_ms=5, seeds=(1, 2))
                             for c in (24, 32))
        self.fixture = Fixture("up-low", 200, tuple(
            Candle(200 + i * 5, 100 + i, 101 + i, 99 + i, 100 + i, 1, 100 + i)
            for i in range(-31, 23)
        ))
        self.calls = []

    def sample(self, context, prefix, stamps, **kwargs):
        self.calls.append((context, prefix, stamps, kwargs))
        return tuple(replace(prefix[-1], close_at_ms=t) for t in stamps)

    def test_paired_origins_and_single_max_inference(self):
        first, _ = score_synthetic_forecasts((self.fixture,), self.freezes, self.sample)
        self.assertEqual(first["sampling_calls"], 4)
        self.assertEqual(len(self.calls), 4)
        for context, prefix, stamps, kwargs in self.calls:
            self.assertEqual(len(prefix), context)
            self.assertEqual(prefix[-1].close_at_ms, self.fixture.origin)
            self.assertEqual(stamps, tuple(range(205, 311, 5)))
            self.assertIn(kwargs["seed"], (1, 2))
        self.assertEqual(self.calls[0][1], self.calls[2][1][-24:])
        self.assertEqual(len(first["cells"]), 20)
        result, _ = score_synthetic_forecasts((self.fixture,), self.freezes, self.sample)
        self.assertEqual(result["sha256"], first["sha256"])
        s = first["cells"][0]["scores"]
        self.assertEqual(s["model"], s["persistence"])
        self.assertEqual(s["model"]["mae"], 1)
        self.assertEqual(s["model"]["directional_accuracy"], 0)

    def test_suffix_target_changes_do_not_change_calls_or_paths(self):
        original, _ = score_synthetic_forecasts((self.fixture,), self.freezes, self.sample)
        before = self.calls[:]
        self.calls.clear()
        b = self.fixture.bars[-1]
        fixture = replace(self.fixture, bars=self.fixture.bars[:-1]+(replace(b, close=b.high),))
        changed, _ = score_synthetic_forecasts((fixture,), self.freezes, self.sample)
        self.assertEqual(self.calls, before)
        self.assertEqual(original["receipts"], changed["receipts"])
        self.assertNotEqual(original["sha256"], changed["sha256"])

    def test_refuses_mismatched_freeze_and_incomplete_input_prior_to_calls(self):
        with self.assertRaisesRegex(ValueError, "cannot modify"):
            score_synthetic_forecasts((self.fixture,), self.freezes[:1] +
                                      (replace(self.freezes[-1], seeds=(3,)),), self.sample)
        with self.assertRaisesRegex(ValueError, "OHLCVA"):
            bad = replace(self.fixture.bars[-1], close_at_ms=200)
            fixture = replace(self.fixture, bars=self.fixture.bars[:-1]+(bad,))
            score_synthetic_forecasts((fixture,), self.freezes, self.sample)
        self.assertEqual(self.calls, [])

    def test_refuses_short_path(self):
        with self.assertRaisesRegex(ValueError, "incomplete forecast"):
            score_synthetic_forecasts((self.fixture,), self.freezes, lambda *a, **k: ())

    def test_malformed_path_fails_default_and_is_not_repaired_in_scalar_diagnostic(self):
        def sample(*args, **kwargs):
            clean = self.sample(*args, **kwargs)
            return (replace(clean[0], high=clean[0].close - 1),) + clean[1:]

        with self.assertRaisesRegex(ValueError, "invalid or noncontiguous"):
            score_synthetic_forecasts((self.fixture,), self.freezes, sample)
        accepted, _ = score_synthetic_forecasts(
            (self.fixture,), self.freezes, sample, close_only_diagnostic=True
        )
        self.assertFalse(accepted["trade_evidence"])
        self.assertEqual(accepted["ohlcva_validation"], {
            "valid_steps": 84, "invalid_steps": 4, "invalid_paths": 4,
            "reasons": {"high_below_body": 4},
        })
        with self.assertRaisesRegex(ValueError, "invalid or noncontiguous"):
            score_synthetic_forecasts((self.fixture,), self.freezes, lambda *a, **k: (
                replace(b, close=-1) for b in self.sample(*a, **k)
            ), close_only_diagnostic=True)
