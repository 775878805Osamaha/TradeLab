"""Run the local Pine engine on the exact confirmed OHLCV from a public CSV.

Offline preparation for numerical qualification, not proof of the input's
provenance or of TradingView parity. Never reads or reuses reference plots.
"""
from __future__ import annotations

import argparse
import csv
from io import StringIO
from math import isfinite
from pathlib import Path

from pine_runtime import Bar, PineRuntime

from .qualify_preview34_indicators import BAR_FIELDS, FIELDS, read_csv

SYMBOLS = ("BINANCE:BTCUSDT", "BINANCE:ETHUSDT")
MINUTES = (1, 3, 5, 15, 30, 60, 240)
DAY_MS = 86_400_000
# Matches the preview's local default expressions. Session VWAP is a candidate
# for these 24h Spot feeds only: do not infer breaks, calendars, or DST.
SOURCE = '''//@version=6
indicator("TradeLab independent local candidate")
[fast, signal, hist] = ta.macd(close, 12, 26, 9)
[trend, direction] = ta.supertrend(3.0, 10)
[positive, negative, strength] = ta.dmi(14, 14)
[basis, upper, lower] = ta.bb(close, 20, 2.0)
lo = ta.lowest(low, 14)
hi = ta.highest(high, 14)
raw = hi == lo ? na : 100.0 * (close - lo) / (hi - lo)
k = ta.sma(raw, 3)
d = ta.sma(k, 3)
bool utcOpen = time % 86400000 == 0
plot(ta.ema(close, 20), "ema")
plot(ta.sma(close, 20), "sma")
plot(ta.wma(close, 20), "wma")
plot(ta.rsi(close, 14), "rsi")
plot(fast, "macd")
plot(signal, "macd_signal")
plot(hist, "macd_hist")
plot(trend, "supertrend")
plot(direction, "supertrend_direction")
plot(ta.atr(14), "atr")
plot(strength, "adx")
plot(positive, "di_plus")
plot(negative, "di_minus")
plot(basis, "bb_basis")
plot(upper, "bb_upper")
plot(lower, "bb_lower")
plot(ta.vwap((high + low + close) / 3.0, utcOpen), "vwap")
plot(volume, "volume_plot")
plot(k, "stoch_k")
plot(d, "stoch_d")
'''


def build_candidate(path: Path, symbol: str, minutes: int) -> str:
    if symbol not in SYMBOLS or type(minutes) is not int or minutes not in MINUTES:
        raise ValueError("only the approved Binance Spot symbols and intraday periods qualify")
    duration = minutes * 60_000
    rows, _ = read_csv(path, ())
    if not rows:
        raise ValueError("at least one confirmed bar is required")
    # Validate the entire input before constructing an engine or output file.
    previous = None
    for timestamp, values, _ in rows:
        o, h, low, c, v = values
        if timestamp % duration or (previous is not None and timestamp - previous != duration):
            raise ValueError("gap or UTC alignment mismatch; no synthetic bars are inserted")
        if min(o, h, low, c) <= 0 or v < 0 or low > min(o, c) or h < max(o, c):
            raise ValueError("invalid Spot OHLCV")
        previous = timestamp
    out = StringIO(newline="")
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(("utc_open_ms", "confirmed", *BAR_FIELDS, *FIELDS))
    engine = PineRuntime(SOURCE, chart_symbol=symbol, chart_timeframe=str(minutes),
                         exchange_timezone="UTC", allow_future=False)
    for timestamp, bar, _ in rows:
        tick = engine.step(Bar(timestamp, timestamp + duration, *map(float, bar)))
        plots = dict(tick.plots)
        if (len(tick.plots) != len(FIELDS) or set(plots) != set(FIELDS)
                or not all(x is None or (type(x) in (int, float) and isfinite(x))
                           for x in plots.values())):
            raise ValueError("engine did not return the exact candidate series")
        writer.writerow((timestamp, 1, *bar, *(plots[name] for name in FIELDS)))
    return out.getvalue()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("public_csv", type=Path)
    parser.add_argument("new_candidate_csv", type=Path)
    parser.add_argument("--symbol", required=True, choices=SYMBOLS)
    parser.add_argument("--minutes", required=True, type=int, choices=MINUTES)
    args = parser.parse_args()
    try:
        payload = build_candidate(args.public_csv, args.symbol, args.minutes)
        with args.new_candidate_csv.open("x", encoding="utf-8", newline="") as stream:
            stream.write(payload)
    except (OSError, ValueError) as exc:
        parser.exit(2, f"{'cannot open evidence or output already exists' if isinstance(exc, OSError) else str(exc)}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
