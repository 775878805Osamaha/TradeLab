"""Close-only Kronos research diagnostics; never converts closes to tradable OHLC."""
from collections import defaultdict
from hashlib import sha256
import json
from math import isfinite
from statistics import fmean, median

from quant_lab.forecast_regimes import OriginForecast, evaluate_regime_ensembles
from quant_lab.forecast_stage11 import audit_ensemble, audit_sample_stream
from quant_lab.kronos_grid_adapter import Candle

POLICIES = ("geometry_free_close", "strict_base", "strict_retry")
HORIZONS = tuple(range(1, 23))
THRESHOLDS_BPS = tuple(range(5, 126, 5))


def fingerprint(value):
    return sha256(json.dumps(value, sort_keys=True, separators=(",", ":"),
                             allow_nan=False).encode()).hexdigest()


def close_ensemble(paths, timestamps):
    """Extract only close; deliberately ignore OHLC geometry, not route to broker."""
    times = tuple(timestamps)
    if (not times or any(type(t) is not int for t in times)
            or any(a >= b for a, b in zip(times, times[1:]))):
        raise ValueError("invalid close target timeline")
    paths = tuple(tuple(p) for p in paths)
    for p in paths:
        if (tuple(b.close_at_ms for b in p) != times
                or any(type(b.close) not in (int, float) or not isfinite(b.close)
                       or not b.close > 0 for b in p)):
            raise ValueError("invalid close-only sample")
    return tuple(tuple(b.close for b in p) for p in paths)


def direction_grid(cases):
    """Full 22×25 descriptive grid, not strategy rules, P&L or independent trials.

    Missing ensembles stay in the denominator. Ties count as no direction;
    a selected prediction compared against unchanged realized close is a miss.
    """
    cases = list(cases)
    if not cases:
        raise ValueError("at least one opportunity is required")
    grouped, seen = defaultdict(list), set()
    for origin, context, horizon, reference, actual, samples in cases:
        key = origin, context, horizon
        if (any(type(v) is not int for v in key) or type(context) is not int
                or context < 1 or key in seen or horizon not in HORIZONS):
            raise ValueError("invalid or duplicate grid coordinate")
        seen.add(key)
        if any(type(x) not in (int, float) or not isfinite(x) or x <= 0
               for x in (reference, actual, *samples)):
            raise ValueError("invalid close for direction grid")
        bps = (median(samples) - reference) / reference * 10000 if samples else None
        if bps is not None and not isfinite(bps):
            raise ValueError("non-finite direction magnitude")
        grouped[horizon].append((bps, actual - reference))
    if set(grouped) != set(HORIZONS):
        raise ValueError("all 22 horizons must be represented")
    if any({(o, c) for o, c, h in seen if h == horizon}
           != {(o, c) for o, c, h in seen if h == HORIZONS[0]} for horizon in HORIZONS):
        raise ValueError("grid origins must be balanced across horizons")
    cells = []
    for h in HORIZONS:
        opportunities = grouped[h]
        available = sum(a is not None for a, _ in opportunities)
        for threshold in THRESHOLDS_BPS:
            selected = [(p, a) for p, a in opportunities if p is not None and abs(p) >= threshold]
            correct = sum((p > 0 and a > 0) or (p < 0 and a < 0) for p, a in selected)
            cells.append({"horizon": h, "threshold_bps": threshold,
                          "opportunities": len(opportunities), "forecast_available": available,
                          "selected": len(selected), "direction_hits": correct,
                          "direction_accuracy": correct / len(selected) if selected else None,
                          "selection_coverage": len(selected) / len(opportunities)})
    return cells


