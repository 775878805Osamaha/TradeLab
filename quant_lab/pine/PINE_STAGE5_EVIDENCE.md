# Stage 5: Pine runtime, paper orders and forecasts

Base 5c136fd5b596b922981baa123682602cc9a5a42d (draft #761). No private market
feeds, proprietary source, Flutter chart, APK, order connectivity or risk
policy changes are included.

## Model observations

- Forever before/after: 4,608 BTCUSDT five-minute bars plus the same BTC/ETH
  hourly feeds, observer, diagnostic lookahead and 50,000 statement cap.
  All 576 serialized local rows matched byte-for-byte, SHA-256
  10f546fa76176412556e99209dce5cbef7a18cdc66823bfc95e79638d9baf82c.
  Against native logs: 157 events match, 32 extra (25 SMT, six order blocks,
  one sweep) across 24 bars. The first three extra events at 2025-12-01 00:00
  UTC are bullish SMT from distinct warm-up anchors. Source inspection
  requires an eligible SMT divergence before the relevant block emission;
  it does not identify the cause of each extra block. A sampled developing
  ETH hourly range differs from the sealed range; the data do not identify
  which native value each anchor consumed. The separate fourteen original
  run-to-run differences remain unresolved. No new native capture was made.
- Fractal: rechecked all 63 baseline and 105 projection events with zero differences on the same 576-bar
  archived window only. Independent native windows, symbols and intrabar
  behavior remain open.
- AHV10: exact source SHA-256
  c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7
  compiles to 390 top-level nodes unchanged. Genuine TLSEC1 input includes
  5,385 TVC:GOLD bars (six short-session bars) and 5,379 unique
  OANDA:XAGUSD bars. The full feed is rejected by fixed-width validation.
  On the 273 normal bars before the first short bar, the source defaults
  and explicitly supplied diagnostic viewport committed 31 bars; the
  first exit invocation at line 443 rejected an off-tick price. Explicit
  120-minute confirmation requires a verified 120-minute feed rather than
  a guessed one. No matching trades, stops or equity claimed.

## Performance

A 69-bar sampled profile shows 7.63 of 13.34 sampled seconds in deepcopy
at the base. Drawing trace persistence and AST hot dispatch reduced a
single diagnostic from 320.821 to 304.400 seconds (5.1%). Jobs partly
overlapped and were not repeated; treat this as an observation. Peak RSS
41,132 vs 42,452 KiB. Candidate sample: 7.46 seconds of root snapshots,
170,639 charged statements and a per-sampled-bar maximum of 10,242.
The default budget was not raised. Object graph copy remains the main cost.

An isolated five-run microbenchmark at 10,000 retained trace events reduced
the median provisional snapshot/restore/setter loop from 1,019.29 to
199.17 ms (lines) and 1,275.29 to 104.81 ms (tables). Append-only setters
cost more: 37.26 to 60.24 ms and 55.41 to 65.28 ms. Differential traces
across eleven retention capacities were identical. Not an Android benchmark.

## Forecasts and paper execution

An isolated CPU run used the previously pinned Kronos-mini model and
tokenizer. It made 96 real calls at three synthetic origins, contexts
128/256, horizons 3/8, seven seeds plus a deterministic repeat. All 528
forecast OHLCV rows passed validation and timestamp checks. Model median
latencies: about 85/193/164/433 ms. Kronos beat persistence MAE in one of
four cells; empirical 80% interval coverage was one of three origins per
cell. This is not historical independence or profitability evidence.
The 550-cell strategy run, prospective test and final holdout did not run.

The paper emulator now handles one sibling exit bracket, partial
reservation, modeled OHLC leg ordering, gaps and adverse stop slippage.
It rejects ambiguous equidistant paths. Native tick rounding, order
reservation with multiple live entries and broad native fill evidence
remain open. No external orders or paid AI services were used.

Official references: [user functions](https://www.tradingview.com/pine-script-docs/language/user-defined-functions/),
[requested data](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/),
[sessions](https://www.tradingview.com/pine-script-docs/concepts/sessions/),
[broker emulator](https://www.tradingview.com/pine-script-docs/concepts/strategies/#broker-emulator).

Local suite: 366 cases (338 passed, 28 optional skips).
