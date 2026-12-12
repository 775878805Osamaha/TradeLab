"""Causal, independently specified ICT/SMC research hypotheses, not Pine ports."""
from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta
from hashlib import sha256
import json
import math
from pathlib import Path
import re

from market_data import Dataset, FRAMES, MarketBar, UTC, load_dataset


FEATURES = ("FVG", "SMT", "ORDER_BLOCK", "LIQUIDITY_SWEEP", "CISD")
MODEL = "ict_independent_research_v1"


@dataclass(frozen=True)
class Event:
    feature: str
    direction: str
    confirmed_at: datetime
    observation_index: int
    reference_index: int
    low: float
    high: float


@dataclass(frozen=True)
class Spec:
    pivot_radius: int = 2
    order_block_window: int = 12
    displacement_window: int = 5
    hold_bars: int = 8
    cost_bps: float = 15.

    def __post_init__(self):
        for value in (self.pivot_radius, self.order_block_window, self.displacement_window, self.hold_bars):
            if type(value) is not int or not 1 <= value <= 128:
                raise ValueError("research windows must be integers in [1, 128]")
        if (type(self.cost_bps) not in (int, float) or not math.isfinite(self.cost_bps)
                or not 0 <= self.cost_bps <= 100):
            raise ValueError("absolute modeled friction must be in [0, 100] bp per side")


def _aligned(asset: Dataset, benchmark: Dataset):
    a, b = asset.receipt, benchmark.receipt
    if any((x.get("schema"), x.get("provider"), x.get("scope", {}).get("market"),
            x.get("price_basis")) != ("tradelab.market-data.audit.v1", "binance", "spot", "last_trade")
           for x in (a, b)):
        raise ValueError("only audited Binance Spot last-trade candles are accepted")
    if (not all(isinstance(x.get("symbol"), str) and re.fullmatch(r"[A-Z0-9]{3,20}USDT", x["symbol"])
                for x in (a, b)) or a["symbol"] == b["symbol"]):
        raise ValueError("use distinct audited USDT assets")
    frame = a.get("timeframe")
    if frame not in FRAMES or b.get("timeframe") != frame:
        raise ValueError("asset and benchmark timeframe must match")
    for receipt, rows in ((a, asset.bars), (b, benchmark.bars)):
        if not all(isinstance(receipt.get(key), str) and re.fullmatch(r"[a-f0-9]{64}", receipt[key])
                   for key in ("sha256", "manifest_sha256")):
            raise ValueError("dataset hashes are required")
        try:
            cutoff = datetime.fromisoformat(receipt["extracted_at"].replace("Z", "+00:00"))
        except (KeyError, AttributeError, ValueError) as exc:
            raise ValueError("audited cutoff is required") from exc
        if cutoff.utcoffset() is None or not rows or receipt.get("bar_count") != len(rows):
            raise ValueError("audited row count and UTC cutoff are required")
        previous = None
        for row in rows:
            if (row.time.utcoffset() != timedelta(0) or row.close_time.utcoffset() != timedelta(0)
                    or row.close_time - row.time != timedelta(seconds=FRAMES[frame])
                    or row.close_time > cutoff or (previous is not None and row.time != previous)):
                raise ValueError("future, gap, duplicate, or invalid UTC candle")
            prices = (row.open, row.high, row.low, row.close, row.volume)
            if (not all(map(math.isfinite, prices)) or min(prices[:4]) <= 0 or row.volume < 0
                    or row.low > min(row.open, row.close) or row.high < max(row.open, row.close)):
                raise ValueError("invalid bar values")
            previous = row.close_time
    if len(asset.bars) != len(benchmark.bars) or any(
            (x.time, x.close_time) != (y.time, y.close_time)
            for x, y in zip(asset.bars, benchmark.bars)):
        raise ValueError("closed-bar timestamp grids must be identical; never forward fill")
    return asset.bars, benchmark.bars


