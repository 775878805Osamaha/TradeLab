"""Validate a P12ORDER Pine Logs export against independently supplied OHLC.

The caller must pin the script, effective Properties and data provenance
outside this function. Native OPEN state is compared, not invented order
activation timestamps or inferred intrabar tick times.
"""
from __future__ import annotations

import csv
import io
from dataclasses import dataclass
from decimal import Decimal
from hashlib import sha256

from pine_price_orders import HistoricalBar
from pine_strategy import PineBroker, StrategyConfig

D = Decimal


@dataclass(frozen=True)
class ChartBar:
    time_ms: int
    close_ms: int
    prices: HistoricalBar

    def __post_init__(self):
        if (type(self.time_ms) is not int or type(self.close_ms) is not int
                or not 0 < self.time_ms < self.close_ms <= 10**16
                or not isinstance(self.prices, HistoricalBar)):
            raise ValueError("invalid independent chart bar")


@dataclass(frozen=True)
class ProbeInputs:
    symbol: str
    timeframe: str
    tick_size: D
    point_value: D
    kind: str
    direction: str
    qty: D
    stop: D | None = None
    limit: D | None = None
    cancel_after: int | None = None

    def __post_init__(self):
        if self.kind not in {"limit", "stop", "stop_limit"} or self.direction not in {"long", "short"}:
            raise ValueError("invalid independent probe order type or direction")
        if not self.symbol or not self.timeframe:
            raise ValueError("missing independent symbol/timeframe")
        if ((self.limit is not None) != (self.kind in {"limit", "stop_limit"})
                or (self.stop is not None) != (self.kind in {"stop", "stop_limit"})):
            raise ValueError("independent levels do not agree with order type")
        for v in (self.tick_size, self.point_value, self.qty, self.stop, self.limit):
            if v is not None and (type(v) is not D or not v.is_finite() or v <= 0):
                raise ValueError("independent price-order inputs must be positive Decimals")
        if any(x is None for x in (self.tick_size, self.point_value, self.qty)):
            raise ValueError("missing independent tick, value or quantity")
        if self.cancel_after is not None and (type(self.cancel_after) is not int or self.cancel_after < 1):
            raise ValueError("invalid cancellation boundary")


def _int(s):
    if not s or not s.isascii() or not s.isdecimal() or len(s) > 16:
        raise ValueError("invalid integer in P12ORDER export")
    return int(s)


def _num(s):
    if not s or len(s) > 96:
        raise ValueError("invalid decimal in P12ORDER export")
    try:
        value = D(s)
    except ArithmeticError as exc:
        raise ValueError("invalid decimal in P12ORDER export") from exc
    if not value.is_finite() or (value and abs(value.adjusted()) > 18):
        raise ValueError("invalid decimal in P12ORDER export")
    return value


def _maybe(s, fn=_num):
    if s.lower() in {"na", "nan"}:
        return None
    return fn(s)


