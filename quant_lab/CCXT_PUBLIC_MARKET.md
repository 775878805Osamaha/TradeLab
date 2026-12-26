# Optional CCXT public market adapter

This is a Linux/CPython 3.12 inspection and research path, not the Flutter
Android streaming engine. It uses the existing pinned [CCXT v4.5.96 / MIT audit](DEPENDENCIES.md)
and the existing Binance Spot transport. Binance public market data source:
[REST base URL](https://developers.binance.com/en/docs/products/spot/rest-api),
[exchange information](https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/general),
and [ticker schemas](https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market-data-endpoints).

From the repository root, use the already audited, separate provider profile:

```bash
python3.12 -m venv .venv-binance
.venv-binance/bin/python -m pip install -r quant_lab/requirements-binance.txt
.venv-binance/bin/python quant_lab/ccxt_public_market.py discover BTC --quote USDT --limit 12
.venv-binance/bin/python quant_lab/ccxt_public_market.py resolve BTC/USDT
.venv-binance/bin/python quant_lab/ccxt_public_market.py quote BTC/USDT
.venv-binance/bin/python -m unittest discover -s quant_lab -p 'test_ccxt_public_market.py' -v
```

- `discover` uses one authoritative Spot/TRADING catalogue request, then searches
  and categorizes admitted rows locally by quote asset. The display limit does
  not paginate Binance's upstream catalogue. Exact common queries should use
  `resolve` if downloading that catalogue is unnecessary. One-letter assets
  and short valid ASCII instrument IDs are supported in this market path.
  A provider symbol outside the accepted identity profile is omitted and counted
  in `unsupported_identity_count`; malformed or duplicate admitted identities
  make the catalogue unavailable instead of returning a misleading success.
- `quote` resolves one exact active Spot instrument before reading its FULL 24h
  snapshot. Decimal strings preserve provider precision and separate exact
  bid-to-ask spread, base/quote volume, and percent change. Zero or crossed
  book sides do not produce a synthesized spread. Stale rolling timestamps and
  missing trade activity are labeled; last trade and book timestamps are not
  fabricated from the rolling-window stamp. Do not call these REST results a
  live stream.
- No credentials, no private methods, no ambient proxy or credential discovery,
  no redirects, no endpoint override, no automatic trading, no writes. The
  CLI emits JSON on success and a phase/reason to stderr on failure; there is
  no manual JSON paste. The already-existing audited candle capture remains
  `quant_lab/binance_public.py`, and its data validation did not change.
- Only the Binance Spot exchange is admitted. Do not extrapolate to other
  exchanges or Android installation. CI tests use deterministic fixtures
  including the actual CCXT HTTP request boundary; a provider network outage
  or unavailable direct DNS must not trigger any fabricated market value.
