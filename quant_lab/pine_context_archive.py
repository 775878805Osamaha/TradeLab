"""Integrity checks for private TV6CTX native logs, including multi-window joins."""
from __future__ import annotations

import csv
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import StringIO


@dataclass(frozen=True)
class Candle:
    start: int
    end: int
    open: Decimal
    high: Decimal
    low: Decimal
    close: Decimal
    volume: Decimal


@dataclass(frozen=True)
class NativeBatch:
    start: int
    end: int
    metadata: tuple[str, ...]
    chart: tuple[Candle, ...]
    requested: tuple[Candle, ...]
    raw_sha256: str
    source_sha256: str
    origin: tuple[int, int, int] | None = None  # dataset open, first emitted index, batch number


@dataclass(frozen=True)
class ContextArchive:
    chart: tuple[Candle, ...]
    requested: tuple[Candle, ...]
    origin_sha256: tuple[str, ...]
    source_sha256: str
    metadata: tuple[str, ...]
    chart_timeline_verified: bool
    indexed_origin_verified: bool = False


def _time(text):
    if not text.isascii() or not text.isdecimal() or len(text) > 16:
        raise ValueError("invalid timestamp or count")
    return int(text)


def _decimal(text):
    if len(text) > 64:
        raise ValueError("invalid numeric width")
    try:
        out = Decimal(text)
    except InvalidOperation as exc:
        raise ValueError("invalid decimal") from exc
    if not out.is_finite() or (out and abs(out.adjusted()) > 30):
        raise ValueError("no nonfinite or unbounded values")
    return out


def _interval(frame):
    if frame.isascii() and frame.isdecimal() and 0 < int(frame) <= 1440:
        return int(frame)*60_000
    raise ValueError("only explicit minute contexts are supported")


def _validated_bars(rows, interval):
    if any(not 0 < bar.end-bar.start <= interval for bar in rows):
        raise ValueError("invalid observed duration")
    if any(min(b.open,b.close) < b.low or max(b.open,b.close) > b.high or b.volume < 0 for b in rows):
        raise ValueError("invalid OHLCV")
    if any(b.start < a.end for a,b in zip(rows, rows[1:])):
        raise ValueError("overlapping, out-of-order or duplicated bars")
    return tuple(rows)


def read_native_batch(raw: bytes, *, source_sha256: str, expected_raw_sha256: str | None = None):
    """Parse one original Pine Logs export; END count alone is not completeness proof."""
    if (len(source_sha256) != 64 or any(c not in "0123456789abcdef" for c in source_sha256)):
        raise ValueError("capture source SHA-256 is required")
    digest = sha256(raw).hexdigest()
    if expected_raw_sha256 is not None and digest != expected_raw_sha256:
        raise ValueError("raw export SHA-256 mismatch")
    inp = csv.DictReader(StringIO(raw.decode("utf-8-sig"), newline=""))
    if inp.fieldnames != ["Date", "Message"]:
        raise ValueError("expected native Pine Logs Date,Message export")
    meta = end = last_chart = origin = None
    chart, remote = [], []
    for row in inp:
        if set(row) != {"Date","Message"} or not all(row.values()):
            raise ValueError("malformed CSV record")
        rec = row["Message"].split("|")
        if len(rec) < 2 or rec[0] != "TV6CTX":
            continue
        kind, parts = rec[1], rec[2:]
        if end is not None:
            raise ValueError("traces after the batch end")
        if kind == "META" and len(parts) == 6 and meta is None and not chart:
            meta = tuple(parts)
            if not all(parts) or _decimal(parts[4]) <= 0 or _decimal(parts[5]) <= 0:
                raise ValueError("invalid metadata")
        elif kind == "ORIGIN" and len(parts) == 3 and meta is not None and origin is None and not chart:
            origin = tuple(map(_time, parts))
            if origin[2] < 1:
                raise ValueError("native batch number must be positive")
        elif kind in {"CHART", "GOLD120"} and len(parts) == 8 and meta is not None:
            logged_at, left, right = map(_time, parts[:3])
            candle = Candle(left, right, *map(_decimal, parts[3:]))
            if kind == "CHART" and logged_at == left:
                chart.append(candle)
                last_chart = candle
            elif (kind == "GOLD120" and meta[0]=="TVC:GOLD" and meta[1]=="60"
                  and last_chart is not None and logged_at==last_chart.start
                  and last_chart.start <= right <= last_chart.end):
                remote.append(candle)
            else:
                raise ValueError("unmatched emission bar or future observation")
        elif kind == "END" and len(parts) == 4 and meta is not None:
            end = tuple(map(_time, parts))
        else:
            raise ValueError("unknown, duplicate, or out of sequence native record")
    if meta is None or end is None or not chart:
        raise ValueError("missing native metadata, chart rows or end marker")
    # These windows select physical bars by opening time. An authentic peer
    # can close after the window boundary when sessions differ.
    n, m, start, stop = end
    if n != len(chart) or m != len(remote) or not all(start <= b.start < stop for b in chart):
        raise ValueError("batch count or observation window mismatch")
    if origin is not None and (origin[0] > chart[0].start or (origin[1]==0 and origin[0]!=chart[0].start)):
        raise ValueError("capture origin does not agree with first chart row")
    return NativeBatch(start, stop, meta, _validated_bars(chart, _interval(meta[1])),
                       _validated_bars(remote, _interval("120")), digest, source_sha256, origin)


def combine_batches(batches, *, expected_chart_opens=None):
    """Join ordered adjacent capture windows without resetting state or filling gaps.

    Remote bars may start before the capture window; they are emitted on the
    chart bar at which confirmation was observed. Do not trim those bars.
    """
    batches=tuple(batches)
    if not batches:
        raise ValueError("empty archive")
    a=batches[0]
    if any((b.source_sha256, b.metadata)!=(a.source_sha256,a.metadata) for b in batches):
        raise ValueError("capture source or symbol settings changed across batches")
    if any(b.start != prev.end for prev,b in zip(batches,batches[1:])):
        raise ValueError("capture windows must be adjacent in provided order")
    indexed = a.origin is not None
    if any((b.origin is not None)!=indexed for b in batches):
        raise ValueError("cannot mix indexed and unindexed captures")
    if indexed:
        for x,y in zip(batches,batches[1:]):
            if y.origin!=(x.origin[0],x.origin[1]+len(x.chart),x.origin[2]+1):
                raise ValueError("native bar index or origin is discontinuous")
    chart = _validated_bars(tuple(c for b in batches for c in b.chart), _interval(a.metadata[1]))
    requested = _validated_bars(tuple(c for b in batches for c in b.requested), _interval("120"))
    if expected_chart_opens is not None and tuple(expected_chart_opens) != tuple(c.start for c in chart):
        raise ValueError("observed chart timestamps differ from independent expected timeline")
    return ContextArchive(chart, requested, tuple(b.raw_sha256 for b in batches), a.source_sha256,
                          a.metadata, expected_chart_opens is not None, indexed and a.origin[1]==0)
