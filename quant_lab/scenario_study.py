"""Offline forward labels. These functions never participate in feature calculation."""

import argparse
from collections import Counter
import json
from pathlib import Path
from statistics import mean

from smart_scenarios import scan
from scenario_history import aggregate, ahv10, dataset, read_days


def resolve(plan, future, horizon=12):
    """Trigger at close, observe from NEXT candle. No guessed intrabar order."""
    direction = 1 if plan["side"] == "long" else -1
    triggered = None
    first = False
    for i, bar in enumerate(future[:horizon], 1):
        if triggered is None:
            if direction * (bar.close - plan["invalidation"]) <= 0:
                return "invalid"
            if direction * (bar.close - plan["trigger"]) > 0:
                if direction * (bar.close - plan["targets"][0]) >= 0:
                    return "missed"
                triggered = i
            continue
        best, worst = (bar.high, bar.low) if direction == 1 else (bar.low, bar.high)
        stop = direction * (worst - plan["stop"]) <= 0
        t1, t2 = [direction * (best - x) >= 0 for x in plan["targets"]]
        if stop and (t2 or t1 and not first):
            return "ambiguous"
        if stop:
            return "target1_then_stop" if first else "stop"
        if t2:
            return "target2"
        first |= t1
    if len(future) < horizon:
        return "pending"
    return "target1" if first else "expired" if triggered is None else "timeout"


def filters(row, close, sign):
    direction = "up" if sign == 1 else "down"
    flags = dict(
        agreement=row["agreement"] == "aligned" and row["trend"] == direction,
        chan=row["chan"]["segment"] == direction,
        avwap=row["avwap"] is not None and sign * (close - row["avwap"]) > 0,
        rvol=row["rvol"] is not None and row["rvol"] >= 1.2,
        trend=row["regime"] == "trend",
        flow=row["buy_share"] is not None and sign * (row["buy_share"] - 0.5) > 0,
        scenario=row["breakout"] == sign,
    )
    return dict(original=True, **flags, combined=all(flags.values()))


def score(bars, entries, horizon, cost_bps):
    accepted, last, pending = [], -1, 0
    for i, sign in entries:
        if i < last:
            continue
        if i + horizon >= len(bars):
            pending += 1
            continue
        last = i + horizon
        accepted.append(sign * (bars[last].close / bars[i + 1].open - 1) * 10000)
    equity = peak = drawdown = 0.0
    for gross in accepted:
        equity += gross - cost_bps
        peak = max(peak, equity)
        drawdown = max(drawdown, peak - equity)
    return dict(
        candidates=len(entries),
        pending=pending,
        n=len(accepted),
        hits=sum(x > 0 for x in accepted),
        mean_net_bps=round(mean(accepted) - cost_bps, 3) if accepted else None,
        max_additive_drawdown_bps=round(drawdown, 3) if accepted else None,
    )


def paired_exits(rows, bars, fills, cost_bps):
    """Same observed AHV10 exits for each subset, never synthesize new orders."""
    active = None
    groups = {}
    for i, action, side, price, qty in fills:
        if qty != "1" or side not in ("buy", "sell"):
            raise ValueError("unexpected fill shape")
        if action == "entry":
            if active is not None:
                raise ValueError("overlapping baseline")
            sign = 1 if side == "buy" else -1
            active = (float(price), sign, filters(rows[i], bars[i].close, sign))
        else:
            if not active or action not in ("exit_stop", "exit_limit"):
                raise ValueError("unexpected exit")
            entry, sign, flags = active
            if (side == "buy") == (sign == 1):
                raise ValueError("exit direction")
            net = 10000 * sign * (float(price) / entry - 1) - cost_bps
            for name, take in flags.items():
                values = groups.setdefault(name, [])
                if take:
                    values.append(net)
            active = None
    return dict(
        open_excluded=int(active is not None),
        subsets={
            k: dict(
                n=len(v),
                positive_net=sum(x > 0 for x in v),
                mean_net_bps=round(mean(v), 3) if v else None,
            )
            for k, v in groups.items()
        },
    )


def structure_outcomes(data, rows):
    """Group overlapping reference plans by the segment visible at publication."""
    bars = data.bars
    if len(rows) != len(bars) or any(
        row is not None and row["as_of"] != b.close_time.isoformat()
        for row, b in zip(rows, bars)
    ):
        raise ValueError("misaligned scenarios")
    groups = {k: Counter() for k in ("aligned", "opposed", "unconfirmed")}
    totals = Counter()
    for i, row in enumerate(rows):
        if row is None:
            continue
        chan = row["chan"]
        segment = chan["segment"]
        if segment not in ("up", "down", None) or (
            chan["fractal"] and chan["fractal"]["confirmedAt"] > i
        ):
            raise ValueError("invalid Chan observation")
        for key, same in (("long", "up"), ("short", "down")):
            if not row[key]:
                continue
            category = "unconfirmed" if segment is None else "aligned" if segment == same else "opposed"
            label = resolve(row[key], bars[i + 1 : i + 13])
            totals[label] += 1
            groups[category][label] += 1
    return dict(
        scenario_outcomes=totals,
        by_confirmed_segment=groups,
        anchors=Counter(r["anchor_kind"] for r in rows if r and r["breakout"]),
    )


def compare(data, rows, fills, cost_bps=10):
    bars = data.bars
    outcomes = structure_outcomes(data, rows)
    signals = [
        (i, 1 if side == "buy" else -1) for i, action, side, *_ in fills if action == "entry"
    ]
    groups = {}
    for i, sign in signals:
        if rows[i] is None:
            continue
        for key, keep in filters(rows[i], bars[i].close, sign).items():
            pool = groups.setdefault(key, [])
            if keep:
                pool.append((i, sign))
    return dict(
        scope="research_only",
        bars=len(bars),
        ahv10_entries=len(signals),
        paired_exits=paired_exits(rows, bars, fills, cost_bps),
        **outcomes,
        cost_bps=cost_bps,
        horizons={
            h: score(bars, groups.get("original", []), h, cost_bps) for h in (3, 5, 10, 12, 20)
        },
        filters_12={k: score(bars, v, 12, cost_bps) for k, v in groups.items()},
        last_day_12={
            k: score(bars, [(i, s) for i, s in v if i >= len(bars) - 480], 12, cost_bps)
            for k, v in groups.items()
        },
    )


def study(folder, dates, source):
    chart, _ = read_days(folder, "BTCUSDT", 3, dates)
    minutes, buys = read_days(folder, "BTCUSDT", 1, dates)
    data = dataset(chart, "3m")
    rows = scan(
        data,
        dataset(aggregate(chart, 5), "15m"),
        as_of=data.bars[-1].close_time,
        minutes=dataset(minutes, "1m"),
        buys=buys,
    )
    return data, rows, ahv10(folder, dates, source)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archives", type=Path)
    parser.add_argument("private_source", type=Path)
    args = parser.parse_args()
    dates = ["2025-12-01", "2025-12-02", "2025-12-03"]
    data, rows, fills = study(args.archives, dates, args.private_source.read_bytes())
    prefix, snapshots, earlier = study(args.archives, dates[:2], args.private_source.read_bytes())
    if (
        rows[: len(snapshots)] != snapshots
        or [x for x in fills if x[0] < len(snapshots)] != earlier
    ):
        raise ValueError("prefix changed")
    print(json.dumps(compare(data, rows, fills), indent=2, allow_nan=False))
