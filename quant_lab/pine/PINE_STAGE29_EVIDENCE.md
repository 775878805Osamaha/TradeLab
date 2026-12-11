# Stage 29: Replay on ARM64, phase attribution, and isolated runtime changes

Baseline: `ca9d6c5e232e748914ead1a4d0a4a849a55354f7` on the integration branch.
The production chart and runtime switch, risk policy, data sources, holdout and
resource limits are unchanged. No APK was built or main-branch merge made.

## Physical Android and Replay release decisions

The two original owner receipts independently agree on the Stage 28 deck, the
pinned Stage 27 engine, 11,481 candles, all 638 anchors, no rejected or evicted
checkpoint, and exact parity across 4,170 ordered movements. The device is
Samsung Android 13 (API 33) arm64-v8a, 4 KiB pages. The seek run used plain C
for 3,602 disk restores and replayed 31,037 candles. The ordered case SHA-256
is `23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`.
Build receipt SHA-256:
`f62793e4517a4cc39898834bbbb8da8e3e6ecd07d80879e82a053b716f37a9fb`.
Seek receipt SHA-256:
`c76faa5f909497f833e7d50571e3a959f39af6d325c71d79fcc727a14c9ee4f1`.

| Physical cohort | p50 | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| All 4,170 | 454.076 ms | 749.559 ms | 848.149 ms | 1,092.691 ms |
| 3,364 arbitrary disk-indexed (non-anchor) | 497.659 ms | 765.758 ms | 856.738 ms | 1,092.691 ms |

The full seek command took 1,812.969 s elapsed and 1,786.565 s CPU; peak RSS
was 131,504 KiB. This is a **correctness pass, performance failure**, not
Flutter/Android integration or independent device attestation. Aggregate CPU
is not per-action or per-stage proof. The receipt does not expose an exact
count of movements at or above one second, only that there was at least one.
Even the exact-anchor phone subset (238 actions; no repainted candles)
had 537.719 ms p99. More anchors alone cannot close this gate.

The [Stage 29 diagnostic](../replay_lab/STAGE29_TERMUX_SEEK_DIAGNOSTICS_AR.md)
reuses the existing phone index without rewriting it or replacing either
receipt. Seventeen chosen seeks repeat in ABBA (A clocks only, B instrumentation).
It emits only sanitized phase, scheduler (when available), GC, count and
exactness information. The Linux dry run verified 68/68 and unchanged index.
It is not a phone run or a p99 acceptance test. No previous phone proof needs
to be repeated. The browser/Termux results must not substitute for product
Flutter tests.

### Integrated signed index and host verification

A new 638-anchor index was built under the Stage 29 Pine runtime fingerprint,
not opened using the old provenance. It retained 61,753,566 bytes in the
same 24-pack geometry, with zero rejections or evictions, 238 closes and 461
fills. Observed build elapsed 383.845 s, process CPU 311.700 s, peak RSS
118,916 KiB. Another correctness test briefly shared the same core during
construction, so this is not a clean same-host speedup claim. An exact 4,170
movement test and a same-core-load repeat use ordinary C, not shared tokens.
An isolated sequence-binding prototype on the original signed Stage 27 corpus
kept all 4,170 ordered results, but ended at 572.612 ms arbitrary p99 and
1.262 s maximum. The directional 230-move ABBA did not repeatedly favor it.
It did not enter the integrated runtime.

Both integrated Linux runs completed in a single process per run with plain C,
all 4,170 projections exact, 31,037 replayed bars, and the same 638 signed
anchors. The companion in the loaded run used 262.701 CPU seconds in
1,048.939 elapsed seconds (~25% on the same pinned core).

| Complete run | Arbitrary p50 | p95 | p99 | Overall maximum | All moves ≥1 s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Stage 28 repeat, no injected load | 277.020 ms | 447.732 ms | 558.995 ms | 3.284 s | 3 |
| Stage 29 integrated, no injected load | 233.714 ms | 338.519 ms | 407.178 ms | 0.748 s | 0 |
| Stage 28 repeat, same-core load | 365.868 ms | 576.629 ms | 693.877 ms | 3.050 s | 5 |
| Stage 29 integrated, same-core load | 297.269 ms | 407.060 ms | 450.821 ms | 0.650 s | 0 |

Stage 29 seek worker peak RSS was 117,288 / 117,252 KiB, with elapsed
831.006 / 1,047.111 s (CPU 828.867 / 782.401 s). All eight designated old
outlier ordinals were kept. The two Stage 29 host runs meet the numerical
target within these conditions. They are different sessions, not an ABBA
causal estimate attributing the entire improvement to one patch. Release
performance and physical Android remain open. No token sharing or resource
budget changes were made.

### Old slow movements, retained without filtering

| Original condition | Ordinal | Elapsed (s) | Process CPU (s) | Elapsed minus process CPU (s) |
| --- | ---: | ---: | ---: | ---: |
| no injected load | 187 | 1.073 | 0.770 | 0.303 |
| no injected load | 188 | 3.284 | 1.792 | 1.491 |
| no injected load | 223 | 2.849 | 2.471 | 0.378 |
| same-core injected load | 155 | 1.650 | 0.518 | 1.132 |
| same-core injected load | 156 | 3.050 | 0.425 | 2.624 |
| same-core injected load | 157 | 1.816 | 0.537 | 1.279 |
| same-core injected load | 158 | 1.032 | 0.432 | 0.600 |
| same-core injected load | 181 | 2.704 | 2.147 | 0.557 |

