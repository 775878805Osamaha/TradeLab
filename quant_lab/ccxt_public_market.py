"""Read-only discovery and rolling ticker adapter using the pinned Binance CCXT transport."""
from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import asdict, dataclass
from decimal import Decimal, localcontext
import json
import re
import time

import binance_public

MAX_CATALOG_ROWS = 10_000
MAX_RESULTS = 250
STALE_AFTER_MS = 120_000
CLOCK_SKEW_MS = 30_000
_ASSET = re.compile(r"[A-Z0-9]{1,20}")
_QUERY = re.compile(r"[A-Z0-9/]{0,48}")
_DECIMAL = re.compile(r"-?[0-9]{1,24}(?:\.[0-9]{1,24})?")


@dataclass(frozen=True)
class SpotMarket:
    symbol: str
    base: str
    quote: str

    @property
    def pair(self):
        return f"{self.base}/{self.quote}"

    def wire(self):
        return {
            **asdict(self), "pair": self.pair, "venue": "binance", "market_type": "spot",
        }


class UnsupportedSpotIdentity(ValueError):
    """An exchange symbol outside TradeLab's accepted ASCII identity profile."""


@dataclass(frozen=True)
class _Catalogue:
    markets: dict[str, SpotMarket]
    unsupported: int


def _market_row(row):
    if not isinstance(row, dict):
        raise ValueError("Malformed Binance instrument row")
    if row.get("status") != "TRADING" or row.get("isSpotTradingAllowed") is not True:
        return None
    base, quote, symbol = (row.get(key) for key in ("baseAsset", "quoteAsset", "symbol"))
    if not isinstance(base, str) or not base or not isinstance(quote, str) or not quote or symbol != base + quote:
        raise ValueError("Invalid active Binance Spot instrument identity")
    if not (_ASSET.fullmatch(base) and _ASSET.fullmatch(quote) and 2 <= len(symbol) <= 24):
        raise UnsupportedSpotIdentity("Binance Spot instrument outside the supported identity profile")
    return SpotMarket(symbol, base, quote)


def _markets(reply):
    rows = reply.get("symbols") if isinstance(reply, dict) else None
    if not isinstance(rows, list) or not 1 <= len(rows) <= MAX_CATALOG_ROWS:
        raise ValueError("Binance catalogue missing, empty, or exceeds the inspection budget")
    admitted = {}
    unsupported = 0
    for row in rows:
        try:
            market = _market_row(row)
        except UnsupportedSpotIdentity:
            unsupported += 1
            continue
        if market is None:
            continue
        if market.symbol in admitted:
            raise ValueError("Binance catalogue has ambiguous Spot symbol identities")
        admitted[market.symbol] = market
    if not admitted:
        raise ValueError("No active Binance Spot markets were verified")
    return _Catalogue(admitted, unsupported)


def _decimal(raw, field, *, signed=False, minimum=None):
    value = raw.get(field)
    if not isinstance(value, str) or not _DECIMAL.fullmatch(value):
        raise ValueError(f"Invalid Binance ticker field: {field}")
    parsed = Decimal(value)
    if (not signed and parsed < 0) or (minimum is not None and parsed <= minimum):
        raise ValueError(f"Invalid Binance ticker field: {field}")
    return parsed


def _quote(raw, market, observed_ms):
    if not isinstance(raw, dict) or raw.get("symbol") != market.symbol:
        raise ValueError("Binance ticker does not match the admitted Spot market")
    period_start, period_end, count = (raw.get(key) for key in ("openTime", "closeTime", "count"))
    if not (type(period_start) is type(period_end) is type(count) is int
            and 0 <= period_start < period_end <= observed_ms + CLOCK_SKEW_MS and count >= 0):
        raise ValueError("Invalid Binance rolling window or local clock disagreement")
    last = _decimal(raw, "lastPrice", minimum=0 if count else None)
    bid, ask = (_decimal(raw, field) for field in ("bidPrice", "askPrice"))
    base_volume = _decimal(raw, "volume")
    quote_volume = _decimal(raw, "quoteVolume")
    change = _decimal(raw, "priceChangePercent", signed=True)
    with localcontext() as ctx:
        ctx.prec = 64
        spread = ask - bid if 0 < bid <= ask else None
    age = observed_ms - period_end
    quality = []
    if not count:
        quality.append("no_reported_trades")
    if age > STALE_AFTER_MS:
        quality.append("stale_rolling_window")
    if age < 0:
        quality.append("provider_clock_ahead")
    if spread is None:
        quality.append("book_crossed" if bid and ask else "incomplete_book")
    # The endpoint contains rolling-window timestamps, not individual trade
    # or order-book timestamps. Do not market this observation as a stream.
    return {
        "schema": 1, "kind": "spot_quote_snapshot", "source": f"{binance_public.HOST}/ticker/24hr",
        "market": market.wire(), "observed_at_ms": observed_ms, "window_open_ms": period_start,
        "window_close_ms": period_end, "trade_count": count,
        "status": ("stale" if "stale_rolling_window" in quality else
                   "no_trades" if not count else "snapshot"),
        "quality_flags": quality,
        "last_price": format(last, "f") if count else None,
        "bid_price": format(bid, "f") if spread is not None else None,
        "ask_price": format(ask, "f") if spread is not None else None,
        "spread_quote": format(spread, "f") if spread is not None else None,
        "base_volume_24h": format(base_volume, "f"),
        "quote_volume_24h": format(quote_volume, "f"),
        "change_percent_24h": format(change, "f") if count else None,
    }


