#!/usr/bin/env python3
"""Strict TradingView reference import/comparison. No rounding or simulated values."""
import argparse
import csv
import hashlib
import io
import json
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from pathlib import Path

OHLCV = ["open", "high", "low", "close", "volume"]
AH = "time open high low close volume haO haH haL haC trendDir trendAge armed zoneDir zoneTop zoneBottom stopLevel bullModel bearModel setupBull setupBear buy sell curStop targetLine position_size closedtrades".split()
BOOL = set("armed bullModel bearModel setupBull setupBear buy sell".split())
INT = set("time trendDir trendAge zoneDir closedtrades mode requestBar entryBar exitBar bar_index entry_time exit_time trade_number wins losses breakeven total_trades".split())
BROKER = {
    "ORDER": "mode requestBar time minTick requestedEntry requested".split(),
    "BAR": "bar_index time open high low close position_size closedtrades".split(),
    "EXIT": "mode requestBar entryBar exitBar requestedEntry requested entryPrice exitPrice size".split(),
}
LAYERS = {
    "source": OHLCV,
    "HA": ["haO", "haH", "haL", "haC"],
    "trend": ["trendDir", "trendAge"],
    "zone": ["armed", "zoneDir", "zoneTop", "zoneBottom", "stopLevel"],
    "model": ["bullModel", "bearModel", "setupBull", "setupBear"],
    "signal": ["buy", "sell"],
    "exit": ["curStop", "targetLine"],
    "broker": ["position_size", "closedtrades"],
}
TRADE = "trade_number entry_time exit_time entry_price exit_price quantity profit".split()
STATS = "total_trades wins losses breakeven net_profit gross_profit gross_loss profit_factor win_rate max_drawdown".split()
TOL = Decimal("1e-9")


def parse(field, raw):
    s = raw.strip()
    if field in BOOL:
        if s not in ("true", "false"):
            raise ValueError(f"{field}: invalid bool {s!r}")
        return s == "true"
    if s in ("NaN", "na"):
        if field in INT:
            raise ValueError(f"{field}: missing integer")
        return None
    try:
        d = Decimal(s)
    except InvalidOperation as e:
        raise ValueError(f"{field}: invalid number {s!r}") from e
    if not d.is_finite():
        raise ValueError(f"{field}: nonfinite number")
    if field in INT:
        if d != d.to_integral_value():
            raise ValueError(f"{field}: noninteger")
        return int(d)
    # Preserve decimal precision, not binary float or tick-rounded values.
    return str(d)


def csv_rows(data):
    reader = csv.DictReader(io.StringIO(data.decode("utf-8-sig"), newline=""))
    if not reader.fieldnames or len(set(reader.fieldnames)) != len(reader.fieldnames):
        raise ValueError("Missing or duplicate CSV headers")
    return reader


def record(fields, values):
    if len(fields) != len(values):
        raise ValueError(f"Expected {len(fields)} fields; got {len(values)}")
    return {k: parse(k, v) for k, v in zip(fields, values)}


def increasing(rows, key):
    if any(a[key] >= b[key] for a, b in zip(rows, rows[1:])):
        raise ValueError(f"Duplicate or out-of-order {key}; do not silently sort or deduplicate")


