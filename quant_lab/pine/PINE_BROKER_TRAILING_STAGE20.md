# Stage 20 fixed-quantity historical trailing exit

Implements one isolated linked `strategy.exit` trailing leg against an open
entry/position in the offline OHLC broker. This is a local implementation with
targeted conformance tests, **not a new TradingView parity claim**. See the
[official trailing-stop behavior](https://www.tradingview.com/pine-script-docs/concepts/strategies/#trailing-stops).

## Covered locally

- Named absolute `trail_price` or entry-fill-relative `trail_points`, plus
  positive whole-tick `trail_offset`; one activation form, a valid positive
  tick-grid level, and a still-resting activation at placement.
- Confirmed closed bars only. Long tracks maximum favorable price; short
  tracks minimum. Adverse movement can trigger only after activation, never
  on a prior OHLC leg. The order can activate and fill on different legs of
  the same bar, or retain its activated state across multiple bars.
- Explicit quantity or remaining full size, proportional existing commission
  accounting, adverse stop slippage, opening-gap fill in the modeled profile
  and explicit cancellation. Equidistant conflicting OHLC paths fail without
  publishing any fill or state changes.
- Pending and armed state survives authenticated Replay disk restoration.
- No changes to legacy bracket/OCA contracts; only scripts calling trailing
  exits on this new subset opt into its behavior.

## Still open

- Native positive and missing-activation-negative probes are prepared but
  not executed on TradingView. The signed-in chart opened, then the cloud
  tab renderer crashed during Pine Editor initialization. One normal reload
  also crashed. No native result was fabricated.
- Local positive probe output on the independent pinned native-candle archive
  contains 14 closed input bars, four trade closures and seven executions.
  Prices/payloads are owner-only; frozen inputs were not changed. The actual
  positive and negative Pine source probes are indexed in this repository.
- To validate a later native capture with the unmodified positive probe:
  `python quant_lab/pine_trailing_stage20_receipt.py <owner-market-csv> <owner-trailing-logs-csv>`.
  The positive probe covers both directions, a partial exit, carry-over and
  ratcheting, cancellation, percent costs and tick slippage. Re-run the
  negative source separately; record diagnostics without changing the script.
- Already-marketable placement, both absolute and relative activation, trailing
  plus another order or fixed stop, amended stops, activation with a not-yet
  filled entry, margin, pyramiding, intrabar recalculation, Bar Magnifier,
  realtime, and any real broker routing are outside this scope. Native
  gap/tie-path outcomes and tick timestamps are not inferred from local OHLC.
