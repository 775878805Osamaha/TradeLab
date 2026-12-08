#!/usr/bin/env python3
"""Audit two CLOSED OHLC exports without fetching prices or filling gaps."""
import argparse
import csv
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
import json
import re
import sys

EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
FIELDS = ("open", "high", "low", "close")
MAX_ROWS = 100_000


def stamp(raw, unit):
    value = raw.strip()
    if unit in ("s", "ms"):
        if not re.fullmatch(r"[0-9]{1,15}", value):
            raise ValueError("expected integer Unix timestamp")
        result = int(value) * (1000 if unit == "s" else 1)
    else:
        date = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if date.tzinfo is None or date.microsecond % 1000:
            raise ValueError("timestamp must have an explicit offset and millisecond precision")
        delta = date.astimezone(timezone.utc) - EPOCH
        result = (delta.days * 86400 + delta.seconds) * 1000 + delta.microseconds // 1000
    if not 0 < result < 253402300800000:
        raise ValueError("timestamp out of range")
    return result


def read_bars(file, unit, feed, symbol, interval):
    reader = csv.DictReader(file)
    names = reader.fieldnames or []
    columns = {key.strip().lower().lstrip("\ufeff"): key for key in names}
    if len(columns) != len(names):
        raise ValueError("ambiguous CSV column names")
    times = [key for key in ("utc", "time", "timestamp") if key in columns]
    if len(times) != 1 or not all(k in columns for k in FIELDS):
        raise ValueError("expected one UTC/time/timestamp column plus Open, High, Low and Close")
    bars = {}
    previous = None
    for i, row in enumerate(reader, start=2):
        if row.get(None) or i > MAX_ROWS + 1:
            raise ValueError("unexpected CSV columns or row limit exceeded")
        try:
            def value(k):
                return row[columns[k]].strip()

            for col, expected in (("feed", feed), ("symbol", symbol), ("interval", interval)):
                if col in columns and value(col) != expected:
                    raise ValueError(f"{col} does not match declared series")
            if "price kind" in columns and value("price kind").upper() != "OHLC":
                raise ValueError("only raw time-based OHLC exports are comparable")
            if "isopen" in columns and value("isopen").lower() not in ("false", "0", "no"):
                raise ValueError("forming candle found")
            at = stamp(value(times[0]), unit)
            if previous is not None and at <= previous:
                raise ValueError("timestamps must be strictly increasing and unique")
            prices = tuple(Decimal(value(k)) for k in FIELDS)
            if not all(p.is_finite() and p > 0 for p in prices):
                raise ValueError("invalid OHLC numeric value")
            o, h, l, c = prices
            if not l <= min(o, c) <= max(o, c) <= h:
                raise ValueError("invalid OHLC ordering")
            bars[at] = prices
            previous = at
        except (AttributeError, TypeError, ValueError, OverflowError, InvalidOperation) as error:
            raise ValueError(f"line {i}: {error}") from error
    if not bars:
        raise ValueError("empty OHLC export")
    return bars


def compare(actual, reference, start, end, tolerance, *, continuous_step_ms=None):
    keys = sorted(t for t in actual.keys() | reference.keys() if start <= t <= end)
    if continuous_step_ms is not None:
        if (continuous_step_ms <= 0 or end < start or start % 60_000
                or (end - start) % continuous_step_ms):
            raise ValueError("continuous window requires aligned candle-open bounds")
        if (end - start) // continuous_step_ms + 1 > MAX_ROWS:
            raise ValueError("continuous window exceeds candle limit")
        if any((key - start) % continuous_step_ms for key in keys):
            raise ValueError("off-grid candle in continuous window")
        keys = range(start, end + 1, continuous_step_ms)
    result = {"status": "match", "match_count": 0, "mismatch_count": 0,
              "first_difference": None, "tolerance": str(tolerance),
              "scope": "supplied_rows_only_not_proof_of_market_coverage"}
    if continuous_step_ms is not None:
        result["scope"] = "every_expected_open_in_declared_continuous_window"
        result["expected_count"] = len(keys)
        result["missing_in_both_count"] = 0
    if not keys:
        return {**result, "status": "no_overlap"}
    for key in keys:
        a, r = actual.get(key), reference.get(key)
        if a is None and r is None:
            result["missing_in_both_count"] += 1
            difference = {"kind": "missing_in_both"}
        elif a is None:
            difference = {"kind": "missing_in_actual"}
        elif r is None:
            difference = {"kind": "missing_in_reference"}
        else:
            fields = {f: {"actual": str(x), "reference": str(y), "delta": str(x-y)}
                      for f, x, y in zip(FIELDS, a, r) if abs(x-y) > tolerance}
            difference = {"kind": "ohlc_mismatch", "fields": fields} if fields else None
        if difference:
            result["mismatch_count"] += 1
            if result["first_difference"] is None:
                result["first_difference"] = {"utc_ms": key, **difference}
        else:
            result["match_count"] += 1
    if result["mismatch_count"]:
        result["status"] = "different"
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    for side in ("actual", "reference"):
        parser.add_argument(f"--{side}", required=True)
        parser.add_argument(f"--{side}-feed", required=True,
                            help="full broker/data source identifier, not just XAUUSD")
        parser.add_argument(f"--{side}-unit", required=True, choices=("iso", "s", "ms"))
        parser.add_argument(f"--{side}-quote", required=True,
                            choices=("bid", "ask", "mid", "last"))
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--interval", required=True)
    parser.add_argument("--from-utc", required=True)
    parser.add_argument("--to-utc", required=True)
    parser.add_argument("--tolerance", default="0")
    parser.add_argument("--require-contiguous", action="store_true",
                        help="require every expected minute/hour candle open in a known continuous session window")
    args = parser.parse_args(argv)
    try:
        if (not args.actual_feed.strip() or args.actual_feed != args.reference_feed
                or args.actual_quote != args.reference_quote):
            raise ValueError("declared broker feed and quote side must match; differing feeds are not a parity test")
        if not re.fullmatch(r"[1-9][0-9]*(m|h|D|W|M)", args.interval):
            raise ValueError("declare a time-based interval such as 3m, not Range")
        start, end = stamp(args.from_utc, "iso"), stamp(args.to_utc, "iso")
        tolerance = Decimal(args.tolerance)
        if start > end or not tolerance.is_finite() or tolerance < 0:
            raise ValueError("invalid comparison bounds or tolerance")
        with open(args.actual, encoding="utf-8-sig", newline="") as fa:
            actual = read_bars(fa, args.actual_unit, args.actual_feed, args.symbol, args.interval)
        with open(args.reference, encoding="utf-8-sig", newline="") as fr:
            reference = read_bars(fr, args.reference_unit, args.reference_feed, args.symbol, args.interval)
        continuous_step = None
        if args.require_contiguous:
            match = re.fullmatch(r"([1-9][0-9]{0,5})(m|h)", args.interval)
            if not match:
                raise ValueError("continuous check supports only minute and hour intervals")
            continuous_step = int(match[1]) * (60_000 if match[2] == "m" else 3_600_000)
        report = compare(actual, reference, start, end, tolerance,
                         continuous_step_ms=continuous_step)
        report.update({"feed": args.actual_feed, "quote": args.actual_quote,
                       "symbol": args.symbol, "interval": args.interval,
                       "from_utc_ms": start, "to_utc_ms": end,
                       "feed_identity": "operator_declared_not_verified_by_tool"})
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return 0 if report["status"] == "match" else 1
    except (OSError, ValueError, InvalidOperation, OverflowError) as error:
        print(json.dumps({"status": "invalid_inputs", "reason": str(error)},
                         ensure_ascii=False), file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
