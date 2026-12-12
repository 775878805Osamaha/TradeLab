"""Compare a native OMXTA12 Pine probe receipt to independent closed chart bars.

Only covers the exact Stage 12 probe and contiguous 24/7 chart samples.
Never bootstrap local prices or volume from the probe's own log.
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import re
from dataclasses import asdict, dataclass
from decimal import Decimal
from hashlib import sha256
from pathlib import Path

from pine_ta_stage12 import TAStage12Call

PROBE_SHA256 = "c656213b21413a7349293ae0ae139ea03e627a9a45d5b4e1f3a60bbf6d9a8177"
# The Stage 13 native probe changes only the two default date literals.
PROBE_STAGE13_SHA256 = "2e97829fee8551eb04247470a3086c5d4e78be3566f049f9450db546d9157169"
OUTPUT_FIELDS = ("vwma", "vwma_sparse", "hma4", "hma7", "hma_sparse",
                 "mfi", "mfi_sparse", "vwap", "basis", "upper", "lower")
_WORD = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,99}\Z")
_INT = re.compile(r"[0-9]{1,16}\Z")
_NUMBER = re.compile(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\Z")
_RENDER_TOLERANCE = Decimal("0.000000000051")
# Pine formats this probe to ten decimal places. The wider comparison threshold
# allows floating arithmetic differences without masking a 1e-7 price discrepancy.
_OUTPUT_TOLERANCE = Decimal("0.00000001")
_MAX_BYTES = 8 * 1024 * 1024
_MAX_BARS = 10_000


@dataclass(frozen=True)
class Probe:
    symbol: str
    timeframe_minutes: int
    first_loaded_ms: int
    start_ms: int
    end_ms: int

    def __post_init__(self):
        ts = (self.first_loaded_ms, self.start_ms, self.end_ms)
        if (not isinstance(self.symbol, str) or not _WORD.fullmatch(self.symbol)
                or type(self.timeframe_minutes) is not int or not 1 <= self.timeframe_minutes <= 1440
                or any(type(t) is not int or not 0 < t < 10**16 for t in ts)):
            raise ValueError("invalid expected probe identity")
        if (self.first_loaded_ms > self.start_ms - 12 * self.width
                or (self.start_ms - self.first_loaded_ms) % self.width
                or (self.end_ms - self.start_ms) % self.width
                or not 1 <= self.expected_rows <= _MAX_BARS - 12):
            raise ValueError("unsupported probe alignment, size or warm-up")

    @property
    def width(self):
        return self.timeframe_minutes * 60_000

    @property
    def expected_rows(self):
        return (self.end_ms - self.start_ms) // self.width


def _decode(raw):
    if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
        raise ValueError("missing or oversized receipt input")
    return raw.decode("utf-8-sig")


def _integer(text):
    if not _INT.fullmatch(text):
        raise ValueError("invalid receipt timestamp")
    return int(text)


def _number(text, optional=False):
    if optional and text.lower() in {"na", "nan"}:
        return None
    if len(text) > 48 or not _NUMBER.fullmatch(text):
        raise ValueError("invalid receipt decimal")
    value = Decimal(text)
    if value and abs(value.adjusted()) > 18:
        raise ValueError("receipt decimal magnitude out of bounds")
    return value


def _bars(raw, probe):
    reader = csv.reader(io.StringIO(_decode(raw), newline=""), strict=True)
    if next(reader, None) != ["time_ms", "time_close_ms", "close", "volume"]:
        raise ValueError("expected independent closed-bars CSV time_ms,time_close_ms,close,volume")
    bars = []
    for row in reader:
        if len(row) != 4 or len(bars) >= _MAX_BARS:
            raise ValueError("malformed or oversized independent closed-bars CSV")
        t, end = map(_integer, row[:2])
        close, volume = _number(row[2]), _number(row[3], True)
        if (end != t + probe.width or not probe.first_loaded_ms <= t < probe.end_ms
                or (t - probe.start_ms) % probe.width or bars and bars[-1][1] != t
                or volume is not None and volume < 0):
            raise ValueError("bad bar geometry, scope, gap or ordering in independent feed")
        bars.append((t, end, close, volume))
    if not bars or bars[-1][1] != probe.end_ms or bars[0][0] > probe.start_ms - 12 * probe.width:
        raise ValueError("independent feed must cover at least 12 warm-up bars through capture end")
    # A bounded suffix is valid only with complete warm-up inputs; the probe's
    # longest finite-memory chain (HMA7) then needs nine samples; VWAP resets
    # solely inside the capture. Missing historical volume can affect VWMA/MFI
    # until older valid samples are evicted, so reject it for a truncated prefix.
    if bars[0][0] != probe.first_loaded_ms and any(
            bar[3] is None for bar in bars if bar[0] < probe.start_ms):
        raise ValueError("bounded independent warm-up suffix has missing volume")
    return bars


def _messages(raw, mode):
    content = _decode(raw)
    if mode == "csv":
        reader = csv.reader(io.StringIO(content, newline=""), strict=True)
        if next(reader, None) != ["Date", "Message"]:
            raise ValueError("expected Pine Logs Date,Message CSV")
        for row in reader:
            if len(row) != 2 or not all(row):
                raise ValueError("malformed Pine Logs CSV row")
            if row[1].startswith("OMXTA12"):
                yield row[1]
    elif mode == "transcribed":
        for row in content.splitlines():
            if not row.startswith("OMXTA12|"):
                raise ValueError("transcription must contain one complete OMXTA12 message per line")
            yield row
    else:
        raise ValueError("invalid native receipt format")


def _same(local, native, tolerance=_OUTPUT_TOLERANCE):
    if local is None or native is None:
        return local is native
    return abs(Decimal(str(local)) - native) <= tolerance


def compare_receipt(*, probe, raw, bars_csv, script, mode, logs_sha256=None, bars_sha256=None):
    if not isinstance(probe, Probe):
        raise TypeError("expected a pinned Probe specification")
    digests = {name: sha256(data).hexdigest()
               for name, data in (("logs", raw), ("bars", bars_csv), ("script", script))}
    if digests["script"] not in (PROBE_SHA256, PROBE_STAGE13_SHA256):
        raise ValueError("probe script SHA-256 mismatch")
    for name, claimed in (("logs", logs_sha256), ("bars", bars_sha256)):
        if claimed is not None and digests[name] != claimed:
            raise ValueError(f"{name} SHA-256 mismatch")
    bars = _bars(bars_csv, probe)
    logs = iter(_messages(raw, mode))
    tracks = tuple(TAStage12Call(name) for name in
                   ("vwma", "vwma", "hma", "hma", "hma", "mfi", "mfi", "vwap"))
    band_call = TAStage12Call("vwap")
    rows = 0
    matched = dict.fromkeys(OUTPUT_FIELDS, 0)
    divergent = dict.fromkeys(OUTPUT_FIELDS, 0)
    first = None
    for t, end, price, volume in bars:
        # Probe resets its index relative to the last strictly pre-window bar.
        i = (t - probe.start_ms) // probe.width + 1
        logged = i >= 1
        sparse = price if not logged or i % 5 != 2 else None
        anchor = logged and i % 12 == 3
        p, s, v = (None if x is None else float(x) for x in (price, sparse, volume))
        arguments = ((p, 5, v), (s, 5, v), (p, 4), (p, 7), (s, 7),
                     (p, 5, v), (s, 5, v), (p, anchor, v))
        local = tuple(call.update(*args) for call, args in zip(tracks, arguments))
        local += band_call.update(p, anchor, v, 2.0)
        if not logged:
            continue
        message = next(logs, None)
        fields = message.split("|") if message is not None else []
        if len(fields) != 21 or fields[0] != "OMXTA12":
            raise ValueError(f"missing or malformed native probe row at {t}")
        if (fields[1:3] != [probe.symbol, str(probe.timeframe_minutes)]
                or tuple(map(_integer, fields[3:6])) != (probe.first_loaded_ms, t, end)
                or fields[6] != ("true" if anchor else "false")):
            raise ValueError(f"native probe identity, time, order, or anchor mismatch at {t}")
        native_input = tuple(_number(x, True) for x in fields[7:10])
        if not all(_same(a, b, _RENDER_TOLERANCE)
                   for a, b in zip((price, sparse, volume), native_input)):
            raise ValueError(f"native input differs from independent feed at {t}")
        for name, actual, expected in zip(OUTPUT_FIELDS, local, map(lambda x: _number(x, True), fields[10:])):
            if _same(actual, expected):
                matched[name] += 1
            else:
                divergent[name] += 1
                if first is None:
                    first = {"time_ms": t, "field": name, "native": None if expected is None else str(expected),
                             "local": actual, "kind": "na-mask" if None in (actual, expected) else "value"}
        rows += 1
    if rows != probe.expected_rows or next(logs, None) is not None:
        raise ValueError("incorrect receipt coverage or unexpected extra native probe row")
    return {"scope": asdict(probe), "mode": mode, "sha256": digests, "rows": rows,
            "input_bars": len(bars), "independent_first_bar_ms": bars[0][0], "matched_by_field": matched, "divergent_by_field": divergent,
            "first_divergence": first, "matches": first is None}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for item in ("logs", "bars", "script", "scope"):
        p.add_argument(f"--{item}", required=True, type=Path)
    p.add_argument("--mode", choices=("csv", "transcribed"), default="csv")
    p.add_argument("--logs-sha256")
    p.add_argument("--bars-sha256")
    a = p.parse_args()
    try:
        report = compare_receipt(probe=Probe(**json.loads(a.scope.read_text())), raw=a.logs.read_bytes(),
                                 bars_csv=a.bars.read_bytes(), script=a.script.read_bytes(), mode=a.mode,
                                 logs_sha256=a.logs_sha256, bars_sha256=a.bars_sha256)
    except (OSError, ValueError, TypeError, csv.Error) as exc:
        p.exit(2, f"invalid receipt: {exc}\n")
    print(json.dumps(report, indent=2, allow_nan=False))
    return 0 if report["matches"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