def import_logs(data):
    reader = csv_rows(data)
    if not {"Date", "Message"} <= set(reader.fieldnames):
        raise ValueError("Expected TradingView Pine Logs Date,Message headers")
    ah, broker = [], {k: [] for k in BROKER}
    for row in reader:
        if None in row or row.get("Message") is None:
            raise ValueError(f"Malformed CSV row {reader.line_num}")
        msg = row["Message"]
        if msg.startswith("AHV10_CAPTURE_V1|"):
            values = msg.split("|")[1:]
            if len(values) != 27:
                raise ValueError(f"AHV10_CAPTURE_V1 OHLCV schema requires 27 fields, got {len(values)}; re-export using updated capture")
            ah.append(record(AH, values))
        elif msg.startswith("TLBROKER1|"):
            parts = msg.split("|")
            if parts[1] not in BROKER:
                raise ValueError(f"Unknown TLBROKER1 record {parts[1]}")
            broker[parts[1]].append(record(BROKER[parts[1]], parts[2:]))
        elif "AHV10_CAPTURE_V1" in msg or "TLBROKER1" in msg:
            raise ValueError("Malformed capture prefix")
    if bool(ah) == any(broker.values()):
        raise ValueError("Expected exactly one capture family per export")
    if ah:
        increasing(ah, "time")
        for row in ah:
            if any(row[k] is None for k in OHLCV[:4]):
                raise ValueError("Missing required AHV10 OHLC price")
            o,h,l,c = (Decimal(row[k]) for k in OHLCV[:4])
            if h < max(o,c) or l > min(o,c) or h < l:
                raise ValueError(f"Invalid AHV10 OHLC at {row['time']}")
            if row["volume"] is not None and Decimal(row["volume"]) < 0:
                raise ValueError(f"Negative AHV10 volume at {row['time']}")
        return {"kind": "AHV10_CAPTURE_V1", "capture_format": "ohlcv27", "rows": ah}
    bars, orders, exits = (broker[k] for k in ("BAR", "ORDER", "EXIT"))
    if not bars or not orders:
        raise ValueError("Missing broker BAR/ORDER records")
    for row in bars:
        if any(row[k] is None for k in ("open","high","low","close","position_size")):
            raise ValueError("Missing required broker bar value")
    for row in orders:
        if any(row[k] is None for k in ("minTick","requestedEntry","requested")):
            raise ValueError("Missing required broker order value")
    for row in exits:
        if any(row[k] is None for k in ("requestedEntry","requested","entryPrice","exitPrice","size")):
            raise ValueError("Missing required broker exit value")
    increasing(bars, "bar_index")
    increasing(bars, "time")
    increasing(orders, "requestBar")
    increasing(exits, "requestBar")
    if any(b["bar_index"] != a["bar_index"] + 1 for a,b in zip(bars,bars[1:])):
        raise ValueError("Missing broker BAR coverage")
    bybar = {b["bar_index"]: b for b in bars}
    byorder = {o["requestBar"]: o for o in orders}
    for o in orders:
        if o["mode"] not in range(12) or o["requestBar"] not in bybar or o["time"] != bybar[o["requestBar"]]["time"]:
            raise ValueError("ORDER mode or timestamp inconsistent with BAR")
        if Decimal(o["minTick"]) <= 0:
            raise ValueError("Invalid minTick")
    for x in exits:
        o = byorder.get(x["requestBar"])
        if not o or x["entryBar"] not in bybar or x["exitBar"] not in bybar:
            raise ValueError("EXIT without matching ORDER/BAR coverage (truncated export)")
        if x["mode"] != o["mode"] or x["requestBar"] > x["entryBar"] or x["entryBar"] > x["exitBar"]:
            raise ValueError("Inconsistent EXIT identity/timing")
        for key in ("requestedEntry", "requested"):
            if not equal(key, x[key], o[key]):
                raise ValueError("EXIT request differs from ORDER")
    return {"kind": "TLBROKER1", "records": broker,
            "completed_modes": sorted({x["mode"] for x in exits}),
            "missing_modes": sorted(set(range(12)) - {x["mode"] for x in exits}),
            "unclosed_requests": sorted(set(byorder) - {x["requestBar"] for x in exits})}


def import_table(data, kind):
    # Explicit canonical headers. Native export layouts will be mapped only
    # after the real file is inspected; never infer units or local timezone.
    fields = TRADE if kind == "trades" else STATS
    reader = csv_rows(data)
    if not set(fields) <= set(reader.fieldnames):
        raise ValueError(f"Required canonical columns: {','.join(fields)}")
    rows = [record(fields, [r[k] for k in fields]) for r in reader]
    if kind == "trades":
        if any(r[k] is None for r in rows for k in fields):
            raise ValueError("Trade list contains missing required value")
        increasing(rows, "trade_number")
        if any(r["entry_time"] > r["exit_time"] for r in rows):
            raise ValueError("Trade entry after exit")
    elif len(rows) != 1:
        raise ValueError("Expected exactly one statistics row")
    return {"kind": kind, "rows": rows}


