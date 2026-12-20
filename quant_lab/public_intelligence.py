"""Strictly public discovery receipts for two different products. No account API."""
import json
import re
from decimal import Decimal
from hashlib import sha256
from time import time_ns
from urllib.error import HTTPError
from urllib.request import build_opener, HTTPRedirectHandler, Request

from spot_feed import _levels, _valid_book

_POLY = "https://gamma-api.polymarket.com/markets?active=true&closed=false&limit=5"
_INFO = "https://api.hyperliquid.xyz/info"
_BOOK = "https://clob.polymarket.com/book?token_id="
_LIMIT = 2_000_000


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def _number(value, *, signed=False, price=False):
    if not re.fullmatch(r"-?\d{1,24}(?:\.\d{1,24})?", str(value), flags=re.ASCII):
        raise ValueError("invalid decimal")
    x = Decimal(str(value))
    if (not signed and x < 0) or (price and x > 1):
        raise ValueError("out of range")
    return str(x)


def _parse(raw):
    def unique(pairs):
        fields = dict(pairs)
        if len(fields) != len(pairs):
            raise ValueError("duplicate key")
        return fields

    def reject(_):
        raise ValueError("nonfinite number")

    return json.loads(raw, object_pairs_hook=unique, parse_float=Decimal, parse_constant=reject)


def _request(kind, token):
    if kind == "events":
        return Request(_POLY)
    if kind == "outcome_depth" and re.fullmatch(r"[0-9]{1,80}", token or ""):
        return Request(_BOOK + token)
    read = {"perpetuals": {"type": "metaAndAssetCtxs"},
            "btc_depth": {"type": "l2Book", "coin": "BTC"}}
    if kind not in read:
        raise ValueError("unsupported public query")
    return Request(_INFO, data=json.dumps(read[kind]).encode(),
                   headers={"Content-Type": "application/json"})


def _events(payload):
    if type(payload) is not list or not 1 <= len(payload) <= 5:
        raise ValueError("invalid market discovery")
    seen = set()
    for item in payload:
        if item["closed"] is not False or item["active"] is not True:
            raise ValueError("inactive event")
        identifier = item["id"]
        if identifier in seen or not re.fullmatch(r"[0-9]{1,25}", identifier):
            raise ValueError("invalid market id")
        seen.add(identifier)
        labels, prices, tokens = [_parse(item[k]) for k in ("outcomes","outcomePrices","clobTokenIds")]
        if not all(isinstance(a,list) and 2 <= len(a) <= 64 for a in (labels,prices,tokens)):
            raise ValueError("invalid outcomes")
        if len(set(tokens)) != len(tokens) or any(not re.fullmatch(r"[0-9]{1,80}", t) for t in tokens):
            raise ValueError("duplicate or invalid token")
        yield dict(market_id=identifier, question=item["question"], updated=item["updatedAt"],
                   resolution_source=item.get("resolutionSource"), rules=item.get("description"),
                   closed=False, volume=_number(item["volume"]), liquidity=_number(item["liquidity"]),
                   outcomes=[dict(label=l, contract_price=_number(p, price=True), token=t)
                             for l,p,t in zip(labels, prices, tokens, strict=True)])


def _perps(payload):
    meta, contexts = payload
    seen = set()
    for asset, ctx in zip(meta["universe"], contexts, strict=True):
        if asset.get("isDelisted", False) is not False:
            continue
        symbol = asset["name"]
        if not isinstance(symbol, str) or not 1 <= len(symbol) <= 40 or symbol in seen:
            raise ValueError("invalid perpetual identity")
        seen.add(symbol)
        mark = _number(ctx["markPx"])
        if Decimal(mark) <= 0:
            raise ValueError("invalid mark")
        yield dict(asset=symbol, mark=mark, funding=_number(ctx["funding"], signed=True),
                   open_interest=_number(ctx["openInterest"]), day_notional=_number(ctx["dayNtlVlm"]))


