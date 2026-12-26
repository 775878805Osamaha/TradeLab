"""Compare independently calculated indicators against TA-Lib (not Pine parity).

Prices enter as market_data binary64 values. Results preserve explicit warm-up
None entries, never silently discard candles, and use the declared isclose
tolerances after timestamps are matched exactly in UTC. Nonfinite input and
output after warm-up are errors, rather than evidence of agreement.
"""

import argparse
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import json
import math
from pathlib import Path
from time import perf_counter

from market_data import load_dataset

INDICATORS = ("SMA", "EMA", "RSI", "ATR", "WMA", "ROC", "DEMA", "TEMA", "WILLR", "KAMA")
ABS_TOL = 1e-9
REL_TOL = 1e-12


@dataclass(frozen=True)
class IndicatorPoint:
    open_time: datetime
    value: float | None


@dataclass(frozen=True)
class Difference:
    index: int
    timestamp: str
    field: str
    expected: str | float | None
    observed: str | float | None


def _open_time(value):
    if not isinstance(value, datetime) or value.utcoffset() is None:
        raise ValueError("indicator candles require explicit timezone")
    return value.astimezone(timezone.utc)


def _strict_values(value):
    if value is None:
        return None
    if isinstance(value, bool) or not math.isfinite(value):
        raise ValueError("output must be finite or explicit warm-up None")
    return float(value)


def first_difference(expected, observed, *, abs_tol=ABS_TOL, rel_tol=REL_TOL):
    """Return the first UTC open-time, warm-up, numeric or length mismatch."""
    if any(not math.isfinite(t) or t < 0 for t in (abs_tol, rel_tol)):
        raise ValueError("tolerances must be finite and nonnegative")
    left = [(_open_time(p.open_time), _strict_values(p.value)) for p in expected]
    right = [(_open_time(p.open_time), _strict_values(p.value)) for p in observed]
    for values in (left, right):
        if any(a[0] >= b[0] for a, b in zip(values, values[1:])):
            raise ValueError("indicator timestamps must increase strictly")
        if values and any(a[1] is not None and b[1] is None for a, b in zip(values, values[1:])):
            raise ValueError("indicator null outside warm-up")
    for i, ((t, x), (u, y)) in enumerate(zip(left, right)):
        if t != u:
            return Difference(i, min(t, u).isoformat(), "open_time", t.isoformat(), u.isoformat())
        if x is None or y is None:
            if x != y:
                return Difference(i, t.isoformat(), "warmup", x, y)
        elif not math.isclose(x, y, abs_tol=abs_tol, rel_tol=rel_tol):
            return Difference(i, t.isoformat(), "value", x, y)
    if len(left) != len(right):
        i = min(len(left), len(right))
        t = (left if len(left) > len(right) else right)[i][0]
        return Difference(i, t.isoformat(), "length", str(len(left)), str(len(right)))
    return None


def _inputs(bars, name, period):
    if name not in INDICATORS:
        raise ValueError("unsupported indicator")
    if type(period) is not int or not 2 <= period <= 100000:
        raise ValueError("period must be an integer from 2 to 100000")
    times, high, low, close = [], [], [], []
    for bar in bars:
        t = _open_time(bar.time)
        if times and t <= times[-1]:
            raise ValueError("indicator timestamps must increase strictly")
        h, l, c = bar.high, bar.low, bar.close
        if not all(math.isfinite(x) and x > 0 for x in (h, l, c)) or not l <= c <= h:
            raise ValueError("invalid candle prices for indicator")
        times.append(t)
        high.append(h)
        low.append(l)
        close.append(c)
    return times, high, low, close


def _lookback(name, period):
    if name in ("SMA", "EMA", "WMA", "WILLR"):
        return period - 1
    if name in ("DEMA", "TEMA"):
        return (2 if name == "DEMA" else 3) * (period - 1)
    return period


