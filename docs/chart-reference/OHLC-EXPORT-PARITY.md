# Closed-candle comparison

This utility checks exported rows offline. It reports the first missing or different candle and the number of rows checked. It does not pull real-time quotes, fill gaps, validate broker identity independently, or prove that either export covers the whole market session.

1. Pick the same instrument, exact broker/data feed, quote side (BID/ASK/MID/Last), timeframe and bounded UTC window in both products. A TradingView symbol from another provider is not a price-parity reference for a cTrader broker, even if both are named XAUUSD.
2. Export only fully closed regular candles from TradeLab's Data Window and the reference platform. Do not use Heikin-Ashi, Range or a currently forming candle.
3. Keep private account identifiers out of the inputs, arguments and output. Do not commit real user exports to GitHub.

Example (replace the placeholder feed and timestamps with the real shared metadata):
```sh
python3 scripts/compare_ohlc_exports.py \
  --actual tradelab.csv --reference reference.csv \
  --actual-feed matching-broker-feed --reference-feed matching-broker-feed \
  --actual-quote bid --reference-quote bid \
  --actual-unit iso --reference-unit s --symbol XAUUSD --interval 3m \
  --from-utc 2026-12-08T06:00:00Z --to-utc 2026-12-08T07:30:00Z
```

The CSV requires one of UTC/time/timestamp and Open, High, Low, Close. ISO timestamps must have a timezone; numeric units are always explicit. Any Symbol/Interval/Feed column present must match the declared identity. The default price tolerance is exact; set one only if the source's published precision justifies it. Exit codes: 0 matching supplied rows, 1 differences or no comparable rows, 2 invalid inputs. A match does not prove both exports did not omit the same rows.

### Closed, continuous comparison windows

Use `--require-contiguous` for a known continuous minute/hour session window only.
Both bounds are **inclusive candle opening timestamps**, not closing timestamps.
For the three recorded 3m XAUUSD reference rows, the window is
`13:42:00Z` through `13:48:00Z` on 2026-12-08. A row omitted by both inputs is
reported as `missing_in_both`, even at the beginning or end. Off-grid timestamps
are rejected; no prices are filled or invented. Do not use this mode across
weekends, maintenance, or market gaps that legitimately have no candle.
The FXCM TradingView sample does not establish the feed or quote side of
any private cTrader account.
