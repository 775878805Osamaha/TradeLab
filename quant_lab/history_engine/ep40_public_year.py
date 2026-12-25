"""Offline reconciliation of the public 2025 BTC spot witness, independent of any strategy.

Only Binance Spot REST klines (milliseconds, 12 fields, UTC, without a header).
The two canonical 1m hashes were recorded in the separate December 13 witness.
No database, holdout or strategy is opened. Exports are published only after
both pins pass. One output record represents exactly three *closed* minutes.
"""
import argparse
from decimal import Decimal, localcontext
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryFile

from .backtest import _digest, _digest_market_row
from .binance_archive import _positive_decimal, _uint
from .schema import Candle, _row, update_row_digest

START = 1735689600000
COUNT = 525600
YEAR_PIN = "1a058d8fa8d83797576abcf831423113b1e1f874601016d7bf8eb0eecfcfa8f4"
MARKET_PIN = "035724da083ae2bf664f94988b505dfe0261b5c1420e8acf94985347aa94c7d5"


def _minutes(source):
    for n in range(COUNT):
        line = source.readline(1025)
        fields = line.rstrip(b"\r\n").split(b",")
        if len(line) > 1024 or len(fields) != 12:
            raise ValueError(f"missing or malformed minute {n}")
        t = START + n * 60000
        if _uint(fields[0]) != t or _uint(fields[6]) != t + 59999:
            raise ValueError(f"unexpected minute boundary {n}")
        values = [_positive_decimal(v, permit_zero=i == 5)
                  for i, v in enumerate(fields[1:6], 1)]
        _uint(fields[8])
        quote, taker_base, taker_quote, _ = [
            _positive_decimal(fields[i], permit_zero=True) for i in (7,9,10,11)]
        if Decimal(taker_base) > Decimal(values[-1]) or Decimal(taker_quote) > Decimal(quote):
            raise ValueError(f"taker volume exceeds total at minute {n}")
        yield _row((t, t + 60000, *values), 60000)
    if source.read(1):
        raise ValueError("extra data after the year")


def _three(a, b, c):
    if a.open_ms % 180000 or a.end_ms != b.open_ms or b.end_ms != c.open_ms:
        raise ValueError("non-contiguous 3m inputs")
    if any(v.end_ms - v.open_ms != 60000 for v in (a,b,c)):
        raise ValueError("expected 1m inputs")
    # Binance Spot REST volume is an exact non-negative fixed-point string.
    with localcontext() as context:
        context.prec = 132
        v = sum(Decimal(x.volume) for x in (a,b,c))
    volume = format(v, "f")
    if "." in volume:
        volume = volume.rstrip("0").rstrip(".")
    return Candle(a.open_ms, c.end_ms, a.open, max(a.high,b.high,c.high,key=Decimal),
                  min(a.low,b.low,c.low,key=Decimal), c.close, volume)


def verify(source, export=None):
    venue, market, m3 = sha256(), sha256(b"historical-candle-v1\n"), sha256()
    _digest(market, ("binance","BTCUSDT",60000))
    group = []
    n = 0
    with TemporaryFile() as spool:
        for candle in _minutes(source):
            update_row_digest(venue, candle)
            _digest_market_row(market, candle)
            group.append(candle)
            if len(group) == 3:
                bar = _three(*group)
                update_row_digest(m3, bar)
                if export is not None:
                    spool.write((",".join(map(str,bar))+"\n").encode("ascii"))
                group.clear()
                n += 1
        if group or n != 175200 or venue.hexdigest() != YEAR_PIN or market.hexdigest() != MARKET_PIN:
            raise ValueError("2025 BTC spot witness mismatch")
        if export is not None:
            spool.seek(0)
            with Path(export).open("xb") as out:
                while data := spool.read(65536):
                    out.write(data)
    return dict(symbol="BTCUSDT", venue="binance-spot", minutes=COUNT, three_minutes=n,
                rows_sha256=venue.hexdigest(), market_sha256=market.hexdigest(),
                m3_rows_sha256=m3.hexdigest(), start_utc_ms=START, exclusive_end_utc_ms=START+COUNT*60000)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("public_rest_csv", type=Path)
    parser.add_argument("--export-3m", type=Path, help="new file, columns start,end-exclusive,O,H,L,C,V")
    args = parser.parse_args()
    with args.public_rest_csv.open("rb") as src:
        print(json.dumps(verify(src, args.export_3m), indent=2))