def _native(data, name, period):
    times, high, low, close = data
    result = [None] * len(times)
    lookback = _lookback(name, period)
    if len(times) <= lookback:
        return tuple(IndicatorPoint(t, None) for t in times)
    if name == "SMA":
        running = math.fsum(close[:period])
        result[lookback] = running / period
        for i in range(period, len(times)):
            running += close[i] - close[i - period]
            result[i] = running / period
    elif name == "EMA":
        value = math.fsum(close[:period]) / period
        result[lookback] = value
        alpha = 2.0 / (period + 1)
        for i in range(period, len(times)):
            value += alpha * (close[i] - value)
            result[i] = value
    elif name == "WMA":
        denominator = period * (period + 1) / 2
        for i in range(lookback, len(close)):
            # Rebase long rolling sums to bound accumulated cancellation.
            if (i - lookback) % 128 == 0:
                window = close[i-period+1:i+1]
                total = math.fsum(window)
                weighted = math.fsum(k * v for k, v in enumerate(window, 1))
            else:
                weighted += period * close[i] - total
                total += close[i] - close[i-period]
            result[i] = weighted / denominator
    elif name == "ROC":
        for i in range(period, len(close)):
            result[i] = 100 * (close[i] / close[i-period] - 1)
    elif name in ("DEMA", "TEMA"):
        depth = 2 if name == "DEMA" else 3
        values = close
        for stage in range(1, depth + 1):
            start = (stage - 1) * (period - 1)
            points = _native((times[start:], (), (), values), "EMA", period)
            values = [p.value for p in points[period-1:]]
            weight = math.comb(depth, stage) * (-1)**(stage + 1)
            for i in range(lookback, len(close)):
                result[i] = (result[i] or 0.0) + weight * values[i-stage*(period-1)]
    elif name == "WILLR":
        from collections import deque
        peaks, troughs = deque(), deque()
        for i, price in enumerate(close):
            for queue, prices, sign in ((peaks, high, 1), (troughs, low, -1)):
                while queue and queue[0] <= i - period:
                    queue.popleft()
                while queue and sign * prices[queue[-1]] <= sign * prices[i]:
                    queue.pop()
                queue.append(i)
            if i >= lookback:
                top, bottom = high[peaks[0]], low[troughs[0]]
                result[i] = -100 * (top - price) / (top - bottom) if top > bottom else 0.
    elif name == "KAMA":
        value = close[period-1]
        distance = math.fsum(abs(close[k]-close[k-1]) for k in range(1, period+1))
        for i in range(period, len(close)):
            if i > period:
                distance += abs(close[i]-close[i-1]) - abs(close[i-period]-close[i-period-1])
            ratio = min(1., abs(close[i]-close[i-period])/distance) if distance > 1e-14 else 1.
            value += ((2/31 + ratio * (2/3 - 2/31)) ** 2) * (close[i] - value)
            result[i] = value
    elif name == "RSI":
        changes = [b - a for a, b in zip(close, close[1:])]
        gain = math.fsum(max(x, 0.0) for x in changes[:period]) / period
        loss = math.fsum(max(-x, 0.0) for x in changes[:period]) / period
        for i in range(period, len(times)):
            if i > period:
                x = changes[i - 1]
                gain = ((period - 1) * gain + max(x, 0.0)) / period
                loss = ((period - 1) * loss + max(-x, 0.0)) / period
            # TA-Lib's TA_IS_ZERO threshold on the sum of Wilder means.
            result[i] = 100.0 * (gain / (gain + loss)) if gain + loss >= 1e-14 else 0.0
    else:
        tr = [max(h - l, abs(h - c), abs(l - c)) for h, l, c in zip(high[1:], low[1:], close)]
        value = math.fsum(tr[:period]) / period
        result[lookback] = value
        for i in range(period + 1, len(times)):
            value = ((period - 1) * value + tr[i - 1]) / period
            result[i] = value
    return tuple(IndicatorPoint(t, _strict_values(x)) for t, x in zip(times, result))


def native_indicator(bars, name, period):
    """Independent implementations of TA-Lib default seeding conventions."""
    return _native(_inputs(bars, name, period), name, period)


def _reference(data, name, period):
    import numpy
    import talib

    if talib.get_compatibility() != 0 or (
        name in ("EMA", "DEMA", "TEMA", "KAMA", "ATR", "RSI") and
        talib.get_unstable_period("EMA" if name in ("DEMA", "TEMA") else name) != 0
    ):
        raise RuntimeError("TA-Lib reference requires default compatibility and zero unstable period")
    times, high, low, close = data
    if not times:
        return ()
    inputs = (high, low, close) if name in ("ATR", "WILLR") else (close,)
    arrays = [numpy.asarray(x, dtype=numpy.float64) for x in inputs]
    actual = getattr(talib, name)(*arrays, timeperiod=period)
    lookback = _lookback(name, period)
    result = []
    for i, (t, value) in enumerate(zip(times, actual, strict=True)):
        if math.isnan(value) and i < lookback:
            result.append(IndicatorPoint(t, None))
        else:
            result.append(IndicatorPoint(t, _strict_values(value)))
    return tuple(result)


def talib_indicator(bars, name, period):
    return _reference(_inputs(bars, name, period), name, period)


def run_reference(dataset, *, period=14):
    import numpy
    import talib

    start = perf_counter()
    rows = {}
    before = perf_counter()
    for name in INDICATORS:
        data = _inputs(dataset.bars, name, period)
        reference = _reference(data, name, period)
        independent = _native(data, name, period)
        difference = first_difference(reference, independent)
        compared = sum(point.value is not None for point in reference)
        rows[name] = {
            "status": "different" if difference else "match" if compared else "insufficient_bars",
            "compared": compared,
            "warmup": len(reference) - compared,
            "first_difference": asdict(difference) if difference else None,
        }
    return {
        "inputs_sha256": dataset.receipt["sha256"], "bars": len(dataset.bars),
        "period": period, "absolute_tolerance": ABS_TOL, "relative_tolerance": REL_TOL,
        "reference": f"TA-Lib {talib.__version__}", "numpy": numpy.__version__,
        "scope": "local_indicator_math_only_not_tradingview_or_pine",
        "indicators": rows, "comparison_ms": (perf_counter() - before) * 1000,
        "elapsed_ms": (perf_counter() - start) * 1000,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--period", type=int, default=14)
    args = parser.parse_args()
    report = run_reference(load_dataset(args.csv, args.manifest), period=args.period)
    print(json.dumps(report, indent=2, allow_nan=False))
    return 0 if all(row["status"] == "match" for row in report["indicators"].values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
