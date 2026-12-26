"""Offline Binance spot archive adapter for the 3-minute scenario study."""

import csv
import io
from datetime import datetime, timezone
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile

from market_data import Dataset, MarketBar
from pine_runtime import Bar, PineRuntime


def read_days(folder, symbol, minutes, dates):
    result, buys = [], []
    for date in dates:
        name = f"{symbol}-{minutes}m-{date}"
        path = Path(folder) / (name + ".zip")
        digest = Path(str(path) + ".CHECKSUM").read_text().split()[0]
        if sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError("archive checksum mismatch")
        start = int(
            datetime.strptime(date, "%Y-%m-%d").replace(tzinfo=timezone.utc).timestamp() * 1000
        )
        step = minutes * 60000
        with ZipFile(path) as archive:
            if archive.getinfo(name + ".csv").file_size > 2000000:
                raise ValueError("oversize daily data")
            with archive.open(name + ".csv") as raw:
                rows = list(csv.reader(io.TextIOWrapper(raw)))
        if len(rows) != 1440 // minutes:
            raise ValueError("short day")
        for i, r in enumerate(rows):
            at = start + i * step
            if (
                int(r[0]) != at * 1000
                or int(r[6]) + 1 != (at + step) * 1000
                or result
                and result[-1].time_close != at
            ):
                raise ValueError("bad microsecond grid")
            bar = Bar(at, at + step, *map(float, r[1:6]))
            if not (
                0
                < bar.low
                <= min(bar.open, bar.close)
                <= max(bar.open, bar.close)
                <= bar.high
                < float("inf")
                and 0 <= float(r[9]) <= bar.volume < float("inf")
            ):
                raise ValueError("invalid trade or price")
            result.append(bar)
            buys.append(float(r[9]))
    return result, buys


def aggregate(bars, n):
    for i in range(0, len(bars) - n + 1, n):
        s = bars[i : i + n]
        ohlcv = (
            s[0].open,
            max(x.high for x in s),
            min(x.low for x in s),
            s[-1].close,
            sum(x.volume for x in s),
        )
        if isinstance(s[0], MarketBar):
            yield MarketBar(s[0].time, *ohlcv, s[-1].close_time)
        else:
            yield Bar(s[0].time, s[-1].time_close, *ohlcv)


def dataset(bars, frame):
    def utc(ms):
        return datetime.fromtimestamp(ms / 1000, timezone.utc)

    return Dataset(
        tuple(
            MarketBar(utc(x.time), x.open, x.high, x.low, x.close, x.volume, utc(x.time_close))
            for x in bars
        ),
        dict(
            provider="binance",
            symbol="BTCUSDT",
            timeframe=frame,
            price_basis="last_trade",
            provenance="binance_spot_daily_archive",
        ),
    )


def ahv10(folder, dates, source):
    """Private research variant only. No source, fills or credentials sent anywhere."""
    if (
        sha256(source).hexdigest()
        != "b4030470719e73f66b88377eeb6695fe7d9dea344859d44f1831d66c5541dddf"
    ):
        raise ValueError("different AHV10 variant")
    chart, _ = read_days(folder, "BTCUSDT", 3, dates)
    peer, _ = read_days(folder, "ETHUSDT", 3, dates)
    symbol = "BINANCE:BTCUSDT"
    feeds = {
        (symbol, frame): tuple(aggregate(chart, n))
        for frame, n in (("3", 1), ("15", 5), ("60", 20), ("D", 480))
    }
    feeds["BINANCE:ETHUSDT", "3"] = peer
    engine = PineRuntime(
        source.decode(),
        inputs={"الفريم الأكبر 1": "15"},
        observed_feeds=feeds,
        chart_standard=True,
        chart_symbol=symbol,
        chart_timeframe="3",
        symbol_type="crypto",
        symbol_mintick=0.01,
        exchange_timezone="UTC",
        symbol_pointvalue=1,
        right_visible_bar_time=chart[0].time,
        audit_strategy=True,
        allow_future=False,
    )
    fills = []
    for i, x in enumerate(chart):
        engine.step(x)
        for f in engine.last_strategy_receipt.post_fill.fills:
            fills.append((i, f.action, f.side, str(f.price), str(f.quantity)))
    return fills