class BinanceSpotPublicAdapter:
    """Bounded public-only REST wire rows; never exposes or configures a CCXT exchange object."""

    def __init__(self, *, timeout_ms=15_000):
        if type(timeout_ms) is not int or not 1000 <= timeout_ms <= 30_000:
            raise ValueError("timeout_ms must be between 1000 and 30000")
        self._call = binance_public._transport(timeout_ms)

    def discover(self, query="", *, quote_asset=None, limit=50):
        if not isinstance(query, str) or not query.isascii() or not _QUERY.fullmatch(query.strip().upper()):
            raise ValueError("Expected a market symbol or an asset search")
        if quote_asset is not None:
            if not isinstance(quote_asset, str) or not quote_asset.isascii() or not _ASSET.fullmatch(quote_asset.upper()):
                raise ValueError("Invalid quote asset")
            quote_asset = quote_asset.upper()
        if type(limit) is not int or not 1 <= limit <= MAX_RESULTS:
            raise ValueError(f"limit must be between 1 and {MAX_RESULTS}")
        prefix = query.strip().upper()
        catalogue = _markets(self._call("exchangeInfo", {
            "permissions": "SPOT", "showPermissionSets": "false", "symbolStatus": "TRADING",
        }))
        rows = catalogue.markets
        facets = Counter(m.quote for m in rows.values())
        matches = [m for m in rows.values() if
                   (quote_asset is None or m.quote == quote_asset)
                   and (prefix in m.symbol or prefix in m.pair)]
        matches.sort(key=lambda m: (prefix not in (m.symbol, m.pair), not m.symbol.startswith(prefix), m.symbol))
        return {
            "schema": 1, "kind": "spot_market_catalogue", "source": f"{binance_public.HOST}/exchangeInfo",
            "observed_at_ms": time.time_ns() // 1_000_000,
            "active_count": len(rows), "unsupported_identity_count": catalogue.unsupported,
            "matched_count": len(matches),
            "quote_categories": [{"asset": asset, "market_count": facets[asset]} for asset in sorted(facets)],
            "markets": [m.wire() for m in matches[:limit]],
        }

    def resolve(self, symbol):
        normalized, code = binance_public._symbol(symbol, market_discovery=True)
        reply = self._call("exchangeInfo", {"symbol": code, "showPermissionSets": "false"})
        rows = reply.get("symbols") if isinstance(reply, dict) else None
        if not isinstance(rows, list) or len(rows) != 1:
            raise ValueError("Binance market metadata did not return exactly one instrument")
        market = _market_row(rows[0])
        if (market is None or market.symbol != code
                or "/" in normalized and market.pair != normalized):
            raise ValueError("No exact active Binance Spot market for that symbol")
        return market

    def quote(self, symbol):
        market = self.resolve(symbol)
        raw = self._call("ticker24hr", {"symbol": market.symbol, "type": "FULL"})
        return _quote(raw, market, time.time_ns() // 1_000_000)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exchange", default="binance", choices=["binance"])
    parser.add_argument("--timeout-ms", type=int, default=15_000)
    sub = parser.add_subparsers(dest="command", required=True)
    discovery = sub.add_parser("discover", help="Search the public Spot instrument catalogue")
    discovery.add_argument("query", nargs="?", default="")
    discovery.add_argument("--quote")
    discovery.add_argument("--limit", type=int, default=50)
    resolve = sub.add_parser("resolve", help="Resolve an exact public Spot market without a catalogue download")
    resolve.add_argument("symbol")
    quote = sub.add_parser("quote", help="Read one rolling Spot ticker snapshot")
    quote.add_argument("symbol")
    args = parser.parse_args(argv)
    try:
        adapter = BinanceSpotPublicAdapter(timeout_ms=args.timeout_ms)
        if args.command == "discover":
            result = adapter.discover(args.query, quote_asset=args.quote, limit=args.limit)
        elif args.command == "resolve":
            result = {
                "schema": 1, "kind": "spot_market", "source": f"{binance_public.HOST}/exchangeInfo",
                "market": adapter.resolve(args.symbol).wire(),
            }
        else:
            result = adapter.quote(args.symbol)
    except (ImportError, RuntimeError, OSError, ValueError) as exc:
        parser.exit(2, f"Public market data unavailable: {exc}\n")
    print(json.dumps(result, sort_keys=True, ensure_ascii=True, allow_nan=False))


if __name__ == "__main__":
    main()
