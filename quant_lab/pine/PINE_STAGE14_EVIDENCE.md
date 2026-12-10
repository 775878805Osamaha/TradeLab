# TradeLab Stage 14: app boundary and scoped Pine acceptance

Base [Stage 13](https://github.com/775878805Osamaha/TradeLab/commit/31f7bea794c185d9f320446348d084a4f976018f). Draft only [#761](https://github.com/775878805Osamaha/TradeLab/pull/761). No real orders, private data in Git, strategy-policy change, APK or main merge.

## 1. App integration

The actual Flutter source path now contains an opt-in editor/preview controller,
FFI binding, persistent worker pool, validation, cancellation and typed
price/strategy/drawing receipts. It is **not registered** on any existing
chart or route. It does not reach providers and cannot send real orders.
The [app integration](../../flutter_app/lib/pine_runtime/README.md) has
no new third-party Dart dependency. Queue admission is bounded; cancellation
cannot publish a stale editor result. Worker shutdown drains active calls
before freeing jobs. The current wire v1 remains unchanged. Wire v2 adds
closed explicitly supplied market data in up to eight fixed timeframe
contexts, checks exact bar boundaries, and refuses a supplied feed beyond
the chart's replay prefix. Realtime v2 and nested requests are not enabled.

Actual host verification built the real C/CPython shared library and ran the
app Dart module on Linux via persistent isolates. Three fresh process runs
matched **24/24** direct Python output digests; each run tested a bounded
queue, four cancellations, syntax failure/recovery, offline indicator
and paper-strategy execution, drawings, realtime revisions, Replay cutoff,
and supplementary-symbol higher-timeframe input. Core Dart analysis was
clean. This does not certify Dart + Flutter + FFI on Android ARM64, nor
a process crash recovery guarantee. Replay reconstructs a prefix; it does
not resume an interpreter checkpoint.

Host timings on the shared machine for the final cached binding:
init/service startup **79.307–87.743 ms**; full smoke batch
**371.833–445.432 ms**, including induced cancellation and shutdown.
Reusing each worker's resolved native symbols avoids reopening the
shared library for every request. In three batches of 500 warmed
one-bar requests on each variant, the median of per-run medians was
0.724 ms before and 0.651 ms after. Median p95 was 3.769 → 1.999 ms;
median p99 increased 9.218 → 10.164 ms. All 3,000 output digests were
identical. Runs were on a shared host, not an Android or general
engine-speedup claim.

## 2. Pine references and broker

- **Weighted TA:** 528/528 observed fields across 48 bars, with the original
  tolerance; previous 473/528. Sparse HMA carries previous source for the
  inner WMAs but emits no HMA at the missing current input. VWAP band matched
  sequential weighted moments; a stable fallback remains for cancellation-prone
  arithmetic and is not native-certified. More lengths and gap patterns
  need separate cases.
- **Fractal:** 78/78 events repeated and 576/576 native geometry/label
  snapshots matched. Local observer reconciled 576 lifecycle checkpoints;
  verified dotted width-3 alpha-128 lines and alpha-64 box fills from the
  configured script. Across 48 staged realtime updates and 24 closes,
  rollback matched the direct-close simulation at the tested boundaries.
  No original native style, live-tick lifecycle parity, additional markets
  or Android rendering proof. The original unoffset HTF lookahead is
  intentionally rejected in causal Replay; no policy relaxation.
- **Same-close limit:** [native probe](conformance/close_limit_stage14_captured.pine)
  and [comparator](../pine_close_limit_receipt_stage14.py) pin the independent
  BTCUSDT 5m market capture. TradingView and local broker matched **91/91**
  fields across 13 rows: both buy/sell limit at close, later market exits
  and same-evaluation cancellation. Stop-at-close, interacting orders,
  pyramiding, OCA and Bar Magnifier are not implied.
- **Forever:** The default archived gate preserved **157/157** ordered
  events, unchanged output digest. The [graph census](PINE_GRAPH_STAGE14.md)
  identifies reachable pivot state accumulating beneath retained FVG roots.
  A separately bounded host-only diagnostic permits an explicit larger
  limit for the fixed native validation harness; the app and all default
  sessions retain the 100,000-cell guard. This is not a production size-cap
  waiver or proof of matching 180 local events. The 14 old native run
  differences remain a separate open issue.

## 3. AHV10 and research separation

- **AHV10:** the new [capital/terminal drawdown module](../ahv10_stage14_capital.md)
  matches native capital identity 11,481/11,481 and reconstructed native
  terminal drawdown within 1.1e-12 USD; native intrabar path and every
  per-bar intrabar high-water mark remain unobserved. Locked data retains
  27 derived-capital differences within one position abutting a candle
  whose close was revised by 0.01 USD. Under the controlled substitution
  of only updated main Gold OHLCV, the Stage 14 core again matched
  183,696/183,696 native state values and the 11,481 additional capital-held
  checks, with 238 closes/461 fills/15 margin rows. Frozen ledgers and the
  fresh-input diagnostic ledger are separate and private.
- **Quant Lab:** [independent rolling validation](../RESEARCH_WALKFORWARD_STAGE14.md)
  on 595 verified BTC development bars and 96 variants; 57,120/57,120
  independent online signal evaluations and 372,864/372,864 prefix checks
  agreed. Zero qualifying validation passes at base or doubled costs.
  Protected roles, sealed holdout, risk and execution are unchanged.
- **Release:** LEAN, FinGPT and disabled Kronos are optional research
  integrations, not core requirements. Do not approve a paper trial,
  Android build or production chart migration on these receipts.

## 4. Read-only market transport

The public cTrader gateway health responded HTTP 200, anonymous session access
denied with HTTP 401 and 48 Node tests passed. This is not verification of a
logged-in user's market feeds or streaming. Two public BTCUSDT Spot holds
accepted 807 ordered updates with no safety/order violations. In one run the
reconnect handshake timed out; in the second, after a measured 18-second
intentional disconnect and a successful WebSocket handshake, the fresh REST
snapshot timed out. The quote stayed suppressed during the outage and no
successful long-run recovery is counted. The receipt now distinguishes a
healthy hold from an independently verified reconnect.

For the full Fractal workload (10,944 chart bars, ABBA order, identical input
and output digests on the shared Linux host), base wall times were 36.224 and
38.407 s; Stage 14 wall times were 45.746 and 37.892 s. Median sampled p95
changed from 9.432 to 9.801 ms. There is **no proven Fractal speedup**.
Observed peak RSS was approximately 45.2–45.4 MiB. FFI microbenchmarks
must not be substituted for this full-indicator measurement.