def _depth(kind, payload, token):
    if kind == "btc_depth":
        if payload["coin"] != "BTC":
            raise ValueError("wrong perpetual")
        bids, asks = [_levels([(x["px"], x["sz"]) for x in side], zero_ok=False)
                      for side in payload["levels"]]
        stamp = payload["time"]
    else:
        if payload["asset_id"] != token:
            raise ValueError("wrong outcome")
        bids, asks = [_levels([(x["price"], x["size"]) for x in payload[key]], zero_ok=False)
                      for key in ("bids","asks")]
        if any(x > 1 for x in (*bids,*asks)):
            raise ValueError("invalid contract price")
        stamp = int(payload["timestamp"])
    if not _valid_book(bids, asks) or type(stamp) is not int or stamp <= 0:
        raise ValueError("unavailable or crossed depth")
    return dict(event_ms=stamp, instrument=token if kind == "outcome_depth" else "BTC",
                spread=str(min(asks)-max(bids)),
                bids=[(str(p),str(bids[p])) for p in sorted(bids, reverse=True)],
                asks=[(str(p),str(asks[p])) for p in sorted(asks)])


def capture(kind, token=None):
    """One bounded query. A caller must back off on errors. Never infer execution freshness."""
    request = _request(kind, token)
    try:
        with build_opener(_NoRedirect()).open(request, timeout=12) as response:
            if response.status != 200:
                raise ValueError("invalid HTTP response")
            raw = response.read(_LIMIT + 1)
    except HTTPError as exc:
        if exc.code == 429:
            raise RuntimeError("rate limited: stop collection") from exc
        raise
    received = time_ns() // 1000000
    if not 0 < len(raw) <= _LIMIT:
        raise ValueError("payload size")
    payload = _parse(raw)
    if kind == "events":
        rows = list(_events(payload))
    elif kind == "perpetuals":
        rows = list(_perps(payload))
    else:
        rows = [_depth(kind, payload, token)]
    if not rows:
        raise ValueError("empty market response")
    product = "prediction_contract" if kind in ("events", "outcome_depth") else "perpetual"
    return dict(product=product, query=kind, source=request.full_url,
                received_ms=received, sha256=sha256(raw).hexdigest(), rows=rows,
                use="offline_research_only", live_qualified=False)


def depth_is_fresh(report, now_ms, max_age_ms=5000):
    if (report["query"] not in ("outcome_depth","btc_depth")
            or type(now_ms) is not int or type(max_age_ms) is not int or max_age_ms <= 0):
        return False
    return (now_ms - max_age_ms <= report["rows"][0]["event_ms"]
            <= report["received_ms"] <= now_ms)


def main():
    """Single user-invoked read. Do not print raw network errors or execute remote text."""
    import argparse
    import os
    from pathlib import Path
    from tempfile import TemporaryDirectory
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("events", "perpetuals", "outcome_depth", "btc_depth"))
    parser.add_argument("output", type=Path)
    parser.add_argument("--token", help="Public outcome identifier, never an API key")
    args = parser.parse_args()
    try:
        if (args.kind == "outcome_depth") != (args.token is not None):
            raise ValueError("invalid query")
        report = capture(args.kind, args.token)
        payload = json.dumps(report, allow_nan=False, ensure_ascii=True, sort_keys=True)
        with TemporaryDirectory(dir=args.output.parent) as tmp:
            path = Path(tmp) / "snapshot.json"
            path.write_text(payload, encoding="utf8")
            os.link(path, args.output)
    except (KeyError, TypeError, ValueError, RuntimeError, OSError, RecursionError) as exc:
        parser.exit(1, f"Public query unavailable: {type(exc).__name__}\n")
    print(json.dumps(dict(rows=len(report["rows"]), source_hash=report["sha256"],
                          qualified_for_execution=False)))


if __name__ == "__main__":
    main()