The old traces cannot attribute the difference to runqueue versus blocking,
or the CPU time to GC versus reconstruction/interpreter. A fresh instrumented
prefix sampled the same ordinals: the scheduler accounted for large portions
of elapsed time in the new run, and collectors timed actual GC callbacks.
At new ordinal 223, e.g., thread CPU was 295.5 ms, runqueue delay 293.3 ms,
with generation-2 GC 101.2 ms of CPU and graph construction/binding 74.3 ms.
That is not evidence that GC caused the original 2.471 s of CPU. The separate
68-move host run's observed median exclusive CPU was 92.8 ms for graph materialization
and reference binding together, 65.0 ms for causal execution including runtime
output, 9.4 ms for native C decode, 4.4 ms for inflation, 0.24 ms for HMAC
and 0.18 ms for filesystem reads. Major and minor faults, voluntary and involuntary
switches, and actual GC are recorded in the sanitized raw evidence. No
binary phase is presumed to have the same ordering or duration on ARM64.

## Cold AHV10 and strategy broker

Same-core, exact 6,000-bar ABBA: transaction ownership changes reduced median
elapsed time 27.878 → 24.867 s and CPU 27.350 → 24.637 s, with essentially
unchanged peak RSS (82,792 → 82,800 KiB). All four causal state digests match.
Clone only mutable owned TA state using the original alias memo. The table
binding and validation changes avoid per-tick temporary containers while
preserving argument order, error precedence and rollback. The unindexed
10-second target **remains open**. Table COW and a separate argument-binding IR
failed to show reliable benefit and were not adopted. Four private AHV10
gates matched the prior values and ledger, including 234/453 frozen and
238/461 extended, with 15 margin executions and 2,673 legacy native monitored values. The separately fresh historical
comparison again matched all 183,696 values and 11,481 capital-held values;
frozen observations and unobservable native intrabar trajectories are not
inferred from that replay. The integrated Fractal runtime retained 78/78 events and 576/576 geometry/text snapshots.

[Native v6 confirmed-close stop-market witness](PINE_BROKER_IMMEDIATE_STOP_STAGE29.md):
added a guarded new standalone, strictly better-priced stop-market path.
Native v6 next-open fill matches the in-scope fixture. The discriminating gap
back, short, on-close and v5 cases remain **local** proof only. This does not
close broad Pyramiding, FIFO/ANY interaction, trailing-stop, Bar Magnifier,
MTF/realtime or diverse margin parity.

## Forever: forward observations are not liveness proof

The isolated audit distinguishes Pine-language field reads before overwrite,
overwrites, shallow copies and categories it does not trace, rather than
calling every reachable cell required. The exact original source functions
provide concrete counterexamples to pruning old array tails: repeatedly
removing the penultimate SwingPivot exposes deeper timestamps, and the oldest
AnchorPivot can later contribute its original price and swept status. One
finite suffix without a read is not proof of safe deletion. A representation
that reduces actual allocation without changing the logical charge remains
distinct from lowering the 185,017 logical cells. In the previous-runtime
diagnostic at bar 7,275, 3,068 of 72,395 instrumented original UDT slots
were directly read on the remaining candles. At the 185,017-cell peak,
4,756 of 133,646 instrumented original UDT slots were read over the final
113 candles, 128,888 were not observed, two were overwritten before observed
use, and 51,371 cells were outside the observer. Those counts do not prove
any cell disposable. The base diagnostic matched 180/180 historical events
and 157/157 archived. The integrated runtime independently matched 180/180
historical and 157/157 archived. The instrumented historical run is a parity
and field-observation test, not an engine performance comparison. No cells are removed; the 100,000 release limit and the existing
diagnostic limit remain unchanged.

## Chart, worker and market data

The opt-in isolated Flutter crosshair now uses an independent paint/repaint
layer without rebuilding or repainting the ruler and candle plot on each
inspect pointer update. The targeted regression checks output identity,
paint invalidation, Replay rewind and disposal. This does not change the
production chart. The native TradingView browser renderer did not furnish a
new matched PNG; there is no new native multi-DPR or motion claim. The Linux
native C + CPython + Dart path and authenticated worker restoration remain
separate from Android integration. With explicit APK approval, capture native
worker startup/exit/restart, error/enqueue/generation fences, cancellation
cleanup, process RSS and Flutter frame timings during seek, pan and pinch;
record refresh rate, thermal state and touch-to-present separately. No
device APK or motion measurement is claimed here.

Binance first REST depth requests can rendezvous in a **research-only**
paired connection trial after the first diff for each symbol. Controls for
sequence, stale quote suppression, deadlines and source remain unchanged.
Official serial ABBA yielded 4/4 valid symbol holds each and 488 accepted
diffs each, with zero sequence/stale violations. Full first-fresh median
worsened 35.460 → 49.039 s. The first transfer sent CONNECT without an observed
reply in all three pairs; no connection assignment was observed for the
second at that stage. No successful multiplex reuse and no provider-side
blame can be inferred. The paired trial and previous short timeout both
remain disabled. cTrader read-only was not tested without a session.

## CI and evidence custody

[Python 5/5 jobs](https://github.com/775878805Osamaha/TradeLab/actions/runs/48682386965)
and [Flutter historical range, chart and isolated native journey](https://github.com/775878805Osamaha/TradeLab/actions/runs/48682386968)
passed on `29a953a95565f3aef4e77ef93269b7092e0d8243`. The Flutter log explicitly
records the new crosshair repaint/rewind test passing. The audit archive
contains raw non-price Replay timing rows, independent recomputation code,
phase diagnostics, opted-in feed observations and file-level SHA-256.
Private sources, market series, APKs and signing keys are excluded.
