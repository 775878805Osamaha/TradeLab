"""Offline empirical forecast scoring by predeclared, origin-only regimes."""
from dataclasses import dataclass
import math
from statistics import fmean, pstdev

from quant_lab.forecast_distribution import _finite, _samples, _score


@dataclass(frozen=True)
class OriginForecast:
    origin: int
    target: int
    horizon: int
    # Caller supplies actual closed history and no modeled or future points.
    closed: tuple[tuple[int, float], ...]
    actual: float
    samples: tuple[float, ...]


def _positive(value):
    value = _finite(value)
    if value <= 0:
        raise ValueError("expected a strictly positive price")
    return value


def _scaled(reference, log_change):
    try:
        return _positive(reference * math.exp(log_change))
    except OverflowError as exc:
        raise ValueError("forecast exceeds numeric range") from exc


def _history(case):
    if any(type(value) is not int for value in (case.origin, case.target, case.horizon)):
        raise ValueError("origin, target and horizon must be integers")
    if not case.origin < case.target or case.horizon <= 0:
        raise ValueError("invalid target")
    closed = tuple(case.closed)
    if len(closed) <= max(2, case.horizon):
        raise ValueError("context must contain enough closed levels for the baseline")
    times, levels = zip(*closed)
    if (any(type(time) is not int for time in times) or times[-1] != case.origin
            or any(a >= b for a, b in zip(times, times[1:]))):
        raise ValueError("context must end at origin with strictly increasing coordinates")
    return tuple(map(_positive, levels))


def _prepare(case, *, trend_bps, volatility_bps, ma_window):
    levels = _history(case)
    if len(levels) < ma_window:
        raise ValueError("moving average window exceeds context")
    log = tuple(map(math.log, levels))
    changes = tuple(b - a for a, b in zip(log, log[1:]))
    trend = fmean(changes) * 10000
    volatility = pstdev(changes) * 10000
    direction = "up" if trend > trend_bps else "down" if trend < -trend_bps else "sideways"
    regime = "high_vol" if volatility >= volatility_bps else "low_vol"
    last = levels[-1]
    point = _positive(case.actual)
    return (len(levels), case.horizon, direction, regime), point, last, {
        "model": _samples(map(_positive, case.samples)),
        "persistence": (last,),
        "drift": (_scaled(last, fmean(changes) * case.horizon),),
        "moving_average": (_positive(fmean(levels[-ma_window:])),),
        "empirical_returns": _samples(
            _scaled(last, b - a) for a, b in zip(log, log[case.horizon:])
        ),
    }


def evaluate_regime_ensembles(cases, *, source_label, trend_bps, volatility_bps,
                             ma_window, coverage=.8, bins=5):
    """Score matched ensembles and causal baselines, with context length as a dimension.

    Trend and volatility cutoffs are caller-pinned per-bar log-return bps.
    Do not tune them on target outcomes. Coordinates establish order, not
    whether the caller supplied true historical closes or equally spaced bars.
    Empirical returns overlap: these scores neither imply IID nor OOS status.
    """
    trend_bps, volatility_bps, coverage = map(_finite, (trend_bps, volatility_bps, coverage))
    if (not isinstance(source_label, str) or not source_label.strip()
            or trend_bps < 0 or volatility_bps <= 0
            or type(ma_window) is not int or ma_window < 2
            or not 0 < coverage < 1 or type(bins) is not int or not 1 <= bins <= 100):
        raise ValueError("invalid evaluation configuration")
    seen, targets, groups = set(), {}, {}
    origins = {}
    for case in cases:
        group, actual, last, ensembles = _prepare(
            case, trend_bps=trend_bps, volatility_bps=volatility_bps, ma_window=ma_window
        )
        key = (case.origin, case.horizon, group[0])
        if key in seen:
            raise ValueError("duplicate origin, horizon and context size")
        seen.add(key)
        target = (case.target, actual)
        if targets.setdefault(key[:2], target) != target:
            raise ValueError("context variants disagree on matched target")
        if origins.setdefault(case.origin, last) != last:
            raise ValueError("context variants disagree on origin reference")
        for name, samples in ensembles.items():
            groups.setdefault(group, {}).setdefault(name, []).append((actual, last, samples))
    if not groups:
        raise ValueError("no evaluation cases")
    return {"source_label": source_label, "trend_cutoff_bps": trend_bps,
            "volatility_cutoff_bps": volatility_bps, "ma_window": ma_window,
            "coverage": coverage, "holdout_status": "not_verified_by_scorer", "trade_evidence": False,
            "cells": [{"context": key[0], "horizon": key[1], "trend": key[2], "volatility": key[3],
                       "scores": {name: _score(rows, coverage, bins)
                                  for name, rows in members.items()}}
                      for key, members in sorted(groups.items())]}
