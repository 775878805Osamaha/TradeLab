"""Compare scoped Pine Logs from TradingView against the independent local candidate.

Only accepts confirmed, continuous early history on one public Spot symbol.
This is an offline diagnostic, not approval of any indicator or external provenance.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
from decimal import Decimal, localcontext
from pathlib import Path

from .export_preview34_indicator_candidate import DAY_MS, MINUTES, SYMBOLS, build_candidate
from .qualify_preview34_indicators import ABSOLUTE, BAR_FIELDS, FIELDS, MAX_BYTES, _number, compare

PREFIX = "TL36REF|"
MAX_CAPTURE_BARS = 3000


def normalize(source: Path, symbol: str, minutes: int):
    if symbol not in SYMBOLS or type(minutes) is not int or minutes not in MINUTES:
        raise ValueError("unapproved Spot symbol or interval")
    with source.open("rb") as stream:
        original = stream.read(MAX_BYTES + 1)
    if not original or len(original) > MAX_BYTES:
        raise ValueError("invalid evidence size")
    reader = csv.DictReader(io.StringIO(original.decode("utf-8-sig"), newline=""))
    columns = reader.fieldnames or []
    messages = [key for key in columns if key.strip().lower() == "message"]
    if len(set(columns)) != len(columns) or len(messages) != 1:
        raise ValueError("ambiguous or missing Pine Logs Message column")
    found = {}
    for export_row in reader:
        if None in export_row or export_row[messages[0]] is None:
            raise ValueError("invalid CSV row")
        msg = export_row[messages[0]].strip()
        if not msg.startswith(PREFIX):
            continue
        tokens = msg.split("|")
        if len(tokens) != 8 + len(BAR_FIELDS) + len(FIELDS) or len(msg) > 8192:
            raise ValueError("malformed reference record")
        _, actual_symbol, interval, bar, opened, closed, confirmed, reset, *values = tokens
        if actual_symbol != symbol or interval != str(minutes) or confirmed != "1":
            raise ValueError("unexpected symbol, interval, or unconfirmed record")
        values_ms = (bar, opened, closed)
        if any(not x.isascii() or not x.isdigit() or len(x) > 15 for x in values_ms):
            raise ValueError("invalid index or time")
        index, open_ms, close_ms = map(int, values_ms)
        duration = minutes * 60000
        if (index >= MAX_CAPTURE_BARS or index in found or open_ms % duration != 0
                or close_ms != open_ms + duration or reset not in ("0", "1")):
            raise ValueError("repeated or unaligned bar")
        for i, value in enumerate(values):
            _number(value, allow_null=i >= len(BAR_FIELDS))
        found[index] = (open_ms, int(reset), tuple(values))
    if not found or set(found) != set(range(len(found))):
        raise ValueError("reference needs every bar from bar_index 0; warm-up cannot be trimmed")
    ordered = [found[i] for i in range(len(found))]
    if any(b[0] - a[0] != minutes * 60000 for a, b in zip(ordered, ordered[1:])):
        raise ValueError("missing interval in the native chart reference")

    # The first observed bar cannot itself prove the preceding session's edge.
    # Compare reset flags relative to opened times; require an adjacent bar on
    # both sides of at least two actual interior boundaries before qualification.
    boundaries = 0
    mismatches = 0
    informative = 0
    numeric_mismatches = 0
    previous_volume = Decimal(0)
    volume_field = BAR_FIELDS.index("volume")
    vwap_field = len(BAR_FIELDS) + FIELDS.index("vwap")

    def terms(values):
        price = sum((_number(values[BAR_FIELDS.index(field)])
                     for field in ("high", "low", "close")), Decimal(0)) / 3
        return price, _number(values[volume_field])

    with localcontext() as ctx:
        ctx.prec = 90
        for i, (open_ms, reset, values) in enumerate(ordered):
            midnight = open_ms % DAY_MS == 0
            price, volume = terms(values)
            if i and reset != midnight:
                mismatches += 1
            if i and reset == 1 and midnight and i < len(ordered) - 1:
                boundaries += 1
                prev_vwap = _number(ordered[i - 1][2][vwap_field], allow_null=True)
                after_price, after_volume = terms(ordered[i + 1][2])
                # Equal prices or zero volume cannot show that previous state was dropped.
                if prev_vwap is not None and min(previous_volume, volume, after_volume) > 0:
                    with_carry = (prev_vwap * previous_volume + price * volume) / (previous_volume + volume)
                    if abs(with_carry - price) > ABSOLUTE * 2:
                        informative += 1
                        anchor_vwap = _number(values[vwap_field], allow_null=True)
                        next_vwap = _number(ordered[i + 1][2][vwap_field], allow_null=True)
                        expected_next = (price * volume + after_price * after_volume) / (volume + after_volume)
                        if (anchor_vwap is None or next_vwap is None or
                                abs(anchor_vwap - price) > ABSOLUTE or
                                abs(next_vwap - expected_next) > ABSOLUTE):
                            numeric_mismatches += 1
            previous_volume = volume if midnight else previous_volume + volume
    out = io.StringIO(newline="")
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(("utc_open_ms", "confirmed", *BAR_FIELDS, *FIELDS))
    writer.writerows((open_ms, 1, *values) for open_ms, _, values in ordered)
    return out.getvalue(), {
        "matching_interior_utc_boundaries": boundaries,
        "reset_mismatches": mismatches,
        "first_bar_anchor_compared": False,
        "informative_boundaries": informative,
        "numeric_boundary_mismatches": numeric_mismatches,
        "session_boundary_gate_passed": informative >= 2 and mismatches == 0 and numeric_mismatches == 0,
        "raw_pine_log_sha256": hashlib.sha256(original).hexdigest(),
    }


def qualify(source: Path, target_dir: Path, symbol: str, minutes: int):
    canonical, sessions = normalize(source, symbol, minutes)
    # Only this explicit new directory is written. Input never changes.
    target_dir.mkdir(exist_ok=False)
    tv = target_dir / "native-normalized.csv"
    local = target_dir / "tradelab-candidate.csv"
    tv.write_text(canonical, encoding="utf-8")
    local.write_text(build_candidate(tv, symbol, minutes), encoding="utf-8")
    receipt = compare(tv, local)
    receipt.update({"scope": "provided Pine Logs; actual provenance not independently proven",
                    "symbol": symbol, "interval_minutes": minutes,
                    "vwap_session_boundary_witness": sessions})
    if not sessions["session_boundary_gate_passed"]:
        receipt["indicators"]["VWAP"] = "not_qualified"
    (target_dir / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n",
                                            encoding="utf-8")
    return receipt


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("pine_logs_csv", type=Path)
    p.add_argument("new_output_directory", type=Path)
    p.add_argument("--symbol", required=True, choices=SYMBOLS)
    p.add_argument("--minutes", required=True, type=int, choices=MINUTES)
    a = p.parse_args()
    try:
        receipt = qualify(a.pine_logs_csv, a.new_output_directory, a.symbol, a.minutes)
    except (ValueError, OSError, csv.Error) as e:
        p.exit(2, "unable to open input or output directory exists\n" if isinstance(e, OSError)
               else str(e) + "\n")
    return int("not_qualified" in receipt["indicators"].values())


if __name__ == "__main__":
    raise SystemExit(main())
