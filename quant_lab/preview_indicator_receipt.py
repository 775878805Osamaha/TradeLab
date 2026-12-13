"""Compare an owner-supplied TradingView Pine log to independent full-origin OHLCV.

The comparator proves equivalence only for a pinned capture. It cannot attest
that a CSV was actually exported by TradingView or qualify other settings.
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

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime
from pine_weighted_ta_receipt import _decode, _integer, _number, _same

MARKER = "OMXPI48"
PROBE_SHA256 = "413e0a79bf8ec9f37864c8028d8bd83b041635c96b811368047bfc336aa95fdf"
CORE_END = "// ----- TradingView-only observer -----"
COLUMNS = ["time_ms", "time_close_ms", "open", "high", "low", "close", "volume"]
FIELDS = (
    "EMA20", "SMA20", "WMA20", "Supertrend", "SupertrendDirection",
    "BBBasis", "BBUpper", "BBLower", "RSI14", "MACD", "MACDSignal",
    "MACDHistogram", "DIPlus", "DIMinus", "ADX", "ATR14",
    "StochasticK", "StochasticD", "Volume", "ExplicitAnchorVWAP",
)
GROUPS = {
    "EMA": (0,), "SMA": (1,), "WMA": (2,), "Supertrend": (3, 4),
    "Bollinger": (5, 6, 7), "RSI": (8,), "MACD": (9, 10, 11),
    "DMI": (12, 13, 14), "ADX": (14,), "ATR": (15,),
    "Stochastic": (16, 17), "Volume": (18,), "explicit-anchor VWAP": (19,),
}
_INPUT_TOL = Decimal("0.000000000051")
_OUTPUT_TOL = Decimal("0.00000001")
_MAX_BYTES = 8 * 1024 * 1024
_MAX_HISTORY = 10_000
_MAX_CAPTURE = 256
_SYMBOL = re.compile(r"[A-Z][A-Z0-9_.-]{0,24}:[A-Z0-9][A-Z0-9_.-]{0,65}\Z")


@dataclass(frozen=True)
class Scope:
    symbol: str
    timeframe_minutes: int
    first_loaded_ms: int
    start_ms: int
    end_ms: int

    def __post_init__(self):
        if (type(self.symbol) is not str or not _SYMBOL.fullmatch(self.symbol)
                or type(self.timeframe_minutes) is not int
                or not 1 <= self.timeframe_minutes < 1440
                or any(type(i) is not int or not 0 < i < 10**16
                       for i in (self.first_loaded_ms, self.start_ms, self.end_ms))):
            raise ValueError("invalid continuous intraday capture identity")
        if (any(i % self.width for i in (self.first_loaded_ms, self.start_ms, self.end_ms))
                or not 64 <= (self.start_ms - self.first_loaded_ms) // self.width
                or not 32 <= self.expected_rows <= _MAX_CAPTURE
                or (self.end_ms - self.first_loaded_ms) // self.width > _MAX_HISTORY):
            raise ValueError("expected UTC-aligned full origin, >=64 warmup bars and 32..256 capture rows")

    @property
    def width(self):
        return self.timeframe_minutes * 60_000

    @property
    def expected_rows(self):
        return (self.end_ms - self.start_ms) // self.width


def _feed(raw, scope):
    reader = csv.reader(io.StringIO(_decode(raw), newline=""), strict=True)
    if next(reader, None) != COLUMNS:
        raise ValueError("expected independently exported closed OHLCV CSV")
    expected = scope.first_loaded_ms
    for row in reader:
        if len(row) != 7 or expected >= scope.end_ms:
            raise ValueError("bad independent OHLCV shape or extent")
        t, end = map(_integer, row[:2])
        o, h, l, c, v = prices = tuple(_number(x) for x in row[2:])
        if (t != expected or end != t + scope.width
                or l <= 0 or l > min(o, c) or h < max(o, c) or v < 0):
            raise ValueError("independent OHLCV has a missing/extra bar or invalid price geometry")
        yield t, end, prices
        expected = end
    if expected != scope.end_ms:
        raise ValueError("independent OHLCV does not cover full origin through capture end")


def _messages(raw, mode):
    text = _decode(raw)
    if mode == "exported_logs_csv":
        reader = csv.reader(io.StringIO(text, newline=""), strict=True)
        if next(reader, None) != ["Date", "Message"]:
            raise ValueError("expected Pine Logs Date,Message CSV")
        for row in reader:
            if len(row) != 2 or not all(row):
                raise ValueError("malformed Pine Logs row")
            if row[1].startswith(MARKER):
                yield row[1]
    elif mode in ("operator_transcription", "synthetic_control"):
        for row in text.splitlines():
            if not row.startswith(MARKER + "|"):
                raise ValueError("expected one complete probe message per line")
            yield row
    else:
        raise ValueError("unrecognized evidence mode")


def compare(*, scope, raw_logs, bars, probe, mode, logs_sha256, bars_sha256):
    if type(scope) is not Scope:
        raise ValueError("explicit capture scope required")
    for raw in (raw_logs, bars, probe):
        if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
            raise ValueError("missing or oversized input")
    digests = dict(logs=sha256(raw_logs).hexdigest(), bars=sha256(bars).hexdigest(),
                   probe=sha256(probe).hexdigest())
    if digests != {"logs": logs_sha256, "bars": bars_sha256, "probe": PROBE_SHA256}:
        raise ValueError("source SHA-256 pin mismatch")
    core, separator, _observer = probe.decode("utf-8").partition(CORE_END)
    if not separator:
        raise ValueError("missing probe observer separator")
    runtime = PineRuntime(core)
    messages = iter(_messages(raw_logs, mode))
    matches = dict.fromkeys(FIELDS, 0)
    divergences = dict.fromkeys(FIELDS, 0)
    first = None
    count = 0
    for i, (t, end, prices) in enumerate(_feed(bars, scope)):
        tick = runtime.step(Bar(t, end, *map(float, prices)))
        if tuple(title for title, _ in tick.plots) != FIELDS:
            raise ValueError("local probe schema differs")
        if t < scope.start_ms:
            continue
        text = next(messages, None)
        parts = text.split("|") if text else ()
        if len(parts) != 13 + len(FIELDS) or list(parts[:3]) != [
                MARKER, scope.symbol, str(scope.timeframe_minutes)]:
            raise ValueError(f"missing or unexpected probe row at {t}")
        if (tuple(map(_integer, parts[3:7])) != (scope.first_loaded_ms, t, end, i)
                or parts[7] != ("true" if i % 32 == 2 else "false")):
            raise ValueError(f"native origin, order, close time, index or anchor differs at {t}")
        if not all(_same(a, _number(b), _INPUT_TOL)
                   for a, b in zip(prices, parts[8:13], strict=True)):
            raise ValueError(f"native OHLCV differs from independent source at {t}")
        for (name, estimate), encoded in zip(tick.plots, parts[13:], strict=True):
            observed = _number(encoded, True)
            tol = Decimal(0) if name == "SupertrendDirection" else _OUTPUT_TOL
            if _same(estimate, observed, tol):
                matches[name] += 1
            else:
                divergences[name] += 1
                if first is None:
                    first = dict(time_ms=t, field=name, kind="na-mask"
                                 if estimate is None or observed is None else "value",
                                 local=estimate, supplied=None if observed is None else str(observed))
        count += 1
    if count != scope.expected_rows or next(messages, None) is not None:
        raise ValueError("native probe coverage differs")
    return dict(scope=asdict(scope), mode=mode, sha256=digests, rows=count,
                matched_by_field=matches, divergent_by_field=divergences,
                group_matches={name: all(divergences[FIELDS[i]] == 0 for i in indexes)
                               for name, indexes in GROUPS.items()},
                first_divergence=first, matches=first is None,
                provenance_attested=False, tradingview_equivalence_qualified=False)


def _read(path):
    with path.open("rb") as f:
        result = f.read(_MAX_BYTES + 1)
    if len(result) > _MAX_BYTES:
        raise ValueError("oversized file")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for item in ("logs", "bars", "probe", "scope"):
        parser.add_argument("--" + item, type=Path, required=True)
    for item in ("logs-sha256", "bars-sha256"):
        parser.add_argument("--" + item, required=True)
    parser.add_argument("--mode", choices=("exported_logs_csv", "operator_transcription",
                                          "synthetic_control"), required=True)
    a = parser.parse_args()
    try:
        receipt = compare(scope=Scope(**json.loads(_read(a.scope))), raw_logs=_read(a.logs),
                          bars=_read(a.bars), probe=_read(a.probe), mode=a.mode,
                          logs_sha256=a.logs_sha256, bars_sha256=a.bars_sha256)
    except (OSError, TypeError, ValueError, PineError, csv.Error, ArithmeticError) as exc:
        parser.exit(2, f"invalid capture: {exc}\n")
    print(json.dumps(receipt, sort_keys=True, indent=2, allow_nan=False))
    return 0 if receipt["matches"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
