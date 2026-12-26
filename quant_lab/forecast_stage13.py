"""Retained-draw Kronos research adjudication. No strategy or order simulation."""
from math import exp, isfinite, log
from statistics import fmean, median

from quant_lab.forecast_kronos_cpu_experiment import CONTEXTS, make_fixtures
from quant_lab.forecast_stage12 import HORIZONS, replay_native_receipt

LEADS = (1, 8, 22)
THRESHOLD_BPS = 25
COST_BPS = (0, 10, 25, 50)
POLICIES = ("native_close", "strict_close", "persistence", "drift",
            "empirical_log_returns", "moving_average")


def _positive(value):
    return type(value) in (float, int) and isfinite(value) and value > 0


def geometry_change(rows):
    """Measure body-envelope excursions with immutable inputs; return no candles."""
    count = malformed = changed = collapsed = 0
    original_width, constrained_width = [], []
    for b in rows:
        o, h, l, c = (b[k] for k in ("open", "high", "low", "close"))
        if not all(_positive(p) for p in (o, h, l, c)):
            raise ValueError("diagnostic requires positive finite OHLC")
        top, bottom = max(o, c), min(o, c)
        upper, lower = max(h - top, 0), max(bottom - l, 0)
        proposed_high, proposed_low = max(h, top), min(l, bottom)
        violations = h < top or l > bottom
        count += 1
        malformed += violations
        changed += proposed_high != h or proposed_low != l
        collapsed += (violations and (upper == 0 or lower == 0))
        # Keep signed width for the native representation; do not silently erase inversions.
        original_width.append((h - l) / c * 10000)
        constrained_width.append((proposed_high - proposed_low) / c * 10000)
    if not count:
        raise ValueError("expected at least one native OHLC row")
    return {"candles": count, "original_malformed": malformed, "changed": changed,
            "collapsed_excursion_on_malformed": collapsed,
            "mean_native_signed_width_bps": fmean(original_width),
            "mean_envelope_width_bps": fmean(constrained_width),
            "median_width_change_bps": median(b-a for a, b in zip(original_width, constrained_width)),
            "maximum_width_change_bps": max(b-a for a, b in zip(original_width, constrained_width)),
            "close_scores_change_by_construction": False, "tradable_ohlc_emitted": False}


def signed_move_panel(rows, threshold_bps=THRESHOLD_BPS):
    """Signed terminal close movement minus fixed symmetric sensitivity costs.

    No fills, position sizing, overlapping-capital assumption, time path, or
    trade return. Unselected and unavailable cases contribute exactly zero to
    the opportunity-normalized summary, not to the selected-only summary.
    """
    rows = tuple(rows)
    if (not rows or type(threshold_bps) not in (int, float)
            or not isfinite(threshold_bps) or threshold_bps <= 0):
        raise ValueError("nonempty rows and positive finite threshold required")
    selected, available, hits = [], 0, 0
    for ref, actual, pred in rows:
        if not (_positive(ref) and _positive(actual) and (pred is None or _positive(pred))):
            raise ValueError("invalid terminal price")
        if pred is None:
            continue
        available += 1
        direction_bps = (pred - ref) / ref * 10000
        signed_bps = ((actual - ref) / ref * 10000) * (1 if direction_bps > 0 else -1)
        if not (isfinite(direction_bps) and isfinite(signed_bps)):
            raise ValueError("nonfinite signed close movement")
        if abs(direction_bps) >= threshold_bps:
            selected.append(signed_bps)
            hits += signed_bps > 0
    return {"opportunities": len(rows), "forecast_available": available,
            "selected": len(selected), "positive_direction_count": hits,
            "selected_coverage": len(selected) / len(rows),
            "scores": [{"round_trip_sensitivity_bps": k,
                        "selected_mean_signed_move_less_haircut_bps":
                            fmean(x-k for x in selected) if selected else None,
                        "per_opportunity_mean_signed_move_less_haircut_bps":
                            sum((x-k) for x in selected) / len(rows)} for k in COST_BPS]}


