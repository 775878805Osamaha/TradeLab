#!/usr/bin/env python3
"""Capture public Binance inputs for an opt-in app journey; never fabricate data."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
from urllib.error import URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener

ORIGIN = "https://data-api.binance.vision"
FRAME_MS = 300_000


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def capture(symbol, full_catalog=False):
    opener = build_opener(NoRedirect())

    def read(path, query, cap):
        url = f"{ORIGIN}{path}?{urlencode(query)}"
        req = Request(url, headers={"Accept": "application/json", "Cache-Control": "no-cache"})
        for attempt in range(2):
            try:
                with opener.open(req, timeout=10) as res:
                    date = res.headers.get("Date")
                    raw = res.read(cap + 1)
                    if res.status != 200 or not date or len(raw) > cap:
                        raise ValueError(f"Unusable {path} response")
                    return {"date": date, "body": json.loads(raw), "path": path}
            except (TimeoutError, URLError) as error:
                # Never retry provider refusals. No alternate URL or host.
                if attempt or getattr(error, "code", None) is not None:
                    raise

    catalog_query = {"permissions": "SPOT", "showPermissionSets": "false",
                     "symbolStatus": "TRADING"} if full_catalog else {
                         "symbol": symbol, "showPermissionSets": "false"}
    catalog = read("/api/v3/exchangeInfo", catalog_query, 8 * 1024 * 1024)
    quote = read("/api/v3/ticker/24hr", {"symbol": symbol}, 16 * 1024)
    now = int(datetime.now(timezone.utc).timestamp() * 1000)
    boundary = now // FRAME_MS * FRAME_MS
    klines = read("/api/v3/klines", {
        "symbol": symbol, "interval": "5m", "limit": 256, "endTime": boundary - 1,
    }, 128 * 1024)
    if quote["body"].get("symbol") != symbol or not klines["body"]:
        raise ValueError("Provider payload identity or closed history missing")
    return {"format": 1, "origin": ORIGIN, "symbol": symbol,
            "captured_ms": now, "boundary_ms": boundary,
            "catalog": catalog, "quote": quote, "klines": klines}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--symbol", default="SOLUSDT")
    parser.add_argument("--full-catalog", action="store_true")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Z0-9]{1,16}USDT", args.symbol):
        parser.error("expected an ASCII USDT Spot pair")
    record = capture(args.symbol, args.full_catalog)
    with args.output.open("x", encoding="utf-8") as output:
        json.dump(record, output, separators=(",", ":"), allow_nan=False)
        output.write("\n")
    print(json.dumps({"symbol": args.symbol, "origin": ORIGIN,
                      "captured_utc": datetime.fromtimestamp(
                        record["captured_ms"] / 1000, timezone.utc).isoformat(),
                      "catalog_rows": len(record["catalog"]["body"]["symbols"]),
                      "closed_candles": len(record["klines"]["body"])}))


if __name__ == "__main__":
    main()
