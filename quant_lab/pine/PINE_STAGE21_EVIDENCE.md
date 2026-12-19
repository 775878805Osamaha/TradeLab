# Stage 21 release-gate evaluation

The code tree is rooted at remote `67f0a37d0aefad6a430769bb1aa78c52f9b0f62c`.
[Exact integrated code](https://github.com/775878805Osamaha/TradeLab/commit/c4b397be50f99d01bc33d8dbdbf89fb9913208f3),
[Quant CI (5 jobs)](https://github.com/775878805Osamaha/TradeLab/actions/runs/48598895248),
[Flutter CI (no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/48598895103).
The [acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md) keeps deployment and parity separate.
The original data, scripts and private output archives were not published.

## Replay

Restore uses exact-type scalar/reference dispatch while retaining graph,
identity, finite value, depth, authentication and allocation guards. The
execution path fuses constant/name resolution without changing precedence
over script variables. No unsafe deserialization, mmap claim or lazy state
exposure. The 64 MiB / 24-file / 8 MiB per pack limits and stride 32 stay
unchanged. Stride 16 was not promoted without retention evidence.

A trusted isolated worker now resumes `prepare_index` after interruption or
replacement. Only a fully authenticated, schema-restored, exact anchor
counts as reused. Repeated preparation does not rewrite those anchors or
move the visible cursor. A damaged non-base anchor was reconstructed from
a valid prior state through the real worker; broken base/dependent layouts
fail closed. A six-anchor frozen AHV10 experiment wrote 446,032 bytes, then
tested interruption after 384 bars and fresh-worker continuation: three
reused anchors, 384 remaining bars. Completed restart reused all six, wrote
zero bytes and evaluated zero bars (1.469 s including verification on the
separate performance tranche). It does not certify complete index build time.
See the [resume design](../runtime_probe/REPLAY_SEGMENTED_INDEX.md).

Stage 21 used the exact integrated runtime fingerprint
`774b29dd948522e2b9187a31b81dc8ccf1ed6994e621988c0e2385115d8a4594`. All **3,170/3,170** ordered
seeks matched a separate continuous causal oracle (170 legacy, 2,000 prior
independent and 1,000 disjoint new positions); 3,122 unique cursors. Parallel
correctness shards and a fresh, single-process pinned timing run agreed
on the same ordered digest `75d24cd7f62745a5e73d203f059b7effa35ec76739a0e62d95b8ed82fa7e981f`.
The 1,000 new positions excluded prior positions and exact grid anchors.
Causal results remain 238 closes and 461 fills. No holdout opened.

| Measured group | Wall result |
| --- | ---: |
| Causal index preparation, 359/359 anchors, 24 packs | 343.66 s wall, 340.32 s CPU, 49,465,952 B, 125,848 KiB RSS |
| Cold process/data setup | 1.539 s |
| Unindexed first visit, independent cursor 6000 | 76.27 s wall, 76.03 s CPU, all 6,000 bars |
| First disk visit, 2,646 seeks | 1.400 s p99 |
| Exact disk anchors, 62 seeks | 0.688 s p99 |
| All arbitrary indexed disk, 2,624 seeks | **1.401 s p99** |
| Newly selected arbitrary disk, 880 seeks | **1.096 s p99** |
| Active/warm, 484 seeks | 0.233 s p99 |
| Backward, 1,384 seeks | 1.386 s p99 |
| All 3,170 seeks | 0.643 s median / 1.143 s p95 / 1.389 s p99 / 1.812 s maximum |

Legacy p99 was 1.489 s in the complete test and 1.226 s in
a separate repeat with the same 170 outputs. Two prior 1,000-action cohorts
had 1.419 and 1.383 s p99; new
1,000 across all tiers had 1.092 s p99. Whole timed run:
42,715 reevaluated bars, 1925.5 CPU
/ 1964.7 wall seconds, 125,616 KiB peak
RSS. Timings include final frame construction, not the extra test-only hash
comparison. This host was shared; comparisons with Stage 20's broad run are
not controlled speedups. **The 1 s arbitrary gate failed.**

Separate throughput comparison: pinned 32-target ABBA of the Replay code
tranche saw median 573.03→514.08 ms (27/32 paired faster), not a p99 result.
On the final integrated engine, independently random 32 navigation triples
(128 ABBA outcomes) had matching hashes; charged median including
speculative work was 1.187→1.461 s. Prefetch stays off.


## Visual and motion

The exact 186 original BTC 5m candles were rendered with Flutter in the
isolated harness. The baseline raster is byte-identical to Stage 20.
Tracing the 14 px Stage 20 top-wick outlier back to the archived native
image finds an overlapping black exit label. The original observation was
retained and the exclusion was counted, not treated as a corrected native
endpoint. On the same 20 independently usable silhouettes, the optional
compact style changes median outer-width error 1→0 px (15 improve, 1 worsens,
4 unchanged), while max bottom-wick error worsens 3→4 px. Channel changes
and annotated geometry are separate. The compact style remains isolated;
not a production default. A clean native light/dark PNG was not captured:
the TradingView browser renderer crashed after displaying the chart header.
No dark-to-light comparison, native body-height result, fresh native motion,
or screen-rate/device measurement. Owner-only images include the archived
source JPEG, baseline/compact Flutter PNGs, overlay, heatmap and crop of the
occluding label. [Visual acceptance contract](../../flutter_app/tool/PINE_PIXEL_QA.md).

## Device, resource and integration gates

The ARM64 archive was rebuilt twice byte-for-byte from the source tree
above (905 payload files; prior reviewed C/link products unchanged).
Synthetic campaign and a separate purpose-built, owner-local USB phase:
only reviewed summary requests are staged after same-target/same-boot
preflight and synthetic smoke; compare Linux hashes, require successful guest
exit and reject incomplete output. No private cases shipped, no Internet
ADB or remote reservation. The actual host C/CPython and Python stdio
matched across 9 synthetic size/mode combinations (3 repeats each per
runtime); this is not Android. The [Arabic local runbook](../runtime_probe/ANDROID_STAGE21_PRIVATE_PHASE.md)
specifies the private receipt and current full-script contract limits.
The next step is the owner's ARM64 device receipt; device CLI and Flutter
lifecycle/motion are separate. No APK was built.

Opt-in Linux supervisor now checks explicit memory headroom and thermal
input before execution, periodically during work and before publication. It
terminates an actual isolated child on pressure, rejects incomplete results
and releases reservations. No automatic policy activation, numerical cap
changes, Android sensor claims or promotion of Isolated Analysis. Actual
phone admission needs same-device RSS, thermal, CPU and worker-concurrency
evidence. Default Forever still rejects live graphs above 100,000 cells;
14 old native differences remain unexplained without new evidence.
The full diagnostic produced 180/180 events on 10,944 bars, with a peak
185,017 reachable cells / 53,502 references and first app-limit crossing
100,096 at candle 7,275. Peak RSS 205,804 KiB; 868.18 CPU and 1120.32 wall
seconds on the shared host. Do not interpret this as a whole-run speedup
or policy proof. The separate original Replay archive retained 157/157
ordered events. Pinned archived ABBA CPU was about 102.01→99.90 s (two
per arm; wall perturbed by shared contention).

The Flutter workspace invalidates cached index plans when editor scripts,
files, feeds or market context change; an old pending worker cannot publish
its progress or error into the next plan. The Linux Flutter integration
check used real compiled native-service initialization, a saved-script
deletion and a host-supplied new plan; widget checks also covered cancellation
and late arrivals. No Android worker lifecycle or production chart switch.

## Pine, broker, OHLC and market access

- Bounded v5/v6 session-clock projection for named or positional arguments,
  shortened intraday bars, explicit timezone, DST and split/overnight sessions.
  Reject ambiguous alignments and calendar requests without exchange
  schedules. 96 locally checked values per dialect on the staged probe;
  no new native observations. Archived native 528 TA and 84 nested values
  independently rechecked; existing unsupported dynamic/realtime semantics
  are still refused. See [session scope](SESSION_CLOCK_STAGE21.md).
- Historical fixed-quantity same-direction market pyramiding (2–8), multiple
  IDs and sizing a FIFO close by its linked ID. A single fill can produce
  multiple ledger rows. Local 17-bar 8-close-row / 10-fill witness, authenticated
  checkpoint restoration, paper worker rejection/recovery. Native FIFO and
  trailing-stop probes stopped before editor submission after TradingView
  renderer failure. Prior 98/98 x3 amendments, 262 reservations and 277 OCA
  stay scoped. No generalized margin, intrabar or Bar Magnifier certification.
- Read-only Binance opt-in attribution separates transport and REST
  response headroom within the existing watchdog. In the public ABBA,
  legacy and split each validated 2/4 BTC/ETH holds. Two actual split HTTP 200
  snapshots finished at 11.012 and 11.115 s, beyond the old nominal
  11 s budget. No improved continuity or causal reconnect speedup established.
  The split-failure WebSocket had ~0.94 s left after transport ready and never
  finished Upgrade. Stale quote fencing tested; no provider-origin incident
  inferred and the production path is unchanged. No new authorized cTrader
  session was used.
- The chart, accepted providers and risk policy are unchanged; the sealed
  final holdout remains untouched. Kronos remains disabled by default.
  LEAN, FinGPT and Google Gen AI remain outside release acceptance.

- The four private AHV10 gates completed on this exact integrated Pine
  fingerprint, including separate original/observer 234 closes and 453
  fills, extended 238 closes and 461 fills, 15 margins/remainders, 238
  realized points and the 21 workbook metrics. With the matching newer
  main-chart feed, 183,696/183,696 observed fields and 11,481/11,481
  capital-held values matched. The cumulative confirmed drawdown matched
  11,481/11,481 on both frozen and fresh versions independently. Native
  pending order state and actual intrabar path were not inferred.
- Fractal retained 78/78 native ordered historical events and 576/576
  archived geometry/text snapshots independently. Not a claim for styles,
  live rollback or raw device pixels. Strict causal execution still rejects
  unsupported future-capable HTF requests rather than altering the originals.
- The separate extended public Binance split run verified 6/6 60-second
  symbol holds across two forced outages; 3,622 accepted diffs, all four
  adjacent symbol recoveries and no stale/sequence violation. This bounded
  confirmation does not erase the mixed ABBA and is not production evidence.

## Full-engine measurement scope

Uninstrumented pinned Fractal ABBA (10,944 bars; two observations per arm)
observed median CPU 38.39→35.86 s, wall 41.25→35.90 s, and 51,674→51,904 KiB
peak RSS medians. 78/78 event ordering and output hash unchanged in all four
runs. The host was shared and sample is small; this is not a device or
general latency claim. The separate instrumented language tranche profile
shows 14.18 million evaluation calls, 27.92 s self; blocks and argument
binding are subsequent hotspots. Profiling overhead is not included in the
ABBA figures. The separate synthetic history/EMA ABBA retained exact
hashes but did not improve median full execution (100,000 bars, 4.74→5.14 s;
1,000,000, 48.29→48.69 s). Additional resource and performance receipts
are private; these synthetic runs never substitute for the actual scripts.

## Audit delivery

Only source, independent test harnesses and non-sensitive results are
committed. The private owner archives carry replay checks, benchmark
classification, published scope counts, unchanged reference hashes and
SHA-256 manifests. No model reference input, auth material or checkpoint
contents are in Git. These results do not grant release or enable
the experimental chart, worker policy, live orders, or an APK.
