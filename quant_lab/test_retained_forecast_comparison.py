from dataclasses import asdict
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, PINS, SEEDS, STEP, make_fixtures
from quant_lab.forecast_stage11 import audit_ensemble
from quant_lab.forecast_stage12 import fingerprint
from quant_lab.kronos_grid_adapter import Candle, Freeze
from quant_lab.retained_forecast_comparison import read_comparison


def fixture():
    """Generate deliberate mock model paths only from confirmed origin context."""
    groups = []
    for index, f in enumerate(make_fixtures()):
        origin_close = f.bars[max(CONTEXTS) - 1].close
        times = [f.origin + i * STEP for i in range(1, 23)]
        for ctx in CONTEXTS:
            paths = [
                (seed, tuple(Candle(t, origin_close,
                                    origin_close + 2 if n == 0 or index % 2 else origin_close - 2,
                                    origin_close - 2, origin_close, 1., origin_close)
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
