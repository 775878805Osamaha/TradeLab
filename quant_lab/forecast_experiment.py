"""Matched-origin forecast evaluation; pure infrastructure, never orders or certifies OOS."""
from collections import Counter
from dataclasses import asdict, dataclass
from hashlib import sha256
import json
from math import log, exp, isfinite
from statistics import fmean, median

from quant_lab.forecast_distribution import _samples, _score
from quant_lab.kronos_grid_adapter import Candle, Freeze, COLS, _valid_values

REGIMES = ("up-low", "down-low", "sideways-low", "sideways-high")
SCOPE = "synthetic fixture; not market, holdout or trading evidence"


@dataclass(frozen=True)
class Fixture:
    regime: str
    origin: int
    bars: tuple[Candle, ...]


def _digest(obj):
    return sha256(json.dumps(obj, sort_keys=True, allow_nan=False,
                             separators=(",", ":")).encode()).hexdigest()


def _check(bar, stamp):
    if (type(bar) is not Candle or type(bar.close_at_ms) is not int
            or bar.close_at_ms != stamp
            or not _valid_values(tuple(getattr(bar, name) for name in COLS))):
        raise ValueError("invalid or noncontiguous OHLCVA")


def _baselines(prefix, horizon):
    close = tuple(bar.close for bar in prefix)
    ref = close[-1]
    ln = tuple(map(log, close))
    return {
        "persistence": (ref,),
        "drift": (ref * exp(horizon * (ln[-1] - ln[0]) / (len(ln) - 1)),),
        "moving_average_16": (fmean(close[-16:]),),
        "empirical_returns": _samples(ref * exp(b - a) for a, b in zip(ln, ln[horizon:])),
    }


def _scores(rows, coverage):
    scores = _score(rows, coverage, 5)
    def direction(value, ref):
        return (value > ref) - (value < ref)
    scores["directional_accuracy"] = fmean(
        direction(median(samples), ref) == direction(actual, ref)
        for actual, ref, samples in rows
    )
    return scores