def _scan(asset: tuple[MarketBar, ...], benchmark: tuple[MarketBar, ...], spec: Spec):
    pivots: dict[str, int] = {}
    ref_pivots: dict[str, int] = {}
    used = set()
    breached: set[tuple[str,str,int]] = set()
    events = []
    n = spec.pivot_radius
    previous_run_index = run_index = 0
    previous_run_color = run_color = 0
    for i, (bar, ref) in enumerate(zip(asset, benchmark)):
        def emit(feature, direction, at, lo, hi, discriminator=None):
            key = (feature, direction, discriminator if discriminator is not None else i)
            if key not in used:
                used.add(key)
                events.append(Event(feature, direction, bar.close_time, i, at, lo, hi))
        if i >= 2:
            left = asset[i-2]
            if bar.low > left.high:
                emit("FVG", "bullish", i-2, left.high, bar.low)
            if bar.high < left.low:
                emit("FVG", "bearish", i-2, bar.high, left.low)

        body_min = None
        if i >= spec.displacement_window:
            body_min = sum(abs(x.close-x.open) for x in asset[i-spec.displacement_window:i]) / spec.displacement_window
        for key, side in (("high", "bearish"), ("low", "bullish")):
            p = pivots.get(key)
            rp = ref_pivots.get(key)
            if p is None:
                if rp is not None:
                    extreme = getattr(benchmark[rp],key)
                    observed = getattr(ref,key)
                    if observed > extreme if key == "high" else observed < extreme:
                        breached.add(("benchmark",key,rp))
                continue
            level = getattr(asset[p], key)
            price = getattr(bar, key)
            beyond = price > level if key == "high" else price < level
            inside = bar.close < level if key == "high" else bar.close > level
            if beyond and inside:
                emit("LIQUIDITY_SWEEP", side, p, min(level, price), max(level, price), p)
            if rp is not None:
                rlevel = getattr(benchmark[rp], key)
                rprice = getattr(ref, key)
                rbeyond = rprice > rlevel if key == "high" else rprice < rlevel
                akey, bkey = ("asset",key,p), ("benchmark",key,rp)
                # A side's first observed breach is compared against its
                # peer still being unbreached in this confirmation epoch.
                if ((beyond and not rbeyond and akey not in breached and bkey not in breached)
                        or (rbeyond and not beyond and bkey not in breached and akey not in breached)):
                    emit("SMT", side, min(p, rp), min(level, price), max(level, price), (p, rp))
                if rbeyond:
                    breached.add(bkey)
            if beyond:
                breached.add(("asset",key,p))
            # Break in direction of displacement, using a swing confirmed
            # before this candle plus the last prior opposite candle.
            up = key == "high"
            if (i and body_min is not None and abs(bar.close-bar.open) > body_min
                    and ((bar.close > bar.open and asset[i-1].close <= level < bar.close)
                         if up else (bar.close < bar.open and bar.close < level <= asset[i-1].close))):
                for j in range(i-1, max(-1, i-spec.order_block_window-1), -1):
                    origin = asset[j]
                    if (origin.close < origin.open if up else origin.close > origin.open):
                        emit("ORDER_BLOCK", "bullish" if up else "bearish", j, origin.low, origin.high, (p,j))
                        break

        color = (bar.close > bar.open) - (bar.close < bar.open)
        if color and color != run_color:
            previous_run_index, previous_run_color = run_index, run_color
            run_index, run_color = i, color
        if i and color and previous_run_color == -color:
            trigger = asset[previous_run_index].open
            if ((asset[i-1].close <= trigger < bar.close) if color > 0
                    else (bar.close < trigger <= asset[i-1].close)):
                emit("CISD", "bullish" if color > 0 else "bearish", previous_run_index,
                     trigger, trigger, previous_run_index)

        # At i's close the center i-n is now confirmed by n bars to its
        # right. It only becomes a usable reference at the next decision.
        if i >= 2*n:
            center = i-n
            for series, store in ((asset, pivots), (benchmark, ref_pivots)):
                middle = series[center]
                neighbors = (*series[center-n:center], *series[center+1:i+1])
                if all(middle.high > x.high for x in neighbors):
                    store["high"] = center
                if all(middle.low < x.low for x in neighbors):
                    store["low"] = center
    return tuple(events)


def signals(asset: Dataset, benchmark: Dataset, *, spec=Spec()):
    """Immutable tuple of causal events, ordered by their confirmation candle."""
    return _scan(*_aligned(asset, benchmark), spec)


def _simulate(bars, events, feature, spec):
    """Fixed horizon single-unit long-only diagnostic, not the risk engine."""
    triggers = {e.observation_index for e in events if e.feature == feature and e.direction == "bullish"}
    cost_rate = spec.cost_bps/10000
    trades = []
    position = None
    for i, bar in enumerate(bars):
        if position is not None and i == position["due_exit_index"]:
            proceeds = bar.open*(1-cost_rate)
            trades.append({**position, "exit_at": bar.time,
                           "exit_open": bar.open, "net_return": proceeds/position["cash_cost"]-1})
            position = None
            # Conservative no reentry at the same opening auction.
            continue
        if position is None and i-1 in triggers:
            position = {"source_event_index": i-1, "entry_index": i,
                        "entry_at": bar.time, "entry_open": bar.open,
                        "cash_cost": bar.open*(1+cost_rate), "due_exit_index": i+spec.hold_bars}
    return {"eligible_direction":"bullish_only", "closed_count":len(trades),
            "closed_trades":trades, "open_at_cutoff":position,
            "unfilled_at_last_close": len(bars)-1 in triggers}


def report(asset: Dataset, benchmark: Dataset, *, spec=Spec()):
    bars, refs = _aligned(asset, benchmark)
    events = _scan(bars, refs, spec)
    counts = Counter(e.feature for e in events)
    return {"model":MODEL, "scope":"offline_diagnostic_not_cantolab_parity_or_strategy_approval",
            "asset":asset.receipt, "benchmark":benchmark.receipt,
            "settings":asdict(spec), "symbols":[asset.receipt["symbol"],benchmark.receipt["symbol"]],
            "window":{"first_open":bars[0].time,"last_close_exclusive":bars[-1].close_time,
                      "paired_bars":len(bars)},
            "event_counts":{key:counts[key] for key in FEATURES},
            "events":[asdict(e) for e in events],
            "diagnostics":{key:_simulate(bars,events,key,spec) for key in FEATURES},
            "validation_passed":False,"paper_connected":False,"live_trading":False}


def _encode(value):
    if isinstance(value, datetime):
        return value.astimezone(UTC).isoformat()
    raise TypeError(type(value).__name__)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("asset_csv","asset_manifest","benchmark_csv","benchmark_manifest"):
        p.add_argument(arg, type=Path)
    p.add_argument("--output",type=Path,required=True)
    args = p.parse_args()
    try:
        result = report(load_dataset(args.asset_csv,args.asset_manifest),
                        load_dataset(args.benchmark_csv,args.benchmark_manifest))
        content = json.dumps(result,default=_encode,allow_nan=False,indent=2)+"\n"
        with args.output.open("x",encoding="utf-8") as handle:
            handle.write(content)
        print(json.dumps({"event_counts":result["event_counts"],
                          "paired_bars":result["window"]["paired_bars"],
                          "output_sha256":sha256(content.encode()).hexdigest()}))
    except (OSError, ValueError) as exc:
        p.error(str(exc))


if __name__ == "__main__":
    main()
