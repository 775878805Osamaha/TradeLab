#!/usr/bin/env python3
"""Verify indexed Pine exports before converting to the existing 27-field schema.

Index continuity proves coverage of the reported historical chart snapshot,
not strategy parity, owner Properties, or external-series history.
"""
import argparse
import csv
import hashlib
import io
import json
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path

from tradingview_reference import csv_rows, import_logs, parse

BATCH_SIZE = 8000
META = ("last_index last_time first_time symbol timeframe exchange_timezone "
        "symbol_type min_tick point_value currency is_standard right_visible_bar_time batch").split()


def integer(value, name):
    try:
        n = int(value)
    except ValueError as exc:
        raise ValueError(f"Invalid {name}: {value!r}") from exc
    if str(n) != value or n < 0:
        raise ValueError(f"Invalid {name}: {value!r}")
    return n


def validate_log_time(raw, expected):
    # Historical Pine log Date and embedded time agreed on every actual
    # owner V1/V2 data row examined. Require explicit timezone and exact ms.
    try:
        dt = datetime.fromisoformat(raw)
        if dt.tzinfo is None:
            raise ValueError("timezone missing")
        elapsed = dt - datetime(1970, 1, 1, tzinfo=timezone.utc)
        micros = (elapsed.days * 86400 + elapsed.seconds) * 1000000 + elapsed.microseconds
    except (TypeError, ValueError, OverflowError) as exc:
        raise ValueError(f"Invalid historical log Date: {raw!r}") from exc
    if micros != expected * 1000:
        raise ValueError(f"Historical log Date differs from embedded time: {raw!r} vs {expected}")


def read_batch(data):
    reader = csv_rows(data)
    if not {"Date", "Message"} <= set(reader.fieldnames):
        raise ValueError("Expected original Pine Logs Date,Message headers")
    rows, meta = [], None
    for record in reader:
        if None in record or record.get("Message") is None:
            raise ValueError("Malformed CSV row")
        parts = record["Message"].split("|")
        if parts[0] == "AHV10_CAPTURE_V2":
            if meta is not None or len(parts) != 29:
                raise ValueError("Unexpected indexed row shape or row after final metadata")
            validate_log_time(record.get("Date"), integer(parts[2], "time"))
            rows.append((integer(parts[1], "bar_index"), parts[2:]))
        elif parts[0] == "AHV10_CAPTURE_V2_META":
            if meta is not None or len(parts) != len(META) + 1:
                raise ValueError("Duplicate or malformed final metadata")
            meta = dict(zip(META, parts[1:]))
            for key in ("last_index", "last_time", "first_time", "right_visible_bar_time", "batch"):
                meta[key] = integer(meta[key], key)
            for key in ("symbol", "timeframe", "exchange_timezone", "symbol_type", "currency"):
                if not meta[key].strip():
                    raise ValueError(f"Missing {key}")
            for key in ("min_tick", "point_value"):
                meta[key] = parse(key, meta[key])
                if meta[key] is None or Decimal(meta[key]) <= 0:
                    raise ValueError(f"Invalid {key}")
            if meta["is_standard"] != "true":
                raise ValueError("Reference requires a standard chart")
            meta["is_standard"] = True
            if meta["first_time"] > meta["last_time"]:
                raise ValueError("Invalid historical bounds")
        elif "AHV10_CAPTURE" in record["Message"]:
            raise ValueError("Mixed, legacy, or malformed capture; export indexed V2 only")
    if meta is None:
        raise ValueError("Missing final metadata; clear Pine Logs filters and re-export")
    start = meta["batch"] * BATCH_SIZE
    stop = min(start + BATCH_SIZE, meta["last_index"] + 1)
    if start >= stop or len(rows) != stop - start:
        raise ValueError(f"Incomplete batch {meta['batch']}: expected {max(0, stop-start)} rows, got {len(rows)}")
    for offset, (index, _) in enumerate(rows):
        if index != start + offset:
            raise ValueError(f"Missing, duplicated, or unordered bar_index: expected {start+offset}, got {index}")
    return meta, rows


def combine(batches):
    if not batches:
        raise ValueError("No indexed CSV files supplied")
    snapshot, records, sources = None, [], []
    for batch_no, (name, raw) in enumerate(batches):
        meta, rows = read_batch(raw)
        if meta.pop("batch") != batch_no:
            raise ValueError("Supply all batches once, in order, starting at batch zero")
        if snapshot is None:
            snapshot = meta
        elif meta != snapshot:
            raise ValueError("Chart snapshot metadata changed across batches; repeat on the same history/view/settings")
        records.extend(rows)
        sources.append({"file": name, "sha256": hashlib.sha256(raw).hexdigest(), "rows": len(rows)})
    if len(records) != snapshot["last_index"] + 1:
        raise ValueError("Missing final batch: full indexed history not covered")
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(["Date", "Message"])
    for index, fields in records:
        writer.writerow(["", "AHV10_CAPTURE_V1|" + "|".join(fields)])
    result = import_logs(out.getvalue().encode("utf-8"))
    rows = result["rows"]
    if rows[0]["time"] != snapshot["first_time"] or rows[-1]["time"] != snapshot["last_time"]:
        raise ValueError("First or last candle timestamp differs from metadata")
    if snapshot["right_visible_bar_time"] not in {row["time"] for row in rows}:
        raise ValueError("Right visible candle not in historical capture; freeze chart view on a closed bar")
    result.update(schema_version=1, indexed_coverage={
        "status": "complete_indexed_historical_snapshot",
        "rows": len(rows), "first_index": 0, "last_index": snapshot["last_index"],
        "snapshot": snapshot, "sources": sources,
        "owner_properties_verified": False, "external_history_verified": False,
        "runtime_parity_verified": False,
    })
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output", type=Path)
    p.add_argument("batches", nargs="+", type=Path)
    args = p.parse_args()
    result = combine([(str(path), path.read_bytes()) for path in args.batches])
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    print(json.dumps(result["indexed_coverage"], ensure_ascii=False))


if __name__ == "__main__":
    main()