def research_decision(report):
    """Explicit workflow-level deny: no possible output is executable or paper-ready."""
    available = report["available_origin_contexts"]["strict_retry"]
    opportunities = len(report["coverage"])
    if (type(available) is not int or not 0 <= available <= opportunities or not opportunities
            or report.get("synthetic_only") is not True
            or report.get("holdout_opened") is not False
            or report.get("eligible_for_trade_simulation") is not False):
        raise ValueError("unrecognized diagnostic scope")
    return {"integration_default": "off", "optional_research": "retained_draw_diagnostics_only",
            "paper_execution": False, "live_execution": False, "strategy_acceptance": False,
            "holdout_authorization": False, "strict_complete_origin_contexts": available,
            "origin_context_opportunities": opportunities,
            "requires_new_evidence": ["independent checkpoint/training cutoff provenance",
                                      "preregistered external evaluation against causal baselines",
                                      "coverage and calibrated geometry for any OHLC use case",
                                      "separate acceptance and explicit execution authorization"]}


def evaluate_retained(native):
    audited = replay_native_receipt(native)
    all_groups = native["receipt"]["groups"]
    fixtures = {f.origin: f for f in make_fixtures()}
    limited = []
    panels = {h: {n: [] for n in POLICIES} for h in LEADS}
    matched = {h: {n: [] for n in POLICIES} for h in LEADS}
    raw_candles = []
    for g in all_groups:
        origin, context = g["origin"], g["context"]
        f = fixtures[origin]
        start = max(CONTEXTS)
        history = [b.close for b in f.bars[start-context:start]]
        logs = tuple(map(log, history))
        ref = history[-1]
        all_attempts = g["attempts"]
        audit = g["audit"]
        eligible = [a["bars"] for a, audit_row in zip(all_attempts, audit, strict=True)
                    if audit_row["accepted"]]
        is_matched = len(eligible) >= 2
        base = [a["bars"] for a in all_attempts[:g["base_paths"]]]
        raw_candles.extend(b for path in base for b in path)
        limited.append(dict(origin=origin, context=context, strict_coverage=is_matched,
                            regime=f.regime))
        for h in LEADS:
            i = HORIZONS.index(h)
            actual = f.bars[start+i].close
            p = {"native_close": median(k[i]["close"] for k in base),
                 "strict_close": median(k[i]["close"] for k in eligible) if is_matched else None,
                 "persistence": ref, "drift": ref * exp((logs[-1]-logs[0]) / (len(logs)-1) * h),
                 "empirical_log_returns": median(ref * exp(b-a) for a,b in zip(logs,logs[h:])),
                 "moving_average": fmean(history[-8:])}
            for name, value in p.items():
                row = ref, actual, value
                panels[h][name].append(row)
                if is_matched:
                    matched[h][name].append(row)
    panel = lambda cases: {str(h): {k: signed_move_panel(v) for k,v in f.items()}
                           for h,f in cases.items()} if all(
                               rows for group in cases.values() for rows in group.values()) else None
    return {"raw_receipt_sha256": native["receipt_sha256"], "synthetic_only": True,
            "new_model_calls": 0, "holdout_opened": False, "eligible_for_trade_simulation": False,
            "direction_threshold_bps": THRESHOLD_BPS, "geometry_baseline_draws": geometry_change(raw_candles),
            "full_opportunity_panel": panel(panels), "matched_strict_coverage_panel": panel(matched),
            "origin_context_roster": limited, "decision": research_decision(audited)}


if __name__ == "__main__":
    import argparse
    import json
    from pathlib import Path

    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("receipt", type=Path)
    p.add_argument("output", type=Path)
    args = p.parse_args()
    result = evaluate_retained(json.loads(args.receipt.read_text()))
    args.output.write_text(json.dumps(result, sort_keys=True, indent=2, allow_nan=False) + "\n")
