# Stage 19: resting strategy.order OCA groups

TradingView's [strategy documentation](https://www.tradingview.com/pine-script-docs/concepts/strategies/#oca-groups)
describes cancellation, reduction by filled quantity, and group separation by
both name and type. This change implements those semantics for a bounded
fixed-quantity OHLC profile, not the whole Strategy Broker Emulator.

## Native comparison

- Original Pine v6 was added and evaluated in TradingView's Pine Editor without
  publishing. Pine Logs were transcribed from TradingView on an isolated
  browser tab, formed into a timestamped CSV, and checked against an independent
  pinned candle capture. Neither the native log payload nor the market candle
  payload is tracked in Git.
- Symbol BINANCE:BTCUSDT, 5min, UTC, 17 confirmed historical bars on December
  8, 2026 (00:00–01:20 UTC); process on close; strategy margin 0%, commission
  0.1%, slippage 3 ticks. Local replay reads compatible closed bars only.
- 277/277 field observations agreed: reference close, position size,
  closed-trade count, last-two-trade presence, direction/quantity, entry/exit
  IDs, entry/exit bar indexes, prices and combined commissions. Price and
  commission tolerance is 0.00000001 to accommodate native display rounding.
- The sample covers a competing stop followed by cancellation in each
  direction, fractional reduction, elimination of a sibling reduced to zero,
  a reduced stop-market fill, and two sequential limit fills at different
  levels on the same OHLC leg. Six native closed trades; ten local fills.
- Source SHA-256:
  `b7b1828eb4382f327382e190821ab9ec096a8562f0abe709c0eded719faf70bf`;
  original log transcription SHA-256:
  `a9717a87cf59324b0151605e270ddcb8fc3c0b7105d19a196c132b6e4d96296c`.
- Run `python quant_lab/pine_oca_stage19_receipt.py <owner-market-csv> <owner-oca-logs-csv>`
  with the owner-provided files. The script validates each native timestamp,
  pins the independent OHLCV capture, and preserves the order statements from
  the native Pine source. It removes only native observer calls, and local
  no-margin configuration is equivalent to the probe's explicit zero margin.

## Supported and refused boundaries

- One finite tick-aligned resting stop *or* limit per ID, up to 32 independent
  live legs. Fill order along a monotonic OHLC leg is by distance to its start,
  never source declaration order. Adverse stop slippage and proportional
  entry/exit commission use the existing broker accounting.
- Opposing open-position orders may reduce it or close it but may not cross
  through zero; same-side additions fail explicitly. The transaction is not
  committed if a later fill or alternative equidistant path yields ambiguity.
- Pending legs are part of transactional broker state and authenticated
  Replay checkpoints. Legacy brackets and legacy entry remain separate. No
  change to their existing defaults or eligibility.
- Same-tick priority, competing opening gaps, marketable-at-submission,
  this command's amend-in-place, stop-limits, entry OCA, partial liquidity
  fills, pyramiding, multi-entry tracking, native gap-priority validation,
  next-bar-vs-close differences beyond the examples, margin interplay,
  Bar Magnifier, order-fill callbacks and realtime remain outside this
  reference. No routing or live execution. The native logged trade lists do
  not expose exact intrabar execution timestamps or a pending order-book trace.