def equal(field, expected, actual):
    if field in BOOL:
        return type(expected) is bool and type(actual) is bool and expected == actual
    if expected is None or actual is None:
        return expected is None and actual is None
    if field in INT:
        return type(expected) is int and type(actual) is int and expected == actual
    try:
        a,b = Decimal(str(expected)),Decimal(str(actual))
        return a.is_finite() and b.is_finite() and abs(a-b) <= TOL
    except (InvalidOperation, ValueError):
        return False


def first_diff(expected, actual, fields, identity):
    for i, e in enumerate(expected):
        if i >= len(actual):
            return {"status":"blocked", "index":i, "identity":e[identity], "reason":"actual execution ended"}
        a = actual[i]
        for k in [identity, *fields]:
            if k not in e or k not in a or not equal(k,e[k],a[k]):
                return {"status":"different","index":i,"identity":e[identity],
                        "field":k,"expected":e.get(k),"actual":a.get(k),"missing":k not in a}
    if len(actual) != len(expected):
        return {"status":"different","index":len(expected),"reason":"extra actual rows"}
    return {"status":"match","compared":len(expected)}


def compare(reference, actual):
    kind = reference["kind"]
    if actual.get("kind") != kind:
        raise ValueError("Fixture kinds differ")
    if kind == "AHV10_CAPTURE_V1":
        if reference.get("capture_format") != "ohlcv27" or actual.get("capture_format") != "ohlcv27":
            raise ValueError("AHV10 comparison requires the OHLCV 27-field format")
        results = {k:first_diff(reference["rows"], actual["rows"], fields,"time") for k,fields in LAYERS.items()}
    elif kind == "trades":
        results = {"trades":first_diff(reference["rows"],actual["rows"],TRADE[1:],"trade_number")}
    elif kind == "stats":
        e,a = reference["rows"][0],actual["rows"][0]
        results = {k:{"status":"blocked" if k not in a else "match" if equal(k,e[k],a[k]) else "different",
                      "expected":e[k],"actual":a.get(k)} for k in STATS}
    else:
        results = {k:first_diff(reference["records"][k],actual["records"][k],
                   [f for f in BROKER[k] if f != ("bar_index" if k=="BAR" else "requestBar")],
                   "bar_index" if k=="BAR" else "requestBar") for k in BROKER}
        if reference["missing_modes"]:
            results["coverage"]={"status":"blocked","missing_modes":reference["missing_modes"]}
    return {"kind":kind,"tolerance":str(TOL),"layers":results,
            "passed":not actual.get("runtime_blocker") and all(r["status"]=="match" for r in results.values()),
            "runtime_blocker":actual.get("runtime_blocker")}


def main():
    p=argparse.ArgumentParser()
    sub=p.add_subparsers(dest="command",required=True)
    imp=sub.add_parser("import");imp.add_argument("csv",type=Path);imp.add_argument("out",type=Path)
    imp.add_argument("--kind",choices=["logs","trades","stats"],default="logs")
    cmp=sub.add_parser("compare");cmp.add_argument("reference",type=Path);cmp.add_argument("actual",type=Path);cmp.add_argument("out",type=Path)
    args=p.parse_args()
    if args.command=="import":
        raw=args.csv.read_bytes()
        result=import_logs(raw) if args.kind=="logs" else import_table(raw,args.kind)
        result.update(schema_version=1,source_file=args.csv.name,sha256=hashlib.sha256(raw).hexdigest())
    else:
        result=compare(json.loads(args.reference.read_text()),json.loads(args.actual.read_text()))
    args.out.write_text(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+"\n",encoding="utf-8")
    print(args.out)
    if args.command=="compare" and not result["passed"]:
        raise SystemExit(1)


if __name__=="__main__":
    main()
