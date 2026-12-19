"""Read the one admitted Stage 12 archive; never call models or emit prices."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import stat

from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, STEP
from quant_lab.forecast_stage12 import HORIZONS, POLICIES, replay_native_receipt

# The two pins serve different purposes: file bytes before parsing, and the
# existing normalized payload checked again by the Stage 12 replayer.
_FILE_SHA256 = "6f30d2a6ec29f6c39841bdf8192fe8356af82bc0c1c03aa8ad02c396652f8aad"
_RECEIPT_SHA256 = "b2bf5b862abde619c8c6da965ae5e815169e9ad3d6bbaf93969a17f968cf0264"
_MAX_BYTES = 4 * 1024 * 1024
_METHODS = ("model", "persistence", "drift", "moving_average", "empirical_returns")
_METRICS = ("n", "mae", "rmse", "crps", "up_brier", "mean_interval_score",
            "mean_interval_width", "empirical_coverage")


def _contract():
    return {"schema": "tradelab.quant.retained-forecast-comparison.v1",
            "scope": "isolated_synthetic_retained_draws_only",
            "evaluation": "diagnostic_not_independent_holdout",
            "interval_ms": STEP, "context_bars": list(CONTEXTS),
            "horizon_steps": list(HORIZONS), "nominal_interval_coverage": .8,
            "baseline_ma_window": 8, "trend_cutoff_bps": 2, "volatility_cutoff_bps": 10,
            "probability_event": "target_strictly_above_origin_close",
            "policies": list(POLICIES), "timesfm": "not_integrated",
            "new_model_calls": 0, "forecast_prices_emitted": False,
            "strategy_acceptance": False, "paper_eligible": False, "live_order_authority": False,
            "holdout_opened": False}


def _cells(report):
    if report is None:
        return None
    return [{"context_bars": entry["context"], "horizon_steps": entry["horizon"],
             "trend": entry["trend"], "volatility": entry["volatility"],
             "scores": {("kronos_close" if name == "model" else name):
                        {key: entry["scores"][name][key] for key in _METRICS}
                        for name in _METHODS}}
            for entry in report["cells"]]


def _project(raw):
    audited = replay_native_receipt(raw)
    origins = [{"origin_utc_ms": row["origin"], "context_bars": row["context"],
                "synthetic_regime_recipe": row["regime"],
                "strict_base_paths": row["base_accepted"],
                "strict_retained_paths": row["after_retry_accepted"]}
               for row in audited["coverage"]]
    return {**_contract(), "availability": "verified_retained_comparison",
            "receipt_sha256": raw["receipt_sha256"], "origins": origins,
            "opportunities": len(origins),
            "available_origin_contexts": audited["available_origin_contexts"],
            "common_origin_contexts": audited["fully_matched_origin_contexts"],
            "full_policy_cohorts": {name: _cells(audited["full_sample_scores"][name])
                                    for name in POLICIES},
            "common_policy_cohort": {name: _cells(audited["fully_matched_scores"][name])
                                     for name in POLICIES}}


def read_comparison(path=None):
    """Return explicit unavailable or reject input not equal to the admitted bytes."""
    if path is None:
        return {**_contract(), "availability": "archive_not_supplied"}
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or not 0 < info.st_size <= _MAX_BYTES:
            raise ValueError("expected bounded regular synthetic archive")
        with os.fdopen(fd, "rb", closefd=False) as source:
            body = source.read(_MAX_BYTES + 1)
    finally:
        os.close(fd)
    if len(body) != info.st_size or sha256(body).hexdigest() != _FILE_SHA256:
        raise ValueError("archive does not match the admitted synthetic bytes")
    raw = json.loads(body)
    if raw["receipt_sha256"] != _RECEIPT_SHA256:
        raise ValueError("archive does not match the admitted receipt")
    return {**_project(raw), "archive_sha256": _FILE_SHA256}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    try:
        report = read_comparison(args.archive)
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.exit(2, f"retained comparison unavailable: {type(exc).__name__}\n")
    print(json.dumps(report, sort_keys=True, allow_nan=False))


if __name__ == "__main__":
    main()
