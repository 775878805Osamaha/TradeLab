"""Closed-bar research using TradeLab MarketBar and existing indicator math.
Caller supplies admitted development bars only. No file, network or order APIs.
"""
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from math import isfinite, fsum

from indicator_reference import native_indicator
from market_data import FRAMES, BINANCE_FRAMES


@dataclass(frozen=True)
class FilterState:
    level: float
    variance: float
    noise: float
    innovation: float
    change: float
    count: int


def advance(previous, price, *, process=.01, observation=1., adapt=0.):
    """Random walk estimate. A residual only changes noise for the NEXT update."""
    if not all(type(x) in (float, int) and isfinite(x)
               for x in (price, process, observation, adapt)):
        raise ValueError("finite real inputs required")
    if min(price, process, observation) <= 0 or not 0 <= adapt < 1:
        raise ValueError("invalid observation or variance")
    if previous is None:
        return FilterState(price, observation, observation, 0., 0., 1)
    if not isinstance(previous, FilterState) or previous.count < 1 or not all(
            isfinite(x) and x > 0 for x in (previous.level, previous.variance, previous.noise)):
        raise ValueError("invalid checkpoint")
    predicted = previous.variance + process
    residual = price - previous.level
    gain = predicted / (predicted + previous.noise)
    change = gain * residual
    # Joseph form avoids subtracting nearly equal covariance terms.
    variance = (1 - gain)**2 * predicted + gain**2 * previous.noise
    candidate = min(100 * observation, max(.01 * observation, residual * residual - predicted))
    noise = (1 - adapt) * previous.noise + adapt * candidate
    level = previous.level + change
    if not all(isfinite(x) and x > 0 for x in (level, variance, noise)):
        raise ValueError("unstable filter")
    return FilterState(level, variance, noise, residual, change, previous.count + 1)


def _side(a, b):
    return "up" if a > b else "down" if a < b else "flat"


def confluence(datasets, *, as_of, period=14):
    """Replay-safe as-of report. No interpolation, annualization or confidence score."""
    if not isinstance(as_of, datetime) or as_of.utcoffset() is None:
        raise ValueError("offset required")
    if type(period) is not int or not 2 <= period <= 100000:
        raise ValueError("invalid period")
    rows, identity = {}, None
    for dataset in datasets:
        receipt = dataset.receipt
        provider, symbol, frame = (receipt[k] for k in ("provider", "symbol", "timeframe"))
        market = (provider, symbol, receipt["price_basis"])
        if provider not in ("binance", "ctrader") or frame not in FRAMES or (
                provider == "binance" and frame not in BINANCE_FRAMES):
            raise ValueError("unavailable frame")
        if identity is not None and market != identity or frame in rows:
            raise ValueError("mixed markets or duplicate timeframe")
        identity = market
        step = timedelta(seconds=FRAMES[frame])
        bars = []
        for bar in dataset.bars:
            if bar.close_time > as_of:
                break
            if bar.close_time - bar.time != step or bars and bars[-1].close_time != bar.time:
                raise ValueError("unconfirmed grid or gap")
            if not isfinite(bar.volume) or bar.volume < 0:
                raise ValueError("invalid volume")
            bars.append(bar)
        row = rows[frame] = dict(status="warmup", bars=len(bars),
            last_close=bars[-1].close_time.isoformat() if bars else None,
            provenance=receipt["provenance"])
        if bars and as_of - bars[-1].close_time >= step:
            row["status"] = "stale"
            continue
        if len(bars) < 2 * period + 1:
            continue
        ema, rsi, atr = [native_indicator(bars, name, period) for name in ("EMA","RSI","ATR")]
        last = bars[-1]
        prior = bars[-period-1:-1]
        floor, ceiling = min(b.low for b in prior), max(b.high for b in prior)
        mean_volume = fsum(b.volume for b in prior) / period
        baseline = fsum(x.value for x in atr[-period-1:-1]) / period
        state = None
        scale = (bars[0].close * .001) ** 2
        for bar in bars:
            state = advance(state, bar.close, process=scale*.05, observation=scale, adapt=.05)
        row.update(status="closed", trend=_side(last.close, ema[-1].value),
            momentum=_side(rsi[-1].value, 50) if ceiling > floor else "flat",
            volatility=_side(atr[-1].value, baseline), rsi=rsi[-1].value, atr=atr[-1].value,
            support=floor, resistance=ceiling,
            structure="breakout" if last.close > ceiling else "breakdown" if last.close < floor else "inside",
            relative_volume=last.volume/mean_volume if mean_volume else None,
            filtered_level=state.level, innovation=state.innovation, slope=state.change)
    if not rows:
        raise ValueError("no frames")
    eligible = [r for r in rows.values() if r["status"] == "closed"]
    directions = {r[key] for r in eligible for key in ("trend", "momentum")}
    return dict(as_of=as_of.astimezone(timezone.utc).isoformat(), market=identity, frames=rows,
                conflict={"up", "down"} <= directions,
                aligned=len(eligible) == len(rows) > 1 and directions in ({"up"}, {"down"}),
                scope="research_only")
