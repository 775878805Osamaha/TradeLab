"""Exact native/local comparator for OMXHTF1 on historical Binance spot grids.

CSV inputs are separate, complete BTC 5m, ETH 5m and ETH 60m acquisitions;
native observations are never reused as market data. The runner intentionally
does not claim live or Native Replay equivalence on a closed OHLC archive.
"""
from collections import Counter
import csv
from decimal import Decimal
import hashlib
from pathlib import Path

from ict_htf_context_probe import QUERY, STEP, _read_native_csv, capture, compare
from ict_replay_developing import PriceBar, compare_sealed, developing
from pine_runtime import Bar, PineRuntime


HOUR = 3_600_000
MARKET_HEADER = ["open_ms", "close_ms", "open", "high", "low", "close", "volume"]
PINNED_PROBE = Path(__file__).with_name("ict_htf_context_probe.pine")
SUPPORTED_CONTEXT = ("BINANCE:BTCUSDT", "BINANCE:ETHUSDT")


def _validated(rows, duration, label):
    rows = tuple(rows)
    if (not rows or any(b.open_ms % duration or b.close_ms != b.open_ms + duration for b in rows)
            or any(a.close_ms != b.open_ms for a, b in zip(rows, rows[1:]))):
        raise ValueError(f"{label}: incomplete or unaligned feed")
    return rows


def _select(rows, start, end, interval, label):
    if end <= start or (end - start) % interval:
        raise ValueError(f"{label}: invalid window")
    selected = [r for r in rows if start <= r.open_ms < end]
    if [r.open_ms for r in selected] != list(range(start, end, interval)):
        raise ValueError(f"{label}: requested warm-up or observation window not covered")
    return selected


def _parse_market(path, duration):
    with Path(path).open(encoding="utf-8-sig", newline="") as handle:
        reader = csv.reader(handle, strict=True)
        if next(reader, None) != MARKET_HEADER:
            raise ValueError("invalid market data CSV header")
        candles = []
        for row in reader:
            if len(row) != len(MARKET_HEADER):
                raise ValueError("invalid market data CSV row")
            stamp = tuple(map(int, row[:2]))
            candles.append(PriceBar(*stamp, tuple(map(Decimal, row[2:6]))))
            volume = Decimal(row[6])
            if not volume.is_finite() or volume < 0:
                raise ValueError("invalid volume")
        return _validated(candles, duration, str(path))


def normalize_feed_receipt(rows):
    """Normalize (native log timestamp in ms, TL10FEED message) records.

    The feed observer must be a separate run that only exports market data.
    Returned timelines preserve the original decimal strings; callers may
    save them as three independent MARKET_HEADER CSVs.
    """
    outputs = [[], [], []]
    last = None
    for clock, message in rows:
        if not message.startswith("TL10FEED|"):
            continue
        parts = message.split("|")
        if (len(parts) != 4 or type(clock) is not int or clock % STEP
                or (last is not None and clock != last + STEP)):
            raise ValueError("incomplete or misaligned native feed envelope")
        last = clock
        for idx, payload in enumerate(parts[1:]):
            fields = payload.split(",")
            if len(fields) != 7:
                raise ValueError("native market tuple must include OHLCV and both timestamps")
            if idx == 2 and all(x.lower() in {"na", "nan"} for x in fields):
                if (clock + STEP) % HOUR == 0:
                    raise ValueError("sealed parent missing at hourly boundary")
                continue
            opened, closed = map(int, fields[:2])
            if idx == 2 and closed % HOUR:
                raise ValueError("only closed parents recorded at the hourly boundary")
            expected_width = HOUR if idx == 2 else STEP
            if closed != clock + STEP or closed - opened != expected_width:
                raise ValueError("market tuple disagrees with native envelope clock")
            checked = PriceBar(opened, closed, tuple(map(Decimal, fields[2:6])))
            volume = Decimal(fields[6])
            if checked.open_ms < 0 or not volume.is_finite() or volume < 0:
                raise ValueError("invalid native market tuple")
            outputs[idx].append(fields)
    if last is None or not outputs[2]:
        raise ValueError("no complete native market capture")
    return tuple(outputs)


