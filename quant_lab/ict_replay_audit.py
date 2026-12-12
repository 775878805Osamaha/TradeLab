"""Audit two native TradingView captures; never certify TradeLab or live parity."""
from __future__ import annotations

import argparse
from collections import Counter
import csv
from datetime import datetime, timedelta
from decimal import Decimal
from hashlib import sha256
import io
import json
import re

from engine_compare import MAX_JSON_BYTES, TraceError, _decimal, _utc
from ict_pine_logs_import import MINUTES, PROTOCOL, _epoch, _read
from ict_pine_parity import PINS

AUX = "OMXICTX1"
AUX_FEATURES = {"EARLY_CISD", "C2_INVALIDATION", "C4_INVALIDATION",
                "TARGET_1", "TARGET_2", "TARGET_3"}


def _events(payload, features, closed, n):
    result = []
    for item in payload.split(";") if payload else ():
        fields = item.split(",")
        if len(fields) != 5:
            raise TraceError(f"invalid event tuple at record {n}")
        feature, side, epoch, lo, hi = fields
        anchor = _epoch(epoch)
        low, high = (_decimal(value, "event bound", positive=True) for value in (lo, hi))
        # _decimal returns a canonical string. Compare bounds numerically.
        if (feature not in features or side not in {"bullish", "bearish"}
                or anchor > closed or Decimal(low) > Decimal(high)):
            raise TraceError(f"invalid event scope, anchor, or price bounds at record {n}")
        result.append((feature, side, closed, anchor, low, high))
    return result


def _capture(raw, model, symbol, frame, grid):
    if len(raw) > MAX_JSON_BYTES:
        raise TraceError("input exceeds size limit")
    stream = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    if next(stream, None) != ["Date", "Message"]:
        raise TraceError("expected TradingView Pine Logs Date,Message CSV")
    required = (PROTOCOL, AUX) if model == "fractal" else (PROTOCOL,)
    records = {channel: {} for channel in required}
    counts = Counter()
    first_loaded = None
    row_count = 0
    for n, row in enumerate(stream, 2):
        row_count += 1
        if len(row) != 2:
            raise TraceError(f"invalid CSV record {n}")
        parts = row[1].split("|")
        channel = parts[0]
        if (channel not in records or parts[1:4] != [model, symbol, frame]
                or len(parts) != (9 if channel == AUX else 7)):
            raise TraceError(f"invalid protocol or scope at record {n}")
        opened, closed = map(_epoch, parts[4:6])
        date = row[0][:-6] + "Z" if row[0].endswith("-00:00") else row[0]
        if _utc(date, "log envelope") != opened or grid.get(opened) != closed:
            raise TraceError(f"invalid open, close, or log envelope at record {n}")
        if opened in records[channel]:
            raise TraceError(f"duplicate {channel} record at {opened}")
        if channel == AUX:
            loaded = _epoch(parts[6])
            if loaded > next(iter(grid)) or (first_loaded is not None and loaded != first_loaded):
                raise TraceError(f"invalid or changing first-loaded candle at record {n}")
            first_loaded = loaded
            if parts[7] != "0":
                raise TraceError(f"nonzero or invalid Fractal capture errors at {opened}: {parts[7]!r}")
        events = _events(parts[-1], AUX_FEATURES if channel == AUX else PINS[model][2], closed, n)
        counts.update(event[0] for event in events)
        records[channel][opened] = events
    for channel, rows in records.items():
        if len(rows) != len(grid):
            first_missing = next(opened for opened in grid if opened not in rows)
            raise TraceError(f"missing {channel} records: got {len(rows)}, expected {len(grid)}; first {first_missing}")
    coverage = dict.fromkeys(PINS[model][2], 0)
    if model == "fractal":
        coverage.update(dict.fromkeys(sorted(AUX_FEATURES), 0))
    coverage.update(counts)
    return records, {"sha256": sha256(raw).hexdigest(), "rows": row_count,
                     "first_loaded_utc": first_loaded, "coverage": coverage,
                     "capture_errors": 0 if model == "fractal" else None,
                     "no_event_candles": sum(not any(rows[opened] for rows in records.values())
                                             for opened in grid)}


def audit(first, repeat, *, model, symbol, frame, start, end):
    if model not in PINS or frame not in MINUTES or not re.fullmatch(r"BINANCE:[A-Z0-9]{2,30}USDT", symbol):
        raise TraceError("unsupported model, symbol, or timeframe")
    begin = datetime.fromisoformat(_utc(start, "start"))
    stop = datetime.fromisoformat(_utc(end, "exclusive end"))
    step = timedelta(minutes=MINUTES[frame])
    epoch = datetime.fromisoformat("1970-01-01T00:00:00+00:00")
    count = (stop - begin) // step
    if not 0 < count <= 10000 or (begin - epoch) % step or (stop - epoch) % step:
        raise TraceError("expected a nonempty aligned UTC grid of at most 10000 candles")

    def z(instant):
        return instant.isoformat(timespec="microseconds").replace("+00:00", "Z")

    grid = {z(begin + i * step): z(begin + (i + 1) * step) for i in range(count)}
    left, first_stats = _capture(first, model, symbol, frame, grid)
    right, repeat_stats = _capture(repeat, model, symbol, frame, grid)
    first_difference = None
    changed = order_only = 0
    for bar, close in grid.items():
        diffs = {}
        same_multisets_different_order = False
        for channel in left:
            a, b = left[channel][bar], right[channel][bar]
            if a == b:
                continue
            am, bm = Counter(a), Counter(b)
            if am != bm:
                diffs[channel] = {"first_only": sorted((am - bm).elements()),
                                  "repeat_only": sorted((bm - am).elements())}
            else:
                same_multisets_different_order = True
        if diffs:
            changed += 1
            if first_difference is None:
                first_difference = {"open": bar, "close": close, "channels": diffs}
        elif same_multisets_different_order:
            order_only += 1
    return {"status": "different" if changed else "scoped_native_agreement",
            "model": model, "symbol": symbol, "frame": frame,
            "start_utc": z(begin), "end_utc_exclusive": z(stop), "candles": count,
            "changed_candles": changed, "order_only_candles": order_only,
            "first_difference": first_difference, "first": first_stats, "repeat": repeat_stats,
            "tradelab_parity_verified": False, "live_no_repaint_verified": False}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", choices=sorted(PINS))
    parser.add_argument("first")
    parser.add_argument("repeat")
    parser.add_argument("--symbol", default="BINANCE:BTCUSDT")
    parser.add_argument("--frame", default="5m")
    parser.add_argument("--start", required=True)
    parser.add_argument("--end", required=True)
    args = parser.parse_args(argv)
    try:
        result = audit(_read(args.first), _read(args.repeat), model=args.model, symbol=args.symbol,
                       frame=args.frame, start=args.start, end=args.end)
    except (ValueError, OSError, csv.Error) as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2))
    return int(result["status"] == "different")


if __name__ == "__main__":
    raise SystemExit(main())
