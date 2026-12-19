from dataclasses import asdict, replace
from fractions import Fraction
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, PINS, SEEDS, STEP, make_fixtures
from quant_lab.forecast_stage11 import audit_ensemble
from quant_lab.forecast_regimes import OriginForecast, evaluate_regime_ensembles
from quant_lab.forecast_stage12 import POLICIES, fingerprint
from quant_lab.kronos_grid_adapter import Candle, Freeze
from quant_lab.retained_forecast_comparison import (
    _direction_calibration, _direction_cell, read_comparison,
)


def _offset(path_index, fixture_index):
    return 1 if (path_index + fixture_index) % 4 else -1


def fixture(*, variable_close=False):
    """Generate deliberate mock model paths only from confirmed origin context."""
    groups = []
    for index, f in enumerate(make_fixtures()):
        origin_close = f.bars[max(CONTEXTS) - 1].close
        times = [f.origin + i * STEP for i in range(1, 23)]
        for ctx in CONTEXTS:
            paths = [
                (seed, tuple(Candle(t, origin_close,
                                    origin_close + 2 if n == 0 or index % 2 else origin_close - 2,
                                    origin_close - 2,
                                    origin_close + (_offset(n, index) if variable_close else 0),
                                    1., origin_close + (_offset(n, index) if variable_close else 0))
                             for t in times))
                for n, seed in enumerate(SEEDS)
            ]
            audit = audit_ensemble(paths, times, minimum_valid=2, resample_budget=2)
            groups.append(dict(origin=f.origin, context=ctx, base_paths=3,
                               freeze_sha256=Freeze(*PINS, context=ctx, interval_ms=STEP,
                                                    seeds=SEEDS).fingerprint(),
                               attempts=[dict(seed=s, bars=[asdict(b) for b in rows])
                                         for s, rows in paths[:len(audit["attempts"])]],
                               audit=audit["attempts"]))
    payload = dict(groups=groups, pins=list(PINS), interval_ms=STEP, base_paths=3,
                   seeds=list(SEEDS), scope="stage12 native synthetic paths only")
    return json.dumps(dict(receipt=payload, receipt_sha256=fingerprint(payload))).encode()


