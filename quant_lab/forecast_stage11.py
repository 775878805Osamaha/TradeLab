"""Fail-closed Kronos path acceptance and selection-bias diagnostics, offline only."""
from collections import Counter
from hashlib import sha256
import json
from statistics import median

from quant_lab.forecast_distribution import empirical_quantile
from quant_lab.forecast_ohlc_geometry import audit_ohlc_geometry
from quant_lab.forecast_regimes import OriginForecast, evaluate_regime_ensembles
from quant_lab.kronos_grid_adapter import Candle


def audit_ensemble(draws, timestamps, *, minimum_valid=1, resample_budget=0):
    """Audit ordered (seed, path) attempts. Additional draws must be genuine.

    The first attempts are the base ensemble; at most resample_budget trailing
    attempts are an already-generated, predeclared retry stream. No bootstrapped
    duplicate can replace a rejected path. No geometry is changed. Distribution
    shifts compare identical close fields on full base and selected paths.
    """
    draws = tuple(draws)
    seeds = tuple(seed for seed, _ in draws)
    return _audit_seed_stream(seeds, timestamps, lambda index, _seed: draws[index][1],
                              minimum_valid=minimum_valid, resample_budget=resample_budget)


def audit_sample_stream(seeds, timestamps, sample, *, minimum_valid=1, resample_budget=0):
    """Evaluate original paths from a caller's seeded sampler, lazily and at bounded cost.

    The sampler is called at most once per seed and receives exactly the fixed
    timestamp tuple. All base attempts are drawn; optional trailing retry seeds
    are requested only until the minimum is reached. Sampler and receipt
    provenance remain the caller's responsibility. This function is not a sandbox.
    """
    if not callable(sample):
        raise ValueError("a seeded sampler is required")
    times = tuple(timestamps)
    return _audit_seed_stream(tuple(seeds), times, lambda _i, seed: sample(seed, times),
                              minimum_valid=minimum_valid, resample_budget=resample_budget)


def _audit_seed_stream(seeds, timestamps, draw, *, minimum_valid, resample_budget):
    times = tuple(timestamps)
    if (type(minimum_valid) is not int or minimum_valid < 1
            or type(resample_budget) is not int
            or not 0 <= resample_budget < len(seeds)):
        raise ValueError("invalid acceptance configuration")
    if (not times or any(type(t) is not int for t in times)
            or any(a >= b for a, b in zip(times, times[1:]))):
        raise ValueError("expected identical, strictly increasing timestamp grid")
    base_n = len(seeds) - resample_budget
    if any(type(s) is not int or not 0 <= s < 2**32 for s in seeds) or len(set(seeds)) != len(seeds):
        raise ValueError("expected unique uint32 attempt seeds")
    raw, accepted, records, rejected_flags = [], [], [], Counter()
    failed = candles = 0
    for index, seed in enumerate(seeds):
        if index >= base_n and len(accepted) >= minimum_valid:
            break
        path = tuple(draw(index, seed))
        audit = audit_ohlc_geometry(path, times)
        valid = not audit["violations"]
        if index < base_n:
            raw.append(path)
            failed += not valid
        if valid:
            accepted.append(path)
        else:
            candles += len(audit["violations"])
            rejected_flags.update(audit["violation_counts"])
        records.append({"seed": seed, "retry": index >= base_n,
                        "accepted": valid, "raw_sha256": audit["raw_sha256"],
                        "violations": audit["violations"]})
    ready = len(accepted) >= minimum_valid
    shifts = []
    for i, t in enumerate(times):
        a, b = [p[i].close for p in raw], [p[i].close for p in accepted]
        def pack(xs):
            return ({str(q): empirical_quantile(xs, q) for q in (.1, .5, .9)} if xs else None)
        before, after = pack(a), pack(b)
        shifts.append({"timestamp_ms": t, "base_raw_close_quantiles": before,
                       "accepted_close_quantiles": after,
                       "conditional_minus_raw_median": median(b) - median(a) if b else None})
    return {"base_paths": base_n, "base_rejected_paths": failed,
            "base_rejection_rate": failed / base_n,
            "retry_attempts": len(records) - base_n, "accepted_paths": len(accepted),
            "accepted_ensemble": tuple(accepted) if ready else (),
            "shortfall": max(0, minimum_valid - len(accepted)),
            "invalid_candles": candles, "violation_counts": dict(rejected_flags),
            "attempts": records, "distribution_shift": shifts,
            "eligible_for_trade_simulation": False}


