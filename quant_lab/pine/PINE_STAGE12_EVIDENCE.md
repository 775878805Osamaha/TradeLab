# Stage 12: scoped replay feeds, paper broker and native Android CLI

Base: [9148e8d](https://github.com/775878805Osamaha/TradeLab/commit/9148e8d030a44be3d903b5bc3d1c59e2262f4d05). Review only: [draft PR #761](https://github.com/775878805Osamaha/TradeLab/pull/761). Private TradingView sources, measurements and market logs are not Git fixtures.

## Replay

A caller may supply an immutable request route consisting of execution mode,
Replay session/panel, chart-scoped provider ticker, and availability windows by
exact canonical symbol, interval in milliseconds and optional modifier.
No request is masked by the spelling of a ticker or by the indicator name.
Unknown windows keep the legacy feed behavior. A declared outage yields
`na` or empty lower-timeframe arrays only for the relevant route; recovery uses
the original feed and the original merge policy. An explicitly available but
unbound source remains an error. The safe research default does not gain access
to unshifted future HTF history. Synchronized panel identities do not implicitly
grant peer availability. Attempting to rebind a committed Replay session/panel
is rejected; start a new runtime.

Raw live fields can instead use a monotone, caller-supplied observation clock
with an explicit still-developing remote revision and already-sealed bars.
Future final candles are not substituted for developing state. This is a causal
mode, not a claim to general TradingView realtime execution, rolling remote
user functions, exchange inference or nested requests.

### Archived acceptance and independent positive control

`PYTHONPATH=quant_lab python -m ict_forever_acceptance_stage12 BASELINE.zip SUPPLEMENT.zip`
replays **4,608** bars, verifies the exact ordered **576**-bar key grid and
compares tuples, including empty bars. Result: **157 matches, 0 extra,
0 missing**, in **135.172 s** in this execution. This replaces direct
feed mutation in the Stage 11 diagnostic with a scoped engine contract.
Original archived capture SHA-256:
`fc326b9ca95f41b82f2019d4d3ca01c227183565bfbf4c0c167e557c6f99f5a9`.

Independent native **historical** capture: BTCUSDT spot, 5m, UTC, manually
selected ETHUSDT / 1h, 2026-12-08 00:00–2026-12-10 00:00 exclusive. All 576
confirmed bars present and contiguous. **21 SMT, 3 Order Blocks, 12 FVG and
144 liquidity sweeps**. Native CSV SHA-256
`74d70162bbcad5207728ba20a3c0f93983931a0d8af29e3ce800651d8645a46d`.
Scope: establishes native events when the peer is available, not local parity
on this separate window. It does not explain the 14 old native-to-native
differences or replace the archived Replay fixture.

## AHV10 and Pine

- [AHV10 state capture and acceptance](../ahv10_stage12.md) adds compact
  two-bar log rows and a provenance-bound, observable-field comparator for
  all-window native data. Absence of a native field is not counted as a match.
- [Paper price entries](PINE_PRICE_ENTRY_STAGE12.md): general Pine-binding for
  one flat passive Limit, inactive Stop and two-stage Stop-Limit with fixed
  size, cancellation and explicit gap/slippage behavior. Ambiguous OHLC,
  combinations of pending orders, OCA and competing margin policies are not
  silently simulated. A native probe and strict receipt reader exist;
  not broad native parity or live execution.
- [Weighted TA](PINE_V6_TA_STAGE12.md): fixed-length VWMA/HMA/MFI and
  explicit-anchor VWAP/bands. Local cases do not establish broad native
  rounding, sparse behavior or session scheduling.
- See [compatibility](PINE_V6_COMPATIBILITY.md) and
  [acceptance coverage](MASTER_ACCEPTANCE_MATRIX.md) for gaps and next gates.

## Android, quantitative research and scope

- [Android guest](../runtime_probe/ANDROID_STAGE12.md): first execution of
  the isolated C/CPython offline runtime inside the official Android 7/API 24
  x86_64 emulator, without building an APK. Physical ARM64 and Flutter/Dart
  integration are separate gates.
- [Holdout-excluded training-only public research](../PORTFOLIO_WALKFORWARD_STAGE12.md):
  9 verified Binance spot sources, 1,152 training fits, 16 family-level
  predeclared tests; **0 supported approval**.
- [Kronos CPU trials](../forecast_stage12.md): **98** actual pinned draws,
  26 additional draws rescued a single complete path, but the ≥2 path gate
  remained **11/24**. Close-only is diagnostic and does not enable OHLC
  execution. The holdout and final validation were not opened.
- A synthetic history-scale EMA/reference workload is measured separately
  from full indicators; it is not evidence of a whole-runtime speedup.
  Reproduce with `PYTHONPATH=quant_lab python quant_lab/pine_stage12_history_benchmark.py 100000`
  or `1000000`.
- No new execution approval, cTrader production feed validation, long Binance
  availability proof, or adoption of LEAN/FinGPT/paid APIs is inferred.

## Additional native observations and local checks

- Fractal Bullish, projections enabled: native BTCUSDT 5m historical
  2026-12-08 to 2026-12-10 exclusive, first loaded bar 2026-11-02 00:00 UTC.
  **576 contiguous rows**, zero observer errors, **78** occupied slots:
  11 C2, 10 CISD, 19 Early CISD, 4 C2 invalidations, 4 C4 invalidations,
  and 10 each for projections 1–3. Slots are ordered by capture slot, not
  native drawing-call order. This is a new reference capture, not a local
  match, style or drawing/rollback parity claim. CSV SHA-256
  `b66494ee485ea0443d2d0a85bcd5af136a8d9163d271a6f1555ee4ccae8b2f0e`.
- New native AHV10 origin proof is a separate Pine probe, not strategy state:
  ordinary historical Gold 60m starts exactly at 2025-01-01 23:00 UTC and
  reports last confirmed index 11,490. The history can span 11,481 bars; an
  all-window capture of the *strategy* has not yet been verified. Native
  origin CSV SHA-256 `c7f0fcb2ba4b0b50b0790cd7409136c6af07ad910081ae46eeedfbccf6b1d174`.
- [Native observer generator](../pine_stage12_native_sources.py) emits the
  independent scripts without changing either checked-in indicator source.
- After the final core changes, all four private AHV10 runs passed. The
  original preserved 234 closes / 453 fills / 15 margin calls; the separate
  observer preserved 2,673 native values; extended preserved 238 closes /
  461 fills and both drawdowns; full local observer emitted 11,481 × 16
  compared-field candidates with unchanged execution digests. Wall across
  the separate scripts 175.089–187.233 s under concurrent workload.
- Android official guest: all **15/15** deterministic responses across
  three runs, six pre-run/in-flight cancellations and clean next-job
  recovery. ADB + startup + small workload median **22.896 s** in software
  emulation (not physical runtime latency); guest receipt SHA-256
  `5438b5c6eb2e2caecf3dda64934cc7b6df05ce544477aa101b6db0867a562677`.
- Synthetic EMA + history reference only, measuring a sample every 100 bars:

| Bars | Wall | Median / p95 / p99 per sampled step | Peak RSS |
| --- | --- | --- | --- |
| 100,000 | 5.397 s | 0.031 / 0.131 / 0.241 ms | 15,092 KiB |
| 1,000,000 | 62.037 s | 0.045 / 0.148 / 0.280 ms | 15,348 KiB |

Numbers are one observation per scale on a shared host, not repeatable
speedup estimates and not a replacement for AHV10, Forever or Fractal
whole-workload profiling.
