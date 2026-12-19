"""Normalize observer-only CantoLab Pine Logs exports; this does not authenticate origin."""
from __future__ import annotations

import argparse
import csv
from datetime import datetime, timedelta, timezone
from hashlib import sha256
import io
import json
from pathlib import Path
import re

from engine_compare import MAX_JSON_BYTES, TraceError, _mapping, _nonfinite, _unique_pairs, _utc
from ict_pine_parity import PINS, SCHEMA, _checked

PROTOCOL = "OMXICT1"
# Fixed-duration intraday candles and a 24/7 spot baseline only; no guessed sessions.
MINUTES = {"1m": 1, "3m": 3, "5m": 5, "15m": 15, "30m": 30, "1h": 60, "4h": 240}


def _epoch(value):
    if not re.fullmatch(r"[0-9]{13}", value):
        raise TraceError("expected a 13-digit Unix millisecond timestamp")
    return (datetime(1970, 1, 1, tzinfo=timezone.utc)
            + timedelta(milliseconds=int(value))).isoformat(timespec="microseconds").replace("+00:00", "Z")


def _read(path):
    with Path(path).open("rb") as handle:
        raw = handle.read(MAX_JSON_BYTES + 1)
    if len(raw) > MAX_JSON_BYTES:
        raise TraceError("input exceeds size limit")
    return raw


def normalize(raw, metadata):
    """Convert close-confirmed rows without synthesizing missing candles or events."""
    _mapping(metadata, ("model", "symbol", "timeframe", "settings_sha256", "inputs_sha256",
                        "features", "start_utc", "end_utc_exclusive"), "export metadata")
    model, symbol, frame = (metadata[k] for k in ("model", "symbol", "timeframe"))
    if not isinstance(model, str) or model not in PINS:
        raise TraceError("unknown pinned model")
    if not isinstance(symbol, str) or not re.fullmatch(r"BINANCE:[A-Z0-9]{2,30}USDT", symbol):
        raise TraceError("baseline currently requires an explicitly verified Binance Spot USDT symbol")
    if not isinstance(frame, str) or frame not in MINUTES:
        raise TraceError("unsupported intraday timeframe")
    start, end = (_utc(metadata[k], k) for k in ("start_utc", "end_utc_exclusive"))
    moment, stop = datetime.fromisoformat(start), datetime.fromisoformat(end)
    step = timedelta(minutes=MINUTES[frame])
    utc_epoch = datetime(1970, 1, 1, tzinfo=timezone.utc)
    if moment >= stop or (moment-utc_epoch) % step or (stop-utc_epoch) % step:
        raise TraceError("interval must be nonempty and aligned to complete UTC candles")
    expected = (stop-moment)//step
    if expected > 10000:
        raise TraceError("split captures into at most 10000 historical candles")
    commit, filename, _ = PINS[model]
    trace = {"schema": SCHEMA, "origin": "tradingview_pine_export",
             "model": model, "script_commit": commit, "script": filename,
             **{k: metadata[k] for k in ("symbol", "timeframe", "settings_sha256",
                                         "inputs_sha256", "features")}, "candles": []}

    stream = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    if next(stream, None) != ["Date", "Message"]:
        raise TraceError("expected TradingView Pine Logs Date,Message CSV")
    for n, row in enumerate(stream, 2):
        if len(row) != 2:
            raise TraceError(f"invalid CSV record {n}")
        # The historical log envelope reports candle open, not confirmation time.
        # Some TradingView UTC CSVs render the zero offset as -00:00.
        # It remains only a cross-check against the embedded Pine epoch.
        date = row[0]
        if date.endswith("-00:00"):
            date = date[:-6] + "Z"
        envelope = _utc(date, f"log row {n} date")
        parts = row[1].split("|")
        if len(parts) != 7 or parts[:4] != [PROTOCOL, model, symbol, frame]:
            raise TraceError(f"invalid observer protocol or scope at CSV record {n}")
        opened, closed = _epoch(parts[4]), _epoch(parts[5])
        if (envelope != opened or moment >= stop or datetime.fromisoformat(opened) != moment
                or datetime.fromisoformat(closed) != moment + step):
            raise TraceError(f"missing, duplicate, reordered, or invalid historical candle at CSV record {n}")
        events = []
        for item in parts[6].split(";") if parts[6] else []:
            fields = item.split(",")
            if len(fields) != 5:
                raise TraceError(f"invalid event tuple at CSV record {n}")
            name, direction, anchor, low, high = fields
            events.append(dict(feature=name, direction=direction, confirmed_at=closed,
                               anchor_at=_epoch(anchor), low=low, high=high))
        trace["candles"].append(dict(open=opened, close=closed, events=events))
        moment += step
    if len(trace["candles"]) != expected:
        raise TraceError(f"truncated capture: expected {expected}, got {len(trace['candles'])}")
    _checked(trace, reference=True)
    return trace


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs_csv", type=Path)
    parser.add_argument("metadata_json", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args(argv)
    try:
        raw = _read(args.logs_csv)
        metadata = _read(args.metadata_json)
        trace = normalize(raw, json.loads(metadata, object_pairs_hook=_unique_pairs,
                                          parse_constant=_nonfinite))
        encoded = (json.dumps(trace, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode()
        with args.output_json.open("xb") as handle:
            handle.write(encoded)
    except (OSError, ValueError, csv.Error) as exc:
        parser.error(str(exc))
    print(json.dumps({"raw_sha256": sha256(raw).hexdigest(),
                      "metadata_sha256": sha256(metadata).hexdigest(),
                      "normalized_sha256": sha256(encoded).hexdigest(),
                      "candles": len(trace["candles"]), "status": "normalized_not_reviewed"}))


if __name__ == "__main__":
    main()