def evaluate_stage10_receipt(receipt, *, minimum_valid=1):
    """Pair frozen synthetic receipt with exact generated origins and causal baselines."""
    from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, PINS, SEEDS, STEP, make_fixtures
    from quant_lab.kronos_grid_adapter import Freeze

    source = receipt["diagnostic"]
    digest = sha256(json.dumps(source, sort_keys=True, separators=(",", ":"),
                               allow_nan=False).encode()).hexdigest()
    if (digest != receipt["sha256"] or source["holdout_opened"] is not False
            or source["scope"] != "synthetic single-path CPU diagnostics only"):
        raise ValueError("receipt provenance/digest mismatch")
    fixtures = {f.origin: f for f in make_fixtures()}
    grouped = {}
    for trace in source["traces"]:
        key = (trace["origin"], trace["context"])
        grouped.setdefault(key, []).append(trace)
    if set(grouped) != {(o, c) for o in fixtures for c in CONTEXTS}:
        raise ValueError("incomplete frozen origin/context design")

    reports, native, valid, native_matched = [], [], [], []
    for (o, c), traces in sorted(grouped.items()):
        fixture = fixtures[o]
        if set(t["seed"] for t in traces) != set(SEEDS[:3]) or len(traces) != 3:
            raise ValueError("incomplete frozen seeds")
        freeze = Freeze(*PINS, context=c, interval_ms=STEP, seeds=SEEDS[:3]).fingerprint()
        if any(t["regime"] != fixture.regime or t["freeze_sha256"] != freeze for t in traces):
            raise ValueError("frozen configuration mismatch")
        prefix, future = fixture.bars[max(CONTEXTS)-c:max(CONTEXTS)], fixture.bars[max(CONTEXTS):]
        draws = tuple((t["seed"], tuple(Candle(**r) for r in t["native_raw"])) for t in traces)
        a = audit_ensemble(draws, [b.close_at_ms for b in future], minimum_valid=minimum_valid)
        kept = a.pop("accepted_ensemble")
        if any(x["raw_sha256"] != t["geometry"]["raw_sha256"]
               for x, t in zip(a["attempts"], traces, strict=True)):
            raise ValueError("raw path digest mismatch")
        for i, b in enumerate(future):
            args = (o, b.close_at_ms, i + 1,
                    tuple((p.close_at_ms, p.close) for p in prefix), b.close)
            row = OriginForecast(*args, tuple(p[i].close for _, p in draws))
            native.append(row)
            if kept:
                native_matched.append(row)
                valid.append(OriginForecast(*args, tuple(p[i].close for p in kept)))
        reports.append(dict(a, origin=o, context=c, regime=fixture.regime))
    score = lambda rows: evaluate_regime_ensembles(
        rows, source_label="frozen synthetic Stage 10 geometry diagnostic",
        trend_bps=2, volatility_bps=10, ma_window=8) if rows else None
    ready = sum(r["shortfall"] == 0 for r in reports)
    return {"raw_receipt_sha256": digest, "synthetic_only": True, "holdout_opened": False,
            "trade_evidence": False, "groups": reports, "origin_contexts": len(reports),
            "accepted_origin_contexts": ready, "base_attempts": sum(r["base_paths"] for r in reports),
            "base_rejections": sum(r["base_rejected_paths"] for r in reports),
            "invalid_candles": sum(r["invalid_candles"] for r in reports),
            "minimum_valid_paths": minimum_valid,
            "grid_cells_in_design": 22 * 25, "grid_executed": False,
            "grid_block_reason": ("insufficient valid paths" if ready < len(reports)
                                  else "synthetic diagnostic; not an execution feed"),
            "raw_close_only": score(native), "matched_raw_close_only": score(native_matched),
            "matched_accepted_close_only": score(valid)}


if __name__ == "__main__":
    from argparse import ArgumentParser
    from pathlib import Path

    p = ArgumentParser(description=__doc__)
    p.add_argument("receipt", type=Path)
    p.add_argument("--minimum-valid", type=int, default=1)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    result = evaluate_stage10_receipt(json.loads(args.receipt.read_text()),
                                      minimum_valid=args.minimum_valid)
    args.output.write_text(json.dumps(result, sort_keys=True, indent=2, allow_nan=False) + "\n")
