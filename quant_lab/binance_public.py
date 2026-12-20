"""Capture closed Binance Spot klines through CCXT, with no private methods."""
from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import re
import tempfile
import time

from market_data import BINANCE_FORMAT, BINANCE_FRAMES, EPOCH, FRAMES, Dataset, load_dataset

HOST = "https://data-api.binance.vision/api/v3"
PAGE_SIZE = 1000
MAX_BARS = 100_000


@dataclass(frozen=True)
class Snapshot:
    dataset: Dataset
    csv_path: Path
    manifest_path: Path


class PublicDataUnavailable(RuntimeError):
    """The public Spot source is not currently usable."""


def _epoch_ms(dt):
    if (not isinstance(dt, datetime) or dt.utcoffset() is None
            or dt.microsecond % 1000 or dt < EPOCH):
        raise ValueError("expected a nonnegative, timezone-aware millisecond timestamp")
    delta = dt - EPOCH
    return ((delta.days * 86400 + delta.seconds) * 1000 + delta.microseconds // 1000)


def _symbol(value, *, market_discovery=False):
    if not isinstance(value, str) or not value.isascii():
        raise ValueError("expected a Binance Spot symbol")
    normalized = value.strip().upper()
    # Keep the historical collector's admitted symbol profile unchanged.
    pattern = (r"(?:[A-Z0-9]{2,24}|[A-Z0-9]{1,20}/[A-Z0-9]{1,20})" if market_discovery
               else r"(?:[A-Z0-9]{5,24}|[A-Z0-9]{2,20}/[A-Z0-9]{2,20})")
    if not re.fullmatch(pattern, normalized):
        raise ValueError("expected a Binance Spot symbol, not a derivative alias")
    code = normalized.replace("/", "")
    if not (2 if market_discovery else 5) <= len(code) <= 24:
        raise ValueError("invalid Binance Spot symbol length")
    return normalized, code


def _retry_after(headers):
    try:
        vals = [v for k, v in (headers or {}).items() if k.lower() == "retry-after"]
        if len(vals) != 1:
            return None
        val = float(vals[0])
        return val if 0 <= val <= 30 else None
    except (AttributeError, ValueError, TypeError):
        return None


def _transport(timeout_ms):
    import sys
    from importlib.util import find_spec

    # CCXT opportunistically imports orjson even without its extra. Refuse
    # contaminated interpreters before constructing any network client.
    if "orjson" in sys.modules or find_spec("orjson") is not None:
        raise RuntimeError("isolated CCXT profile without orjson required")
    import ccxt
    from ccxt.base.exchange import json_parser
    if json_parser is not json:
        raise RuntimeError("standard JSON transport required")
    if ccxt.__version__ != "4.5.98":
        raise RuntimeError("use the validated CCXT version from requirements-binance.txt")
    exchange = ccxt.binance({"timeout": timeout_ms, "enableRateLimit": True})
    exchange.urls["api"]["public"] = HOST
    exchange.session.max_redirects = 0
    exchange.session.trust_env = False  # Never import .netrc auth or ambient HTTP proxies.

    # No credentials, derivative routing, endpoint overrides, or private calls.
    def call(resource, query):
        method = {
            "time": exchange.publicGetTime,
            "exchangeInfo": exchange.publicGetExchangeInfo,
            "klines": exchange.publicGetKlines,
            "ticker24hr": exchange.publicGetTicker24hr,
        }[resource]
        reason = "request rejected"
        for attempt in range(3):
            exchange.last_response_headers = None
            try:
                return method(query)
            except ccxt.RateLimitExceeded:
                reason = "rate limited"
                delay = _retry_after(exchange.last_response_headers)
                if delay is None or attempt == 2:
                    break
            except ccxt.DDoSProtection:
                reason = "provider protection response"
                break
            except (ccxt.RequestTimeout, ccxt.ExchangeNotAvailable, ccxt.NetworkError) as exc:
                reason = ("request timed out" if isinstance(exc, ccxt.RequestTimeout)
                          else "source unavailable" if isinstance(exc, ccxt.ExchangeNotAvailable)
                          else "network connection failed")
                if attempt == 2:
                    break
                delay = 1 << attempt
            except ccxt.BaseError:
                break
            time.sleep(delay)
        raise PublicDataUnavailable(f"Binance public Spot {resource}: {reason}")

    return call


def _market(call, normalized, code):
    reply = call("exchangeInfo", {"symbol": code})
    symbols = reply.get("symbols") if isinstance(reply, dict) else None
    row = symbols[0] if isinstance(symbols, list) and len(symbols) == 1 else None
    if (not isinstance(row, dict) or row.get("symbol") != code
            or row.get("status") != "TRADING" or row.get("isSpotTradingAllowed") is not True):
        raise ValueError("unsupported or inactive Binance Spot market")
    base, quote = row.get("baseAsset"), row.get("quoteAsset")
    if (not isinstance(base, str) or not isinstance(quote, str) or base + quote != code
            or "/" in normalized and normalized != f"{base}/{quote}"):
        raise ValueError("Binance market did not match the requested base/quote")
    # Current tick size is deliberately not imposed on historical rows:
    # exchanges can change lot or price filters over time.


def _acquire(call, symbol, timeframe, start, end, now):
    normalized, code = _symbol(symbol)
    if not isinstance(timeframe, str) or timeframe not in BINANCE_FRAMES:
        raise ValueError("unsupported fixed-duration Binance Spot timeframe")
    first, stop, extracted_ms = _epoch_ms(start), _epoch_ms(end), _epoch_ms(now)
    step = FRAMES[timeframe] * 1000
    count = (stop - first) // step
    if first % step or stop % step or not 1 <= count <= MAX_BARS or stop > extracted_ms:
        raise ValueError("expected a bounded, aligned, fully closed half-open window")

    clock = call("time", {})
    server_time = clock.get("serverTime") if isinstance(clock, dict) else None
    if type(server_time) is not int or stop > server_time:
        raise ValueError("window is not closed according to the Binance clock")
    _market(call, normalized, code)

    out = io.StringIO(newline="")
    writer = csv.writer(out, lineterminator="\n")
    next_open = first
    while next_open < stop:
        limit = min(PAGE_SIZE, (stop - next_open) // step)
        rows = call("klines", {
            "symbol": code, "interval": timeframe, "startTime": next_open,
            "endTime": next_open + limit * step - 1, "limit": limit, "timeZone": "0",
        })
        if not isinstance(rows, list) or len(rows) != limit:
            raise ValueError("Binance returned an incomplete or oversized candle page")
        for row in rows:
            if (not isinstance(row, list) or len(row) != 12
                    or type(row[0]) is not int or row[0] != next_open
                    or type(row[6]) is not int or row[6] != next_open + step - 1
                    or not all(isinstance(row[i], str) for i in (1, 2, 3, 4, 5, 7, 9, 10, 11))
                    or type(row[8]) is not int or row[8] < 0):
                raise ValueError("invalid Binance candle, duplicate, or missing frame")
            writer.writerow(row)
            next_open += step

    raw = out.getvalue().encode("ascii")
    stamp = now.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    metadata = {
        "provider": "binance", "symbol": code, "timeframe": timeframe,
        "format": BINANCE_FORMAT, "timestamp_unit": "ms",
        "extracted_at": stamp, "source_uri": f"{HOST}/klines",
        "sha256": hashlib.sha256(raw).hexdigest(),
    }
    return raw, metadata


def _publish(raw, metadata, output):
    dest = Path(output)
    # Exclusive mkdir prevents overwrite and reserves a private write target.
    # The manifest is written last and acts as the offline audit commit marker.
    with tempfile.TemporaryDirectory(prefix=".binance-stage-", dir=dest.parent) as stage:
        csv_path, manifest_path = Path(stage) / "klines.csv", Path(stage) / "manifest.json"
        csv_path.write_bytes(raw)
        manifest_path.write_text(json.dumps(metadata, sort_keys=True, indent=2) + "\n", encoding="utf-8")
        dataset = load_dataset(csv_path, manifest_path)
        for p in (csv_path, manifest_path):
            p.chmod(0o600)
            with p.open("rb") as f:
                os.fsync(f.fileno())
        dest.mkdir(mode=0o700)
        try:
            os.replace(csv_path, dest / csv_path.name)
            os.replace(manifest_path, dest / manifest_path.name)
        except BaseException:
            for p in (dest / csv_path.name, dest / manifest_path.name):
                p.unlink(missing_ok=True)
            dest.rmdir()
            raise
    return Snapshot(dataset, dest / csv_path.name, dest / manifest_path.name)


def fetch_snapshot(symbol, timeframe, start, end, output, *, timeout_ms=15_000):
    """Capture [start,end) into a new directory, after full offline validation."""
    dest = Path(output)
    if os.path.lexists(dest):
        raise FileExistsError("snapshot destination already exists")
    if type(timeout_ms) is not int or not 1000 <= timeout_ms <= 30_000:
        raise ValueError("timeout_ms must be between 1000 and 30000")
    # Floor the local clock to ms before retrieving market data.
    now = datetime.now(timezone.utc)
    now = now.replace(microsecond=now.microsecond // 1000 * 1000)
    raw, meta = _acquire(_transport(timeout_ms), symbol, timeframe, start, end, now)
    return _publish(raw, meta, dest)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("symbol")
    parser.add_argument("timeframe")
    parser.add_argument("start", type=datetime.fromisoformat)
    parser.add_argument("end", type=datetime.fromisoformat)
    parser.add_argument("--output", required=True)
    args = parser.parse_args(argv)
    try:
        print(json.dumps(fetch_snapshot(args.symbol, args.timeframe, args.start, args.end,
                                        args.output).dataset.receipt, indent=2, sort_keys=True))
    except (ValueError, OSError, PublicDataUnavailable) as exc:
        parser.exit(2, f"Binance capture failed: {exc}\n")


if __name__ == "__main__":
    main()
