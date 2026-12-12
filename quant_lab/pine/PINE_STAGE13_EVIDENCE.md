# Stage 13: same-origin native parity and restricted runtime validation

Base: [Stage 12 `2b616cb`](https://github.com/775878805Osamaha/TradeLab/commit/2b616cb59ca0383a14175bbe92d177e4898e02cd).
Draft only: [#761](https://github.com/775878805Osamaha/TradeLab/pull/761).
Native inputs and outputs are retained in the owner's evidence, not committed.

## Same-origin market fixture and Fractal

[Independent Pine capture](conformance/same_origin_market_stage13.pine) ran on BTCUSDT
Spot 5m with standard bars. Separate native channels provide 10,944 BTC and
10,944 ETH five-minute bars plus 912 actual hourly observations per symbol
from **2026-11-02 00:00 UTC** to **2026-12-10 00:00 UTC** (exclusive).
The [private runner](../ict_historical_stage13.py) verifies exact aligned edges,
complete paired rows, terminal count, finite/valid OHLCV, stable sealed-hour
repetition and agreement with independent five-minute aggregation, including
volume tolerance (1e-7 absolute or 1e-12 relative). It refuses changed original
source, native event files or market-export digest. Lookahead in this harness
is a faithful historical display mode, **not** a causal strategy feature.

Fractal Bullish plus projections achieved **78/78 exact event tuples**, including
the ordered capture slots, timestamps, directions, anchors and prices in all
**576** bars, zero omissions, additions or ordering differences, from the
same native first-loaded bar. Timing samples were on a shared host: three
runs 33.208, 40.857 and 36.356 seconds; profiled sample p95 9.105–10.702 ms,
p99 10.571–21.045 ms, peak RSS 46,128–46,432 KiB. Persistent-root snapshot
was 3.2–3.4% of those samples: this does not establish a whole-runtime
speedup. Event slot order is not proof of intrabar drawing callback order
or Realtime/Replay parity.

Replay provenance stays separate. Do not treat either the 2025 missing-peer
state or the unresolved 14 old native-run differences as a universal rule.

## Scoped strategy / TA / Android

- [Paper limit verification](PINE_LIMIT_VERIFICATION_STAGE13.md): independently
  archived native Gold OHLC; fixed control vs one tick test on both sides.
  All 12 rows agree, and the trigger bar moves one hour later without shifting
  the fill price. Both directions of Stop and Stop-Limit added 52 compared
  bar cases with no differences (including one gap and one later pullback). The original Stage 12 limit, OCA, off-tick order behavior,
  multi-order priorities and Bar Magnifier remain separate acceptance scopes.
- [Weighted TA checker](conformance/WEIGHTED_TA_RECEIPT.md): independently
  verifies source, joined price feeds and sparse-mask/volume provenance, then
  compares eleven outputs and preserves every disagreement. 331 → 473 matches out
  of 528 with unchanged tolerance: sparse VWMA/MFI and dense HMA7 now match
  all 48 rows. Still 47 mismatches for sparse HMA and 8 in VWAP bands.
- [Dart runtime](../runtime_probe/ANDROID_STAGE13.md): real two persistent
  Dart isolates + C/CPython FFI on a Linux host. Five fresh runs, 25/25
  deterministic responses, isolated in-flight cancellation and reuse;
  Dart static analysis clean. Stage 12 actual x86_64 Android guest remains
  the prior hardware-bound evidence. New physical ARM64 and on-device Dart
  were not verified. No app/chart integration or APK.
- [AHV10 full native state](../ahv10_stage13.md): exact original source
  fingerprint and 87 original Inputs verified. All four private frozen
  regression gates passed. First full native comparison: 11,481 time-aligned
  rows and **183,511/183,696 matches**, 185 differences. New native chart
  revisions affect 112 rows (56 opens, 53 closes, 108 volumes; no high/low
  changes). The old and fresh datasets are separate; strict all-state
  acceptance is not passed. The earliest equity delta is fully explained by
  a 0.085 change in Gold close on a 3.1-unit position; this does not by itself
  explain all residual differences.

## Quant Lab and venue scope

- [Research process recovery](../RESEARCH_PROCESS_RECOVERY_STAGE13.md):
  two real SIGKILL crash boundaries, durable lease transfer, stale-writer
  rejection, exactly one publication, unchanged research bytes and no holdout;
  deterministic and blocked roles are explicitly distinguished. [Desk cycle](../DESK_WITNESS_STAGE13.md): two actual offline runs; 17 audit events, 896 variants, ten executed deterministic roles and three protected observation-only roles.
- [Kronos decision](../forecast_stage13.md): optional/off by default, stored-path
  reanalysis only. The bounded synthetic comparison favors simpler lines of
  comparison under several costs; paper/live/holdout/approval are denied.
  No inference about realized trading returns or an independent training cutoff.
- Binance Spot public read-only reconnect is measured, never used as proof
  of continuous production stability. cTrader remains read-only and no
  session or scope is fabricated. Full LEAN remains blocked before runtime;
  prior isolated component evidence is unchanged.

[Master acceptance](MASTER_ACCEPTANCE_MATRIX.md) and [Pine compatibility](PINE_V6_COMPATIBILITY.md).

## Model/engine responsibilities

| Component | Scope of use | Stage 13 disposition |
|---|---|---|
| VectorBT | Fast causal research parameter screening | Keep offline; never a fill-price truth source. |
| Freqtrade | Independent backtest and research-only exchange simulation | Keep comparison profile; no live configuration. |
| Backtesting.py | Small reproducible baseline | Independent verification only; no production dependency. |
| NautilusTrader | Tick/L1/L2 and fill-queue experiments | Keep as a separate research adapter; do not modify Pine to match its liquidity logic. |
| Jesse, vn.py, Hummingbot | Additional diagnostic references | Do not select production dependencies; no measured advantage over current engine roles. |
| QuantStats, skfolio | Research diagnostics and portfolio simulations | Exercised within the Stage 13 deterministic desk, not acceptance or order authority. |
| LEAN | Candidate independent broad execution engine | Official registry/auth/releases/NuGet attempts timed out before HTTP; no local OCI runtime and separate network namespace unavailable. Launcher not run. |
| FinGPT | Experimental | A licensed, pinned, runnable weights package was not verified; no dependency introduced. |
| Gen AI | Optional local advisory schema | Local typed-shape tests exercise untrusted text restrictions. Optional actual SDK is absent; no client or API call. |
| Kronos | Optional research diagnostics | Off by default, excluded from acceptance and execution; compare future approved alternatives rather than keeping this a platform dependency. |

The Binance run had two genuine public Spot holds of 61.103 and 61.098 s,
accepted 607 + 605 consecutive diffs, zero safety violations or nonmonotonic
acceptances and revoked quote on disconnect. Reconnect and REST+WS re-sync
take about 7.13 and 9.00 s in these two starts. This is not a claim of
24/7 availability, adapter load/backpressure tolerance or cTrader recovery.


## Repeatability and size checks

Two fresh synthetic EMA/series-history invocations per size hold identical
output SHA at each scale. 100,000: 6.0972/6.0972 s, peak RSS 14,848/15,092 KiB;
1,000,000: 67.2376/64.8027 s, peak RSS 15,104/15,092 KiB. These are sampled
host observations under concurrent workloads, not repeatable optimized
speedups or a mobile benchmark.

## Fractal drawing correction (separate observer)

A second [append-only observer](conformance/fractal_drawing_observer_stage13.pine)
recorded ordered visible drawing objects, including coordinates and label text.
The exact same first-loaded bar and market feed were used. Before the change:
all 576 box snapshots and label snapshots matched, as did all per-kind counts,
but **0/576** ordered line snapshots matched. First divergence was two vertical
lines inherited from preceding hours. Bare `ta.tr` had incorrectly used the
previous conditional call's close instead of the prior committed chart candle.
The change fixes the built-in variable, not the indicator or references.
It supports variable history and retains the prior committed close across live
revisions. The separately implemented function overload is not generalized.
After the change, **576/576** rows match all three drawing kinds exactly:
11,809 line, 2,755 box and 2,709 label instances over the snapshots.
No unobserved style, callback sequence, GC ordering or intrabar state is inferred.
