"""Audited data handoff for a separate, operator-controlled Freqtrade backtester.

No Freqtrade import, credentials, command execution, or trading. This handoff
preserves the candle values audited by TradeLab (IEEE-754 binary64), not the
original CSV decimal spellings. The original byte digest is pin-bound.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path

from engine_compare import _compare_validated, _validated
from market_data import load_dataset

SCHEMA = "tradelab.freqtrade_offline_export.v1"
HASH = re.compile(r"[0-9a-f]{64}\Z")
SYMBOL = re.compile(r"([A-Z0-9]{2,12})USDT\Z")
MAX_BYTES = 64 * 1024 * 1024
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)


def _bytes(value):
    return (json.dumps(value, allow_nan=False, sort_keys=True,
                       separators=(",", ":")) + "\n").encode()


def _digest(blob):
    return hashlib.sha256(blob).hexdigest()


def _unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate JSON field")
    return result


def _read(path, limit=MAX_BYTES):
    with Path(path).open("rb") as f:
        data = f.read(limit + 1)
    if not data or len(data) > limit:
        raise ValueError("file empty or over limit")
    return data


def _decode(blob):
    def bad_number(v):
        raise ValueError("non-finite JSON constant")
    return json.loads(blob, object_pairs_hook=_unique, parse_constant=bad_number)


def _ms(t):
    delta = t - EPOCH
    if delta.microseconds % 1000:
        raise ValueError("cannot represent sub-millisecond candle timestamp")
    return delta.days * 86_400_000 + delta.seconds * 1000 + delta.microseconds // 1000


def export(csv_path, manifest_path, output, *, source_sha256, manifest_sha256, study_bars):
    """Copy an explicitly pinned Binance Spot development partition, not holdout."""
    if not all(isinstance(x,str) and HASH.fullmatch(x) for x in (source_sha256,manifest_sha256)):
        raise ValueError("two explicit lowercase SHA-256 pins required")
    if type(study_bars) is not int or study_bars < 500:
        raise ValueError("invalid planned study size")
    data = load_dataset(csv_path, manifest_path)
    meta = data.receipt
    if (meta["sha256"] != source_sha256 or meta["manifest_sha256"] != manifest_sha256
            or len(data.bars) != study_bars * 4 // 5):
        raise ValueError("input is not the pinned development partition")
    market = SYMBOL.fullmatch(meta["symbol"])
    if (meta["provider"] != "binance" or meta["scope"]["market"] != "spot"
            or meta["price_basis"] != "last_trade" or market is None):
        raise ValueError("only Binance Spot USDT quote exports are supported")
    base = market.group(1)
    if base == "USDT":
        raise ValueError("invalid pair")
    frame = meta["timeframe"]
    filename = f"{base}_USDT-{frame}.json"
    rows = [[_ms(b.time),b.open,b.high,b.low,b.close,b.volume] for b in data.bars]
    blob = _bytes(rows)
    if len(blob) > MAX_BYTES:
        raise ValueError("JSON data exceeds bounded exporter capacity")
    payload = {"schema":SCHEMA, "provider":"binance", "scope":"spot",
               "partition":"development_only", "symbol":meta["symbol"], "pair":f"{base}/USDT",
               "price_basis":meta["price_basis"], "timeframe":frame,
               "source_sha256":source_sha256, "manifest_sha256":manifest_sha256,
               "first_open":meta["first_open"], "end_exclusive":meta["last_close_exclusive"],
               "rows":len(rows), "study_bars":study_bars, "format":"freqtrade_ohlcv_json_ms",
               "data_file":filename, "data_sha256":_digest(blob), "research_only":True}
    receipt = {**payload, "receipt_sha256":_digest(_bytes(payload))}
    target = Path(output)
    # Exclusive directory reservation is never replaced. A crash before the
    # receipt leaves an incomplete export which consumers must reject.
    target.mkdir(mode=0o700, exist_ok=False)
    with (target / filename).open("xb") as f:
        f.write(blob)
        f.flush()
        os.fsync(f.fileno())
    with (target / "receipt.json").open("xb") as f:
        f.write(_bytes(receipt))
        f.flush()
        os.fsync(f.fileno())
    return receipt


def _bind_observed_candles(trace, rows):
    """Verify sparse ordered bar evidence against pinned Freqtrade inputs."""
    previous = -1
    count = 0
    for event in trace["events"]:
        if event["type"] != "bar":
            continue
        timestamp = _ms(datetime.fromisoformat(event["at"]))
        current = previous + 1
        while current < len(rows) and rows[current][0] < timestamp:
            current += 1
        if current == len(rows) or rows[current][0] != timestamp:
            raise ValueError("observed candle timestamp absent, repeated or off the pinned grid")
        for column, field in enumerate(("open", "high", "low", "close", "volume"), 1):
            if Decimal(event[field]) != Decimal(str(rows[current][column])):
                raise ValueError(f"observed candle {field} differs from pinned export")
        previous = current
        count += 1
    return count


def compare_pinned(export_dir, left, right, *, receipt_sha256):
    """Compare two *observed normalized* traces, bound to an owner-pinned export.

    This function does not infer Freqtrade traces from P&L summaries. The caller
    must extract, retain and review actual engine logs as separate evidence.
    Any observed candle must equal the pinned export's timestamp and decimal
    transport values. The report counts actual provided bars, not presumed
    execution coverage. First-difference category is not causal attribution.
    Matching partial stages or fill-only evidence never establishes full parity.
    """
    root = Path(export_dir)
    receipt = _decode(_read(root / "receipt.json", 32_768))
    if not isinstance(receipt,dict):
        raise ValueError("expected receipt object")
    copy = dict(receipt)
    pin = copy.pop("receipt_sha256", None)
    if (not isinstance(receipt_sha256,str) or not HASH.fullmatch(receipt_sha256)
            or pin != receipt_sha256 or pin != _digest(_bytes(copy))
            or copy.get("schema") != SCHEMA or copy.get("partition") != "development_only"
            or copy.get("provider") != "binance" or copy.get("scope") != "spot"
            or copy.get("price_basis") != "last_trade" or copy.get("research_only") is not True):
        raise ValueError("invalid export receipt or pin")
    pair = SYMBOL.fullmatch(copy.get("symbol",""))
    filename = f"{pair[1]}_USDT-{copy['timeframe']}.json" if pair else None
    if (filename != copy.get("data_file") or not filename
            or re.fullmatch(r"[A-Z0-9]+_USDT-[0-9]+[mh]\.json",filename) is None):
        raise ValueError("exported candles do not match receipt")
    blob = _read(root / filename)
    if _digest(blob) != copy.get("data_sha256"):
        raise ValueError("exported candles do not match receipt")
    rows = _decode(blob)
    del blob
    if (not isinstance(rows, list) or not rows or len(rows) != copy.get("rows")
            or any(not isinstance(row, list) or len(row) != 6
                   or type(row[0]) is not int
                   or any(type(value) not in (float, int) for value in row[1:])
                   for row in rows)):
        raise ValueError("exported candle count does not match receipt")
    left, right = _validated(left), _validated(right)
    scope = {"provider":"binance", "scope":"spot", "symbol":copy["symbol"],
             "timeframe":copy["timeframe"], "price_basis":"trade"}
    if (left["engine"]["name"].casefold() == "freqtrade"
            or right["engine"]["name"].casefold() != "freqtrade"):
        raise ValueError("supply a non-Freqtrade left trace and a Freqtrade right trace")
    for trace in (left,right):
        if (trace["data_sha256"] != copy["source_sha256"] or trace["source"] != scope
                or datetime.fromisoformat(trace["window"]["start"]) != datetime.fromisoformat(copy["first_open"])
                or datetime.fromisoformat(trace["window"]["end"]) != datetime.fromisoformat(copy["end_exclusive"])):
            raise ValueError("trace is not scoped to the full pinned exported dataset")
    candle_counts = {
        "left": _bind_observed_candles(left, rows),
        "freqtrade": _bind_observed_candles(right, rows),
    }
    result = _compare_validated(left, right)
    first = result["first_divergence"]
    first_field = first["field"] if first else None
    category = (
        "cost_configuration" if first_field in {
            "execution.fee_bps", "execution.spread_bps", "execution.slippage_bps",
        } else "cost_observation" if first_field in {"execution_cost", "round_trip_cost"}
        else "other_observation_or_configuration" if first else None
    )
    return {**result,"export_receipt_sha256":pin,"partial_evidence_only":True,
            "pinned_candle_evidence": {"export_rows": len(rows), **candle_counts},
            "first_difference_category": category,
            "full_parity_certified":False,"paper_or_live_activation":False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="operation", required=True)
    send = commands.add_parser("export")
    for label in ("csv","manifest","new_output_directory"):
        send.add_argument(label,type=Path)
    send.add_argument("--source-sha256",required=True)
    send.add_argument("--manifest-sha256",required=True)
    send.add_argument("--study-bars",required=True,type=int)
    check = commands.add_parser("compare")
    for label in ("export_directory","left_trace","freqtrade_trace"):
        check.add_argument(label,type=Path)
    check.add_argument("--receipt-sha256",required=True)
    a = parser.parse_args()
    try:
        if a.operation == "export":
            receipt = export(a.csv,a.manifest,a.new_output_directory,source_sha256=a.source_sha256,
                             manifest_sha256=a.manifest_sha256,study_bars=a.study_bars)
            print(json.dumps(receipt,indent=2))
            return 0
        verdict = compare_pinned(a.export_directory,_decode(_read(a.left_trace)),_decode(_read(a.freqtrade_trace)),
                                 receipt_sha256=a.receipt_sha256)
        print(json.dumps(verdict,indent=2))
        return 0 if verdict["status"] == "matched_observed_events" else 1
    except (ValueError,OSError,KeyError,TypeError,AttributeError) as e:
        parser.error(str(e))


if __name__ == "__main__":
    raise SystemExit(main())