def score_synthetic_forecasts(fixtures, freezes, sampler, *, horizons=(1, 4, 8, 12, 22),
                              coverage=.8, measure=None, close_only_diagnostic=False):
    """Matched contexts, one max-horizon draw per origin/seed, numbered paths.

    All contexts are suffixes of the same fixture up to its closed origin.
    The callback receives no target OHLCVA, only target timestamps.
    By default reject invalid sampled candles. The explicit close-only diagnostic
    can score valid close samples from malformed candles, but records every
    invalid step and never repairs or certifies the candle paths.
    Origin fixtures are caller-built artificial scenarios, not independent
    market observations. Timing results are kept outside deterministic hashes.
    """
    fixtures, freezes, horizons = tuple(fixtures), tuple(freezes), tuple(horizons)
    if (not horizons or any(type(h) is not int or not 1 <= h <= 22 for h in horizons)
            or horizons != tuple(sorted(set(horizons))) or not .0 < coverage < 1.
            or type(close_only_diagnostic) is not bool):
        raise ValueError("invalid horizon or coverage configuration")
    if not freezes or any(type(f) is not Freeze for f in freezes):
        raise ValueError("expected pinned contexts")
    fingerprints = [f.fingerprint() for f in freezes]
    contexts = tuple(f.context for f in freezes)
    max_h = max(horizons)
    if contexts != tuple(sorted(set(contexts))) or min(contexts) < max(16, max_h + 1):
        raise ValueError("context lengths must be unique, sorted and exceed max horizon")
    baseline_freeze = asdict(freezes[0])
    baseline_freeze.pop("context")
    if any({k: v for k, v in asdict(f).items() if k != "context"} != baseline_freeze
           for f in freezes):
        raise ValueError("context changes cannot modify seeds, model, or sampling")
    step = freezes[0].interval_ms
    seen = set()
    if not fixtures:
        raise ValueError("at least one fixture is required")
    for fixture in fixtures:
        if (type(fixture) is not Fixture or fixture.regime not in REGIMES
                or type(fixture.origin) is not int or fixture.origin in seen
                or type(fixture.bars) is not tuple or len(fixture.bars) != max(contexts) + max_h):
            raise ValueError("invalid or duplicate fixture")
        seen.add(fixture.origin)
        for i, bar in enumerate(fixture.bars, 1 - max(contexts)):
            _check(bar, fixture.origin + i * step)
    groups, receipts, latencies = {}, [], []
    valid_steps, invalid_steps, reasons, affected_paths = 0, 0, Counter(), 0
    for fixture in sorted(fixtures, key=lambda f: f.origin):
        stamps = tuple(fixture.origin + h * step for h in range(1, max_h + 1))
        train = fixture.bars[:max(contexts)]
        target = fixture.bars[max(contexts):]
        for f, fingerprint in zip(freezes, fingerprints):
            prefix, paths = train[-f.context:], []
            for seed in f.seeds:
                before = measure() if measure else None
                path = tuple(sampler(f.context, prefix, stamps, seed=seed,
                                     temperature=f.temperature, top_k=f.top_k, top_p=f.top_p))
                if measure:
                    latencies.append((measure() - before) * 1000)
                if len(path) != max_h:
                    raise ValueError("incomplete forecast path")
                invalid_path = False
                for bar, stamp in zip(path, stamps):
                    try:
                        _check(bar, stamp)
                    except ValueError:
                        if (not close_only_diagnostic or type(bar) is not Candle
                                or type(bar.close_at_ms) is not int or bar.close_at_ms != stamp
                                or any(type(getattr(bar, k)) not in (int, float)
                                       or not isfinite(getattr(bar, k)) for k in COLS)
                                or bar.close <= 0):
                            raise
                        invalid_steps += 1
                        invalid_path = True
                        if bar.low > min(bar.open, bar.close):
                            reasons["low_above_body"] += 1
                        if bar.high < max(bar.open, bar.close):
                            reasons["high_below_body"] += 1
                        if bar.low <= 0:
                            reasons["nonpositive_low"] += 1
                        if bar.volume < 0 or bar.amount < 0:
                            reasons["negative_volume_or_amount"] += 1
                    else:
                        valid_steps += 1
                affected_paths += int(invalid_path)
                paths.append(path)
            receipts.append(dict(origin=fixture.origin, regime=fixture.regime, context=f.context,
                                 freeze_sha256=fingerprint,
                                 paths_sha256=_digest([[asdict(b) for b in p] for p in paths])))
            for h in horizons:
                ensembles = _baselines(prefix, h)
                ensembles["model"] = _samples(p[h-1].close for p in paths)
                ref, actual = prefix[-1].close, target[h-1].close
                for regime in ("all", fixture.regime):
                    group = groups.setdefault((f.context, h, regime), {})
                    for name, samples in ensembles.items():
                        group.setdefault(name, []).append((actual, ref, samples))
    cells = [dict(context=c, horizon=h, regime=r,
                  scores={name: _scores(rows, coverage) for name, rows in cell.items()})
             for (c, h, r), cell in sorted(groups.items())]
    recipe = dict(horizons=horizons, coverage=coverage, freezes=fingerprints,
                  close_only_diagnostic=close_only_diagnostic,
                  fixtures={f.origin: dict(regime=f.regime, bars_sha256=_digest(
                      [asdict(b) for b in f.bars])) for f in fixtures})
    result = dict(scope=SCOPE, holdout_opened=False, trade_evidence=False,
                  origins=len(fixtures), sampling_calls=len(receipts) * len(freezes[0].seeds),
                  recipe=recipe, receipts=receipts, cells=cells,
                  ohlcva_validation=dict(valid_steps=valid_steps, invalid_steps=invalid_steps,
                                         invalid_paths=affected_paths, reasons=dict(reasons)))
    result["sha256"] = _digest(result)
    return result, latencies