class RetainedForecastComparisonTest(unittest.TestCase):
    def test_no_archive_is_unavailable_never_a_prediction(self):
        report = read_comparison()
        self.assertEqual(report["availability"], "archive_not_supplied")
        self.assertNotIn("full_policy_cohorts", report)
        self.assertFalse(report["forecast_prices_emitted"])
        self.assertFalse(report["holdout_opened"])
        self.assertEqual(report["new_model_calls"], 0)

    def test_unadmitted_bytes_extra_files_and_symlinks_fail_closed(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "unrelated"
            path.write_bytes(b'{"looks":"legitimate"}')
            with self.assertRaisesRegex(ValueError, "admitted synthetic bytes"):
                read_comparison(path)
            link = Path(root) / "symlink"
            link.symlink_to(path)
            with self.assertRaises(OSError):
                read_comparison(link)
            with self.assertRaisesRegex(ValueError, "bounded regular"):
                read_comparison(root)
            with path.open("wb") as out:
                out.truncate(4 * 1024 * 1024 + 1)
            with self.assertRaisesRegex(ValueError, "bounded regular"):
                read_comparison(path)

    def test_real_replay_scorer_matched_cohorts_and_rehashed_source_refusal(self):
        body = fixture()
        payload = json.loads(body)
        receipt_sha = payload["receipt_sha256"]
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "synthetic-test-only.json"
            path.write_bytes(body)
            with self.assertRaisesRegex(ValueError, "admitted synthetic bytes"):
                read_comparison(path)
            # Override the two immutable production pins for this test only.
            with (patch("quant_lab.retained_forecast_comparison._FILE_SHA256", sha256(body).hexdigest()),
                  patch("quant_lab.retained_forecast_comparison._RECEIPT_SHA256", receipt_sha)):
                report = read_comparison(path)
                self.assertEqual(report, read_comparison(path))
                self.assertEqual(report["opportunities"], 24)
                self.assertEqual(report["interval_ms"], STEP)
                self.assertEqual(report["common_origin_contexts"], 12)
                self.assertEqual(report["available_origin_contexts"],
                                 {"geometry_free_close": 24, "strict_base": 12, "strict_retry": 12})
                for policy, cells in report["common_policy_cohort"].items():
                    self.assertEqual(sum(c["scores"]["kronos_close"]["n"] for c in cells), 12 * 22)
                    # All mock paths equal their witnessed origin, so the
                    # independently causal persistence baseline is identical.
                    for c in cells:
                        self.assertEqual(c["scores"]["persistence"], c["scores"]["kronos_close"])
                self.assertEqual(report["timesfm"], "not_integrated")
                self.assertFalse(report["paper_eligible"])
                self.assertFalse(report["live_order_authority"])
                self.assertEqual(report["new_model_calls"], 0)
                payload["receipt"]["groups"][0]["attempts"][0]["bars"][0]["close_at_ms"] += STEP
                payload["receipt_sha256"] = fingerprint(payload["receipt"])
                path.write_text(json.dumps(payload))
                with self.assertRaisesRegex(ValueError, "admitted synthetic bytes"):
                    read_comparison(path)
            # If a changed archive were admitted, the independent Stage 12
            # timeline still refuses a future/duplicate target in a raw path.
            with (patch("quant_lab.retained_forecast_comparison._FILE_SHA256",
                        sha256(path.read_bytes()).hexdigest()),
                  patch("quant_lab.retained_forecast_comparison._RECEIPT_SHA256",
                        payload["receipt_sha256"])):
                with self.assertRaisesRegex(ValueError, "invalid close-only"):
                    read_comparison(path)

class DirectionCalibrationTest(unittest.TestCase):
    def test_weighted_bins_and_skill_match_independent_fraction_oracle(self):
        history = lambda origin: tuple((t, 10.) for t in range(origin - 7, origin + 1))
        entries = [
            OriginForecast(10, 11, 1, history(10), 11., (11., 11., 9., 9.)),
            OriginForecast(20, 21, 1, history(20), 9., (11., 9., 9., 9.)),
        ]
        scores = evaluate_regime_ensembles(
            entries, source_label="explicit synthetic witness",
            trend_bps=2, volatility_bps=10, ma_window=8,
        )
        cell = _direction_cell(scores["cells"][0])
        methods = cell["methods"]
        observed = [(Fraction(1, 2), 1), (Fraction(1, 4), 0)]
        expected_brier = sum((p - outcome) ** 2 for p, outcome in observed) / 2
        expected_gap = sum(abs(p - outcome) for p, outcome in observed) / 2
        retained = methods["retained_close_paths"]
        self.assertEqual(cell["matched_count"], 2)
        self.assertEqual(retained["brier_loss"], float(expected_brier))
        self.assertEqual(retained["mean_absolute_bin_calibration_gap"], float(expected_gap))
        baseline = methods["persistence"]
        self.assertEqual(baseline["brier_loss"], 0.5)
        self.assertEqual(baseline["retained_paths_brier_advantage"],
                         float(Fraction(1, 2) - expected_brier))
        self.assertEqual(baseline["retained_paths_brier_skill"], float(1 - 2 * expected_brier))
        empty = retained["reliability_bins"][0]
        self.assertEqual((empty["n"], empty["mean_probability"], empty["observed_frequency"]),
                         (0, None, None))
        ties = [replace(entries[0], actual=10.)]
        tied_cell = _direction_cell(evaluate_regime_ensembles(
            ties, source_label="ties are not up",
            trend_bps=2, volatility_bps=10, ma_window=8,
        )["cells"][0])
        perfect_baseline = tied_cell["methods"]["persistence"]
        self.assertEqual(perfect_baseline["brier_loss"], 0.)
        self.assertEqual(perfect_baseline["retained_paths_brier_advantage"], -.25)
        self.assertIsNone(perfect_baseline["retained_paths_brier_skill"])

    def test_no_matched_cohort_is_unavailable_and_mismatched_cells_reject(self):
        self.assertIsNone(_direction_calibration(dict.fromkeys(POLICIES)))
        reports = {name: {"cells": []} for name in POLICIES}
        reports[POLICIES[-1]] = None
        with self.assertRaisesRegex(ValueError, "same cohort"):
            _direction_calibration(reports)
        scores = evaluate_regime_ensembles(
            [OriginForecast(10, 11, 1, tuple((i, 10.) for i in range(3, 11)),
                            10., (9., 11.))],
            source_label="synthetic", trend_bps=2, volatility_bps=10, ma_window=8,
        )
        reports = {name: scores for name in POLICIES}
        reports[POLICIES[-1]] = {"cells": [{**scores["cells"][0], "horizon": 2}]}
        with self.assertRaisesRegex(ValueError, "cohorts disagree"):
            _direction_calibration(reports)
        report = read_comparison(direction_calibration=True)
        self.assertNotIn("matched_direction_calibration", report)
        self.assertEqual(report["availability"], "archive_not_supplied")

    def test_real_archive_scorer_future_label_poison_keeps_cohort_and_probabilities(self):
        body = fixture(variable_close=True)
        src = "quant_lab.retained_forecast_comparison"
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "calibration-synthetic-only.json"
            path.write_bytes(body)
            with (patch(f"{src}._FILE_SHA256", sha256(body).hexdigest()),
                  patch(f"{src}._RECEIPT_SHA256", json.loads(body)["receipt_sha256"])):
                unchanged = read_comparison(path)
                with_diagnostic = read_comparison(path, direction_calibration=True)
                calibration = with_diagnostic.pop("matched_direction_calibration")
                self.assertEqual(unchanged, with_diagnostic)
                self.assertEqual(unchanged["common_origin_contexts"], 12)
                source_fixtures = make_fixtures()

                def poisoned(sign):
                    cut = max(CONTEXTS)
                    output = []
                    for f in source_fixtures:
                        value = f.bars[cut - 1].close + sign
                        future = tuple(replace(b, open=value, high=value + 1, low=value - 1,
                                               close=value, amount=b.volume * value)
                                       for b in f.bars[cut:])
                        output.append(replace(f, bars=f.bars[:cut] + future))
                    return tuple(output)

                module = "quant_lab.forecast_kronos_cpu_experiment.make_fixtures"
                with patch(module, return_value=poisoned(1)):
                    up = read_comparison(path, direction_calibration=True)["matched_direction_calibration"]
                with patch(module, return_value=poisoned(-1)):
                    down = read_comparison(path, direction_calibration=True)["matched_direction_calibration"]
                differing_loss = False
                for policy in POLICIES:
                    cells = calibration["policies"][policy]
                    self.assertEqual(sum(row["matched_count"] for row in cells), 12 * 22)
                    for no_poison, all_up, all_down in zip(
                            cells, up["policies"][policy], down["policies"][policy], strict=True):
                        for key in ("context_bars", "horizon_steps", "trend",
                                    "volatility", "matched_count"):
                            self.assertEqual(no_poison[key], all_up[key])
                            self.assertEqual(no_poison[key], all_down[key])
                        for method in no_poison["methods"]:
                            base = no_poison["methods"][method]
                            u = all_up["methods"][method]
                            d = all_down["methods"][method]
                            for b, ub, db in zip(base["reliability_bins"], u["reliability_bins"],
                                                  d["reliability_bins"], strict=True):
                                for key in ("n", "lower", "upper", "mean_probability"):
                                    self.assertEqual(b[key], ub[key])
                                    self.assertEqual(b[key], db[key])
                                if b["n"]:
                                    self.assertEqual(ub["observed_frequency"], 1.)
                                    self.assertEqual(db["observed_frequency"], 0.)
                            differing_loss |= u["brier_loss"] != d["brier_loss"]
                self.assertTrue(differing_loss)