def compare_native(raw: bytes, *, expected: ProbeInputs, bars, expected_sha256=None,
                   limit_verification_ticks=0):
    bars = tuple(bars)
    if (not 2 <= len(bars) <= 31
            or any(not isinstance(b, ChartBar) or b.prices.index != i for i, b in enumerate(bars))
            or any(a.close_ms > b.time_ms for a, b in zip(bars, bars[1:]))
            or expected.cancel_after is not None and expected.cancel_after >= len(bars)):
        raise ValueError("invalid independent bar scope")
    digest = sha256(raw).hexdigest()
    if expected_sha256 is not None and digest != expected_sha256:
        raise ValueError("raw native log hash mismatch")
    lines = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    if lines.fieldnames != ["Date", "Message"]:
        raise ValueError("expected Pine Logs Date,Message format")
    submit = end = None
    records = []
    cancels = []
    for row in lines:
        if set(row) != {"Date", "Message"} or not all(row.values()):
            raise ValueError("malformed native CSV row")
        fields = row["Message"].split("|")
        if fields[0] != "P12ORDER":
            continue
        if end is not None or len(fields) < 2:
            raise ValueError("unexpected records after END or truncated P12ORDER row")
        kind, parts = fields[1], fields[2:]
        if kind == "SUB" and submit is None and len(parts) == 13:
            anchor, native_i, time, symbol, tf, tick, point, typ, side, q, limit, stop, rest = parts
            if ((_int(time), symbol, tf, _num(tick), _num(point), typ, side, _num(q),
                    _maybe(limit), _maybe(stop), _int(rest)) !=
                (bars[0].time_ms, expected.symbol, expected.timeframe, expected.tick_size,
                 expected.point_value, expected.kind, expected.direction, expected.qty,
                 expected.limit, expected.stop, len(bars) - 1)
                    or not 0 < _int(anchor) <= bars[0].time_ms):
                raise ValueError("native submission differs from the independent setup")
            submit = (_int(anchor), _int(native_i))
        elif kind == "BAR" and submit is not None and len(parts) == 11:
            i, time, close_time, o, h, l, c, ft, px, q, fee = parts
            k = _int(i)
            if k != len(records) or k >= len(bars):
                raise ValueError("missing or duplicate native BAR")
            b = bars[k]
            if (_int(time), _int(close_time), *map(_num, (o, h, l, c))) != (
                    b.time_ms, b.close_ms, b.prices.open, b.prices.high, b.prices.low, b.prices.close):
                raise ValueError(f"native OHLC differs on index {k}")
            observed = (_maybe(ft, _int), _maybe(px), _maybe(q), _maybe(fee))
            if any(x is None for x in observed) != all(x is None for x in observed):
                raise ValueError("partially absent native OPEN state")
            records.append(observed)
        elif kind == "CANCEL" and submit is not None and len(parts) == 1:
            relative = _int(parts[0])
            if relative != len(records):
                raise ValueError("cancel recorded outside the corresponding evaluation")
            cancels.append(relative)
        elif kind == "END" and submit is not None and len(parts) == 1:
            end = _int(parts[0])
        else:
            raise ValueError("unknown or malformed P12ORDER row")
    if (submit is None or len(bars) != end or len(records) != len(bars)
            or cancels != ([] if expected.cancel_after is None else [expected.cancel_after])):
        raise ValueError("incomplete native log or unexpected cancellation")
    b = PineBroker(StrategyConfig(initial_capital=100_000_000, tick_size=expected.tick_size,
                                  point_value=expected.point_value, commission_percent=D(".25"),
                                  slippage_ticks=2, limit_verification_ticks=limit_verification_ticks))
    first_fill = None
    differences = []
    for chart, native in zip(bars, records):
        bar = chart.prices
        f = b.on_bar_open(bar.index, bar.open, high=bar.high, low=bar.low, close=bar.close)
        b.mark_close(bar.index, bar.close)
        if f is not None:
            first_fill = chart
        if first_fill is None:
            if native != (None, None, None, None):
                differences.append((bar.index, "unexpected_native_position"))
        else:
            time, px, qty, fee = native
            if (time is None or not first_fill.time_ms <= time < first_fill.close_ms
                    or px != b.position_avg_price or qty != b.position_size
                    or fee is None or abs(fee - b.paid_fees) > D(".00000000005")):
                differences.append((bar.index, "native_entry_state"))
        if bar.index == 0:
            b.entry("P12", expected.direction, expected.qty, limit=expected.limit, stop=expected.stop)
        if bar.index in cancels:
            b.cancel("P12")
        b.on_bar_close(bar.index, bar.close)
    return {"raw_sha256": digest, "loaded_origin_ms": submit[0], "native_first_bar_index": submit[1],
            "compared_bars": len(bars), "differences": tuple(differences),
            "local_fills": b.fills, "native_states": tuple(records)}