def _bars(source):
    # The probe does not consume volume.
    return [Bar(b.open_ms, b.close_ms, *map(float, b.ohlc), 0.0) for b in source]


def compare_historical(native_messages, chart_bars, pair_bars, pair_hour_bars, *, start, end,
                       source=None, require_native_first_loaded=True):
    """Compare all confirmed tuples; trimmed warm-up is explicitly diagnostic."""
    chart, pair = SUPPORTED_CONTEXT
    native = capture(native_messages, mode="reload", chart=chart, pair=pair, start=start, end=end)
    if any(len(ticks) != 1 or not ticks[0].historical or ticks[0].realtime for ticks in native[1].values()):
        raise ValueError("not a confirmed historical reload receipt")
    chart_bars = _validated(chart_bars, STEP, chart)
    pair_bars = _validated(pair_bars, STEP, pair)
    pair_hour_bars = _validated(pair_hour_bars, HOUR, pair)

    first, _ = native
    local_first = first if require_native_first_loaded else max(first, chart_bars[0].open_ms)
    if local_first > start:
        raise ValueError("local history starts inside the observation window")
    chart_range = _select(chart_bars, local_first, end, STEP, "chart 5m")
    # Historical lookahead_on legitimately sees the sealed parent of the final
    # sample. Include its full independent child aggregate plus a prior parent
    # to make carry-forward and the explicit [1] tuple well-defined.
    hour_start = min(start // HOUR * HOUR - HOUR, local_first // HOUR * HOUR)
    strict_start = max(hour_start, pair_bars[0].open_ms, pair_hour_bars[0].open_ms)
    if strict_start % HOUR or strict_start > start // HOUR * HOUR - HOUR:
        raise ValueError("pair feed does not cover previous confirmed parent")
    if require_native_first_loaded and strict_start > local_first:
        raise ValueError("pair feed does not cover native first-loaded candle")
    hour_end = ((end + HOUR - 1) // HOUR) * HOUR
    pair_range = _select(pair_bars, strict_start, hour_end, STEP, "pair 5m")
    sealed = _select(pair_hour_bars, strict_start, hour_end, HOUR, "pair 60m")
    if compare_sealed(developing(pair_range, child_ms=STEP, parent_ms=HOUR), sealed, parent_ms=HOUR):
        raise ValueError("independent ETH 60m differs from aggregate ETH 5m")

    script = source if source is not None else PINNED_PROBE.read_text(encoding="utf-8")
    inputs = {}
    for line, text in enumerate(script.splitlines(), 1):
        for field, value in (("startTime", start), ("endTime", end)):
            if text.startswith(field + " = input.time("):
                inputs[f"{line}:{text.index('input.') + 1}"] = value
    if len(inputs) != 2:
        raise ValueError("unexpected HTF probe: window inputs not found")
    runtime = PineRuntime(script, inputs=inputs,
                          feeds={(pair, "5"): _bars(pair_range), (pair, "60"): _bars(sealed)},
                          allow_future=True, chart_symbol=chart, chart_timeframe="5",
                          exchange_timezone="UTC")
    logs = []
    for b in _bars(chart_range):
        logs.extend(runtime.step(b, mode="historical").logs)
    local = capture(logs, mode="reload", chart=chart, pair=pair, start=start, end=end)
    if local[0] != local_first:
        raise ValueError("local first-loaded marker differs from executed feed")
    result = compare(native, (first, local[1]))
    observed_na = Counter()
    for ticks in native[1].values():
        observed_na.update(name for name, value in zip(QUERY, ticks[-1].reads, strict=True) if value is None)
    result.update(source_sha256=hashlib.sha256(script.encode("utf-8")).hexdigest(),
                  request_tuples=len(QUERY) * result["bars"],
                  native_missing_counts=dict(observed_na),
                  native_first_loaded=first, local_first_loaded=local[0],
                  matched_warmup=first == local[0] and strict_start <= local_first,
                  run_mode="historical_reload", native_replay_verified=False,
                  realtime_verified=False)
    return result


def audit_historical_receipt(native_messages, *, start, end):
    """Audit only what one native export can show, without declaring parity.

    Checks the expected dense UTC timestamp/gap masks and intra-export ranges.
    Same-export child prices are useful controls, not independent market inputs.
    """
    chart, pair = SUPPORTED_CONTEXT
    first, grouped = capture(native_messages, mode="reload", chart=chart, pair=pair,
                             start=start, end=end)
    rows = {}
    for opened, revisions in grouped.items():
        if len(revisions) != 1 or not revisions[0].historical or revisions[0].realtime:
            raise ValueError("not a confirmed historical reload receipt")
        rows[opened] = revisions[-1].reads
    child_reads = {t: rr[-1] for t, rr in rows.items()}
    # Fast path for complete intra-export parent units. Do not manufacture
    # out-of-window highs/lows for boundary hours.
    full_hour = {}
    for parent in range(start // HOUR * HOUR, end, HOUR):
        children = [child_reads.get(t) for t in range(parent, parent + HOUR, STEP)]
        if all(c is not None and c[0] == t for c, t in
               zip(children, range(parent, parent + HOUR, STEP), strict=True)):
            full_hour[parent] = (parent, max(c[1] for c in children), min(c[2] for c in children))
    observed_fields = Counter()
    clock_mismatch = Counter()
    checked_ranges = Counter()
    range_mismatch = Counter()
    first_clock_error = first_range_error = None
    for opened, rr in rows.items():
        hour = opened // HOUR * HOUR
        released = opened + STEP == hour + HOUR
        latest_closed = hour if released else hour - HOUR
        expected_opens = (hour, latest_closed, hour if opened == hour else None,
                          hour if released else None, hour - HOUR, opened)
        for name, observed, expected in zip(QUERY, rr, expected_opens, strict=True):
            clock = None if observed is None else observed[0]
            if observed is not None:
                observed_fields[name] += 1
            if clock != expected:
                clock_mismatch[name] += 1
                if first_clock_error is None:
                    first_clock_error = (opened, name, expected, clock)
            if expected in full_hour and name != "source_child":
                checked_ranges[name] += 1
                if observed != full_hour[expected]:
                    range_mismatch[name] += 1
                    if first_range_error is None:
                        first_range_error = (opened, name, full_hour[expected], observed)
    return {"bars": len(rows), "first_loaded_ms": first, "complete_export_hours": len(full_hour),
            "tuples_present": dict(observed_fields), "clock_mismatches": dict(clock_mismatch),
            "first_clock_mismatch": first_clock_error, "range_checks": dict(checked_ranges),
            "range_mismatches": dict(range_mismatch), "first_range_mismatch": first_range_error,
            "checks_against": "dense UTC grid and same-export child ranges only",
            "tradelab_parity_verified": False, "native_replay_verified": False,
            "causality_established": False}


def main():
    import argparse
    from datetime import datetime
    from decimal import InvalidOperation
    import json

    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("native", type=Path)
    p.add_argument("btc_5m", type=Path)
    p.add_argument("eth_5m", type=Path)
    p.add_argument("eth_60m", type=Path)
    p.add_argument("--start", required=True)
    p.add_argument("--end", required=True)
    p.add_argument("--allow-trimmed-warmup", action="store_true",
                   help="Diagnostic only; never claims original history was replayed")
    args = p.parse_args()

    def epoch(text):
        value = datetime.fromisoformat(text.replace("Z", "+00:00"))
        if value.utcoffset() is None or value.microsecond:
            raise ValueError("expected explicit timezone and whole seconds")
        return int(value.timestamp()) * 1000

    try:
        result = compare_historical(
            _read_native_csv(args.native),
            _parse_market(args.btc_5m, STEP),
            _parse_market(args.eth_5m, STEP),
            _parse_market(args.eth_60m, HOUR),
            start=epoch(args.start), end=epoch(args.end),
            require_native_first_loaded=not args.allow_trimmed_warmup,
        )
        files = (args.native, args.btc_5m, args.eth_5m, args.eth_60m)
        result["evidence_sha256"] = [hashlib.sha256(f.read_bytes()).hexdigest() for f in files]
    except (ValueError, OSError, csv.Error, InvalidOperation) as exc:
        p.error(str(exc))
    print(json.dumps(result, default=str, indent=2))
    return int(bool(result["differences_by_query"]))


if __name__ == "__main__":
    raise SystemExit(main())
