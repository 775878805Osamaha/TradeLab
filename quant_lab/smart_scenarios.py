"""Research only. One snapshot per exclusive close. No order or network adapter."""

import json
from dataclasses import replace
from datetime import timedelta
from math import isfinite
from pathlib import Path
from subprocess import run

from closed_intelligence import confluence
from market_data import FRAMES
from pine_ta_stage12 import TAStage12Call
from pine_ta_statistics import TAStatisticsCall


def validate(data):
    step = FRAMES[data.receipt["timeframe"]]
    end = None
    for b in data.bars:
        if (
            b.time.utcoffset() is None
            or b.close_time.utcoffset() is None
            or b.time.timestamp() % step
            or b.close_time - b.time != timedelta(seconds=step)
            or end is not None
            and b.time != end
            or not all(map(isfinite, (b.open, b.close, b.high, b.low, b.volume)))
            or not 0 < b.low <= min(b.open, b.close) <= max(b.open, b.close) <= b.high
            or b.volume < 0
        ):
            raise ValueError("invalid closed grid")
        end = b.close_time


def structure(bars, *, audit=False):
    payload = [[b.time.timestamp(), b.open, b.high, b.low, b.close, b.volume] for b in bars]
    command = ["node", str(Path(__file__).with_name("chan") / "prefix.mjs")]
    if audit:
        if len(payload) > 2048:
            raise ValueError("full-prefix audit limited to 2048 bars")
        command.append("--audit")
    r = run(
        command,
        input=json.dumps(payload, allow_nan=False),
        text=True,
        capture_output=True,
        check=True,
        timeout=120,
    )
    return [json.loads(x) for x in r.stdout.splitlines()]


def relative_volume(history, current, slot=None):
    # For session markets pass a calendar callback returning (trading_date, slot, duration).
    prior = []
    dates = set()
    if slot:
        day, key, duration = slot(current)
    for b in reversed(history):
        if b.close_time > current.time:
            raise ValueError("nonpast volume")
        if slot:
            date, k, length = slot(b)
            if date >= day or date in dates or (key, duration) != (k, length):
                continue
            dates.add(date)
        prior.append(b.volume)
        if len(prior) == 20:
            break
    if len(prior) < (5 if slot else 20) or min(prior) <= 0 or current.volume <= 0:
        return None
    return current.volume * len(prior) / sum(prior)


def plan(side, level, atr, opposite):
    sign = 1 if side == "long" else -1
    # Reference geometry only. Activation requires a subsequent close beyond the edge.
    trigger = level + sign * 0.1 * atr
    stop = level - sign * 0.9 * atr
    targets = (trigger + sign * 1.5 * atr, trigger + sign * 2.5 * atr)
    if min(stop, trigger, *targets) <= 0 or atr <= 0:
        return None
    return dict(
        side=side,
        zone=sorted([level, trigger]),
        trigger=trigger,
        invalidation=opposite - sign * 0.5 * atr,
        stop=stop,
        targets=targets,
        reward_risk=(1.5, 2.5),
        rule="close_above" if sign == 1 else "close_below",
    )


def scan(data, higher, *, as_of, minutes=None, buys=None, audit=False):
    def admitted(ds):
        visible = replace(ds, bars=tuple(x for x in ds.bars if x.close_time <= as_of))
        validate(visible)
        return visible

    if as_of.utcoffset() is None:
        raise ValueError("offset required")
    data, higher = admitted(data), admitted(higher)
    if any(data.receipt[k] != higher.receipt[k] for k in ("symbol", "provider", "price_basis")):
        raise ValueError("mixed markets")
    bars = data.bars
    if (data.receipt["timeframe"], higher.receipt["timeframe"]) != ("3m", "15m"):
        raise ValueError("study requires 3m and 15m")
    if minutes is not None:
        minutes = admitted(minutes)
        if (
            minutes.receipt["timeframe"] != "1m"
            or buys is None
            or any(
                minutes.receipt[k] != data.receipt[k] for k in ("symbol", "provider", "price_basis")
            )
            or len(minutes.bars) < 3 * len(bars)
            or len(buys) < 3 * len(bars)
        ):
            raise ValueError("minute provenance or coverage")
    dmi, avwap = TAStatisticsCall("dmi"), TAStage12Call("vwap")
    result, volatility = [], []
    j = 0
    anchor = prev = None
    for i, (b, chan) in enumerate(zip(bars, structure(bars, audit=audit), strict=True)):
        while j < len(higher.bars) and higher.bars[j].close_time <= b.close_time:
            j += 1
        plus, minus, adx = dmi.update(b.high, b.low, b.close, 14, 14)
        if i < 28:
            result.append(None)
            prev = chan
            continue
        # Fixed trailing context is part of the model definition.
        evidence = confluence(
            [
                replace(data, bars=bars[max(0, i - 199) : i + 1]),
                replace(higher, bars=higher.bars[max(0, j - 200) : j]),
            ],
            as_of=b.close_time,
        )
        base, slow = (evidence["frames"][k] for k in ("3m", "15m"))
        atr = base["atr"]
        pct = 100 * atr / b.close
        rank = sum(x < pct for x in volatility) / len(volatility) if len(volatility) >= 60 else None
        volatility = (volatility + [pct])[-252:]
        state = (
            "volatile"
            if pct >= 5 or pct >= 2 and rank is not None and rank >= 0.95
            else (
                "unknown"
                if adx is None
                else "trend" if adx >= 25 else "range" if adx < 20 else "transition"
            )
        )
        center = prev["center"]
        use_center = center and center[0] <= bars[i - 1].close <= center[1]
        low, high = center if use_center else (base["support"], base["resistance"])
        side = (
            1
            if bars[i - 1].close <= high < b.close
            else -1 if bars[i - 1].close >= low > b.close else 0
        )
        if side:
            anchor = i
        if b.volume <= 0:
            anchor = None
        price = avwap.update((b.high + b.low + b.close) / 3, bool(side), b.volume)
        share = None
        if minutes is not None and anchor is not None and i - anchor < 12:
            start, end = anchor * 3, min((i + 1) * 3, anchor * 3 + 5)
            window = minutes.bars[start:end]
            if window[0].time != bars[anchor].time or any(
                not 0 <= buys[k] <= minutes.bars[k].volume for k in range(start, end)
            ):
                raise ValueError("bad taker data")
            total = sum(x.volume for x in window)
            share = sum(buys[start:end]) / total if total else None
        ratio = relative_volume(bars[max(0, i - 20) : i], b)
        status = (
            "insufficient"
            if slow["status"] != "closed" or ratio is None
            else (
                "conflict"
                if evidence["conflict"]
                else "aligned" if evidence["aligned"] and ratio >= 1.2 else "mixed"
            )
        )
        result.append(
            dict(
                as_of=b.close_time.isoformat(),
                chan=chan,
                regime=state,
                atr_pct=pct,
                percentile=rank,
                adx=adx,
                di=(plus, minus),
                rvol=ratio,
                breakout=side,
                anchor=anchor,
                anchor_kind=("center" if use_center else "range") if side else None,
                avwap=price if anchor is not None else None,
                buy_share=share,
                flow_minutes=end - start if share is not None else 0,
                agreement=status,
                trend=base["trend"],
                momentum=base["momentum"],
                higher=slow.get("trend"),
                higher_status=slow["status"],
                long=(
                    plan("long", base["resistance"], atr, base["support"])
                    if b.close <= base["resistance"]
                    else None
                ),
                short=(
                    plan("short", base["support"], atr, base["resistance"])
                    if b.close >= base["support"]
                    else None
                ),
            )
        )
        prev = chan
    return result