def paired_diagnostics(groups, *, minimum_valid=2):
    """Score full and matched subsets of synthetic native path attempts only."""
    from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, STEP, make_fixtures

    fixtures = {f.origin: f for f in make_fixtures()}
    grids = {p: [] for p in POLICIES}
    samples = {p: {} for p in POLICIES}
    coverage = []
    seen = set()
    for g in groups:
        key = g["origin"], g["context"]
        if key in seen or key[0] not in fixtures or key[1] not in CONTEXTS:
            raise ValueError("unexpected or duplicate frozen origin/context")
        seen.add(key)
        origin, context = key
        fixture = fixtures[origin]
        prefix = fixture.bars[max(CONTEXTS)-context:max(CONTEXTS)]
        future = fixture.bars[max(CONTEXTS):]
        assert len(future) == len(HORIZONS)
        times = tuple(b.close_at_ms for b in future)
        if times != tuple(origin + h * STEP for h in HORIZONS):
            raise ValueError("unexpected frozen fixture timeline")
        draws = tuple((r["seed"], tuple(Candle(**b) for b in r["bars"])) for r in g["attempts"])
        base_n = g["base_paths"]
        if type(base_n) is not int or not 0 < base_n <= len(draws):
            raise ValueError("invalid base path count")
        native = close_ensemble((p for _, p in draws[:base_n]), times)
        base = audit_ensemble(draws[:base_n], times, minimum_valid=minimum_valid)
        retry = audit_ensemble(draws, times, minimum_valid=minimum_valid,
                               resample_budget=len(draws)-base_n)
        if len(retry["attempts"]) != len(draws) or g.get("audit") != retry["attempts"]:
            raise ValueError("receipt retries or raw path digests do not match")
        ensembles = dict(zip(POLICIES, (
            native, close_ensemble(base["accepted_ensemble"], times),
            close_ensemble(retry["accepted_ensemble"], times)), strict=True))
        coverage.append({"origin": origin, "context": context, "regime": fixture.regime,
                         "base_rejected": base["base_rejected_paths"],
                         "base_accepted": base["accepted_paths"], "retry_count": retry["retry_attempts"],
                         "after_retry_accepted": retry["accepted_paths"]})
        closed = tuple((b.close_at_ms, b.close) for b in prefix)
        for name, ensemble in ensembles.items():
            cases = []
            for i, bar in enumerate(future):
                scalar = tuple(p[i] for p in ensemble)
                grids[name].append((origin, context, i+1, prefix[-1].close, bar.close, scalar))
                if scalar:
                    cases.append(OriginForecast(origin, bar.close_at_ms, i+1, closed, bar.close, scalar))
            if cases:
                samples[name][key] = cases
    if seen != {(o, c) for o in fixtures for c in CONTEXTS}:
        raise ValueError("missing frozen fixture cells")

    def score(name, keys):
        rows = [case for key in sorted(keys) for case in samples[name][key]]
        return (evaluate_regime_ensembles(rows, source_label="synthetic native close diagnostics",
                                         trend_bps=2, volatility_bps=10, ma_window=8) if rows else None)
    full = {n: score(n, samples[n]) for n in POLICIES}
    shared = set.intersection(*(set(samples[n]) for n in POLICIES))
    policy_matched = {n: {n: score(n, samples[n]),
                          "geometry_free_close": score("geometry_free_close", samples[n])}
                      for n in POLICIES[1:]}
    sensitivity = {}
    for k in (1, 2, 3):
        by_stratum = defaultdict(lambda: {"opportunities": 0, "strict_base": 0, "strict_retry": 0})
        for row in coverage:
            name = "{}:{}".format(row["context"], row["regime"])
            for stratum in ("all", name):
                by_stratum[stratum]["opportunities"] += 1
                by_stratum[stratum]["strict_base"] += row["base_accepted"] >= k
                by_stratum[stratum]["strict_retry"] += row["after_retry_accepted"] >= k
        sensitivity[k] = dict(by_stratum)
    return {"synthetic_only": True, "holdout_opened": False,
            "coverage_sensitivity_on_captured_attempts": sensitivity, "eligible_for_trade_simulation": False,
            "execution_grid_executed": False, "coverage": coverage,
            "available_origin_contexts": {n: len(samples[n]) for n in POLICIES},
            "fully_matched_origin_contexts": len(shared), "full_sample_scores": full,
            "fully_matched_scores": {n: score(n, shared) for n in POLICIES},
            "policy_matched_scores": policy_matched,
            "non_trading_direction_grid": {n: direction_grid(grids[n]) for n in POLICIES}}


def replay_native_receipt(raw, *, minimum_valid=2):
    from quant_lab.forecast_kronos_cpu_experiment import PINS, SEEDS, STEP
    from quant_lab.kronos_grid_adapter import Freeze
    payload = raw["receipt"]
    if (payload["pins"] != list(PINS) or payload["interval_ms"] != STEP
            or payload["base_paths"] != 3 or payload["seeds"] != list(SEEDS)
            or payload["scope"] != "stage12 native synthetic paths only"
            or raw["receipt_sha256"] != fingerprint(payload)):
        raise ValueError("native-sampling receipt digest or scope mismatch")
    for g in payload["groups"]:
        frozen = Freeze(*PINS, context=g["context"], interval_ms=STEP,
                        seeds=tuple(payload["seeds"])).fingerprint()
        if frozen != g["freeze_sha256"]:
            raise ValueError("frozen seed configuration mismatch")
        observed = [a["seed"] for a in g["attempts"]]
        if g["base_paths"] != payload["base_paths"] or observed != payload["seeds"][:len(observed)]:
            raise ValueError("native attempt seed order differs from receipt plan")
    return paired_diagnostics(payload["groups"], minimum_valid=minimum_valid)


if __name__ == "__main__":
    from argparse import ArgumentParser
    from pathlib import Path

    p = ArgumentParser(description=__doc__)
    p.add_argument("receipt", type=Path)
    p.add_argument("output", type=Path)
    args = p.parse_args()
    report = replay_native_receipt(json.loads(args.receipt.read_text()))
    args.output.write_text(json.dumps(report, sort_keys=True, indent=2, allow_nan=False) + "\n")
