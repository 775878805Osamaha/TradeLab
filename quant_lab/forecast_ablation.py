"""Offline model-vs-persistence evaluation with a chronological checkpoint gate."""
from dataclasses import dataclass
from datetime import datetime, timedelta
from math import fsum, isfinite
import re


@dataclass(frozen=True)
class Checkpoint:
    revision: str
    weights_sha256: str
    tokenizer_sha256: str
    training_cutoff: datetime
    available_from: datetime
    provenance_reference: str


@dataclass(frozen=True)
class Close:
    time: datetime
    price: float


def _utc(value):
    return isinstance(value, datetime) and value.utcoffset() == timedelta(0)


def _price(value):
    return type(value) in (int, float) and isfinite(value) and value > 0


def evaluate_paired(*, bars, predictor, checkpoint, oos_from, oos_through,
                    interval, context, horizon, min_origins=20):
    """Compare identical horizons. Provenance supplied by the caller needs independent verification.

    The predictor receives a frozen causal prefix and target timestamps only.
    Use an isolated local runner for real forecasts; a Python callback can
    use outside state, so the callback interface alone is not a sandbox.
    """
    if (not isinstance(checkpoint, Checkpoint)
            or not all(isinstance(v, str) and v.strip() for v in
                       (checkpoint.revision, checkpoint.provenance_reference))
            or not all(isinstance(v, str) and re.fullmatch("[0-9a-f]{64}", v)
                       for v in (checkpoint.weights_sha256, checkpoint.tokenizer_sha256))
            or not all(_utc(t) for t in (checkpoint.training_cutoff,
                                         checkpoint.available_from, oos_from, oos_through))
            or not checkpoint.training_cutoff <= checkpoint.available_from < oos_from < oos_through):
        raise ValueError("invalid checkpoint provenance or chronological OOS boundary")
    if (not isinstance(interval, timedelta) or interval <= timedelta(0)
            or any(type(n) is not int or n < 1 for n in (context, horizon, min_origins))):
        raise ValueError("invalid fixed interval, context, horizon or sample floor")
    bars = tuple(bars)
    for i, bar in enumerate(bars):
        if (not isinstance(bar, Close) or not _utc(bar.time) or not _price(bar.price)
                or (i and bar.time-bars[i-1].time != interval)):
            raise ValueError("noncontiguous or invalid closed-bar series")
    position = {bar.time: i for i, bar in enumerate(bars)}
    first, last = position.get(oos_from), position.get(oos_through)
    if first is None or last is None or first + 1 < context:
        raise ValueError("declared OOS endpoints or causal context unavailable")
    origins = range(first, last-horizon+1, horizon)
    if len(origins) < min_origins:
        raise ValueError("insufficient predeclared paired OOS origins")
    rows = []
    for i in origins:
        prefix = bars[i-context+1:i+1]
        targets = tuple(bars[i].time+interval*k for k in range(1, horizon+1))
        estimates = tuple(predictor(prefix, targets))
        if len(estimates) != horizon or not all(_price(v) for v in estimates):
            raise ValueError("invalid prediction; selective omission forbidden")
        for k, (target, estimate) in enumerate(zip(targets, estimates), start=1):
            actual, baseline = bars[i+k].price, bars[i].price
            rows.append(dict(origin=bars[i].time.isoformat(), target=target.isoformat(),
                             lead=k, forecast=estimate, persistence=baseline, actual=actual,
                             forecast_error_bps=abs(estimate-actual)/baseline*10000,
                             baseline_error_bps=abs(baseline-actual)/baseline*10000))
    by_lead = {}
    for k in range(1, horizon+1):
        sample = rows[k-1::horizon]
        model = fsum(p["forecast_error_bps"] for p in sample)/len(sample)
        baseline = fsum(p["baseline_error_bps"] for p in sample)/len(sample)
        by_lead[k] = dict(paired_targets=len(sample), forecast_mae_bps=model,
                          persistence_mae_bps=baseline, mae_delta_bps=model-baseline,
                          skill_vs_persistence=(1-model/baseline) if baseline else None)
    return dict(revision=checkpoint.revision, weights_sha256=checkpoint.weights_sha256,
                tokenizer_sha256=checkpoint.tokenizer_sha256,
                training_cutoff=checkpoint.training_cutoff.isoformat(),
                checkpoint_available_from=checkpoint.available_from.isoformat(),
                provenance_reference=checkpoint.provenance_reference,
                oos_from=oos_from.isoformat(), oos_through=oos_through.isoformat(),
                context=context, horizon=horizon, origins=len(origins),
                by_lead=by_lead, rows=rows, trade_evidence=False)
