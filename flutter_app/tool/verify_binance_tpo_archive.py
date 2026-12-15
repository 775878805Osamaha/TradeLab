#!/usr/bin/env python3
"""Prepare a local typed TPO test fixture from a vendor-checksummed Spot archive.

Do not commit the raw fixture. Only a selection with contiguous aggregate AND
underlying ID chains and observed pre/post witnesses is emitted. A Python
Decimal/set oracle is embedded so the independent Dart model can be compared.
"""
import argparse
import csv
from datetime import datetime
from decimal import Decimal
import hashlib
import io
import json
from pathlib import Path
import re
from zipfile import ZipFile

MAX_TRADES = 100_000
# Offline engineering witness only. Never used by the mobile/history loader.
MAX_OFFLINE_ZIP = 32 * 1024 * 1024
MAX_OFFLINE_MEMBER = 192 * 1024 * 1024
MAX_BLOCKS = 48
MAX_PRICE_ROWS = 480
MAX_CELLS = 12_000
ALLOWED_MINUTES = {5, 10, 15, 30, 60, 120, 240}
PRICE_FACTOR = 100_000_000


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def millis(value):
    parsed = datetime.fromisoformat(value)
    if parsed.tzinfo is None or parsed.microsecond % 1000:
        raise ValueError("Use explicit UTC-aligned ISO 8601 timestamps")
    return int(parsed.timestamp()) * 1000 + parsed.microsecond // 1000


def qualify(archive, checksum, start, end, interval, scale, tick, row_ticks):
    if not 0 < archive.stat().st_size <= MAX_OFFLINE_ZIP or checksum.stat().st_size > 256:
        raise ValueError("Offline witness exceeds its ZIP/checksum budget")
    fields = checksum.read_text(encoding="ascii").split()
    actual = sha(archive)
    if (len(fields) != 2 or fields[1] != archive.name
            or not re.fullmatch(r"[0-9a-f]{64}", fields[0]) or actual != fields[0]):
        raise ValueError("Official archive filename or checksum mismatch")

    width = tick * row_ticks
    block_ms = interval * 60_000
    scale_ms = 1000 if scale == "us" else 1
    rows, oracle = [], {}
    previous = None
    last_raw_time = None
    admitted = False
    with ZipFile(archive) as zip_file:
        members = zip_file.infolist()
        expected_csv = archive.with_suffix(".csv").name
        if (len(members) != 1 or members[0].filename != expected_csv
                or not 0 < members[0].file_size <= MAX_OFFLINE_MEMBER):
            raise ValueError("Unexpected archive inventory")
        with zip_file.open(members[0]) as member:
            for raw in csv.reader(io.TextIOWrapper(member, encoding="utf-8")):
                a, price, _, f, last, source_time, maker, _ = raw
                raw_time = int(source_time)
                utc = raw_time // scale_ms
                event = {"a": int(a), "f": int(f), "l": int(last), "p": price,
                         "T": utc, "m": maker == "True"}
                if maker not in {"True", "False"} or event["f"] > event["l"]:
                    raise ValueError("Malformed vendor aggregate")
                if utc < start:
                    previous, last_raw_time = event, raw_time
                    continue
                if previous is None:
                    raise ValueError("Missing left boundary witness")
                if (event["a"] != previous["a"] + 1 or
                        event["f"] != previous["l"] + 1 or raw_time < last_raw_time):
                    raise ValueError("Non-contiguous vendor IDs or raw clock")
                if not rows:
                    rows.append(previous)
                if (len(rows) >= MAX_TRADES or
                        event["l"] - rows[0]["f"] + 1 > MAX_TRADES):
                    raise ValueError("Bounded window exceeds 100,000 source trades")
                rows.append(event)
                if utc >= end:
                    admitted = True
                    break
                observed = Decimal(price)
                if observed <= 0 or observed % tick:
                    raise ValueError("Source print does not match chosen exact grid")
                block = (utc - start) // block_ms
                row = int(observed // width)
                oracle.setdefault((block, row), event["a"])
                if len(oracle) > MAX_CELLS:
                    raise ValueError("TPO exceeds occupied-cell cap")
                previous, last_raw_time = event, raw_time

    if not admitted or not oracle:
        raise ValueError("Missing right witness or window has no market prints")
    low = min(key[1] for key in oracle)
    high = max(key[1] for key in oracle)
    if high - low + 1 > MAX_PRICE_ROWS:
        raise ValueError("TPO exceeds price span cap; choose a wider declared grid")
    stamps = [[block, row, witness]
              for (block, row), witness in sorted(
                  oracle.items(), key=lambda entry: (-entry[0][1], entry[0][0]))]
    return {
        "archive": archive.name, "archiveSha256": actual, "sourceTimeUnit": scale,
        "startUtcMs": start, "endUtcMs": end, "admittedAtUtcMs": rows[-1]["T"],
        "blockMinutes": interval,
        "tickUnits": int(tick * PRICE_FACTOR), "rowTicks": row_ticks,
        "leftAggregateId": rows[0]["a"], "rightAggregateId": rows[-1]["a"],
        "leftUtcMs": rows[0]["T"], "rightUtcMs": rows[-1]["T"],
        "firstTradeId": rows[0]["f"], "lastTradeId": rows[-1]["l"],
        "underlyingTrades": rows[-1]["l"] - rows[0]["f"] + 1,
        "aggregateRows": len(rows), "cells": len(oracle),
        "firstRow": low, "lastRow": high,
        "expectedCells": stamps, "rows": rows,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--checksum", required=True, type=Path)
    parser.add_argument("--start", required=True, type=millis)
    parser.add_argument("--end", required=True, type=millis)
    parser.add_argument("--block-minutes", required=True, type=int, choices=sorted(ALLOWED_MINUTES))
    parser.add_argument("--time-unit", required=True, choices=["ms", "us"])
    parser.add_argument("--tick", required=True, type=Decimal)
    parser.add_argument("--ticks-per-row", required=True, type=int)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    period = args.block_minutes * 60_000
    blocks = (args.end - args.start) // period
    ticks = args.tick * PRICE_FACTOR
    if (args.start % period or args.end % period or not 2 <= blocks <= MAX_BLOCKS
            or args.ticks_per_row < 1 or ticks < 1 or ticks != ticks.to_integral_value()):
        parser.error("Use an aligned 2–48-block window and a positive exact price grid")
    result = qualify(args.archive, args.checksum, args.start, args.end, args.block_minutes,
                     args.time_unit, args.tick, args.ticks_per_row)
    args.output.write_text(json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
                           encoding="utf-8")
    print(json.dumps({k: v for k, v in result.items() if k not in {"rows", "expectedCells"}},
                     sort_keys=True))


if __name__ == "__main__":
    main()
