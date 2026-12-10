# TradeLab Stage 23: authenticated reopen and replay repair

Baseline: [8bd5625](https://github.com/775878805Osamaha/TradeLab/commit/8bd56253b426dd42963d8630a2505032727bfebf).
Core: [5e47c13](https://github.com/775878805Osamaha/TradeLab/commit/5e47c1380c3ff23cff1a6c99edb21945dcecc308).
The [draft PR](https://github.com/775878805Osamaha/TradeLab/pull/761) stays
unmerged. The [master matrix](MASTER_ACCEPTANCE_MATRIX.md) is the release gate
list. No production chart, risk or data source changes, new trade authority,
Android APK build or final holdout access.

## Replay integrity and startup

- Directory discovery uses each existing authenticated pack directory. An
  authenticated directory entry is **not** verified checkpoint state. Every
  seek still authenticates the record and parameters, verifies its delta base
  commitment, checks decode/graph bounds and enforces the causal cursor.
  [Reopen protocol](../runtime_probe/REPLAY_AUTHENTICATED_REOPEN.md).
- The final integrated fixed-32 index contains 359 anchors in 24 packs,
  49,508,970 bytes, zero rejections/evictions, 251.782 s wall / 248.266 s CPU
  to build, peak 123,592 KiB RSS. The 11,481-bar build produced 238 closes and
  461 executions.
- Fresh process: input load 0.454 s, store open 0.324 ms, Replay setup 0.364 s,
  signed directory check 0.306 s and one nonanchor seek (6 bars forward) 0.382 s.
  Separate full read-only audit: 359 deep verifies in 105.421 s, zero writes,
  RSS 109,860 KiB. These are not interchangeable operations or Android results.
- TLRBN002 stores the private trace column layout as an ordered scalar, not a
  process-specific cached tuple identity. Script reference identity is
  preserved, including different equal tuples and true aliases. Old packs
  fail closed, with no rewrite. This is not general equality-based interning.
- Seven actual full-index Linux corruptions repaired in the V2 witness.
  The integrated engine separately repaired the previously failing base
  11040 and delta 11072 (6.055 s / 6.019 s; 32 bars each). All 24 original
  pack hashes matched exactly, only the damaged pack was touched, all 359
  anchors retained, and the frozen continuous state / 238 closes / 461
  executions matched. In the V2 fault campaign, stopping a worker during
  a write, cancellation and ENOSPC preserved committed packs and a clean
  restart repaired the fault. Fault injection never touched the valid index.
- Iterative typed decoding retained original type/precision/depth/edge/
  cancellation and graph checks. ABBA on 25 actual authenticated payloads
  found decode-only median process CPU about 106.4 → 84.3 ms. In a separate
  64-target fixed-layout whole-transition ABBA, the median of wall
  medians was 515.9 → 495.5 ms, equal state hashes; this is not all-cursor
  p99 evidence. Storage caps remain 64 MiB / 24 packs / 8 MiB per pack.
- The first experimental fixed-24 attempt is excluded. Its benchmark script
  directory accidentally shadowed the runtime's V2 binary writer with a
  standalone V1 module. The authenticated record was correctly rejected at
  the first real disk restore. Six sampled records confirmed the header
  mismatch, and a separately created canonical V2 checkpoint at cursor 24
  restored exactly with zero bars. No validation was weakened; repeated
  experiments use the canonical module path and safe Python import mode.
  The canonical V2 fixed-24 build then retained all 479 authenticated
  directories in 65,832,671 bytes, 255.135 s wall, 124,212 KiB RSS,
  24 packs, zero rejections/evictions. This is opt-in analysis; fixed-32
  and disabled prefetch remain the defaults.
- An independent exclusive wall witness instrumented only coarse boundary
  calls on 16 exact off-anchor seeks. Per-seek median shares: binary
  decoding 38.44%, causal bar execution 32.14%, graph reconstruction
  and references 20.71%, decompression 0.77%, binding/restore 0.20% and
  final-frame copy 0.12%. Medians computed per phase need not sum to
  one hundred. Detailed AST, TA, MTF, broker and drawing profiles are
  separate with instrumentation overhead labeled; these are not guaranteed
  shares under cold filesystem or Android IO.
- The isolated throughput ABBA reproduced exact digests on 100k and 1m
  synthetic EMA/history bars. Median of wall arms: 5.43 → 5.18 s (100k)
  and 46.22 → 47.44 s (1m). This does not prove an engine-wide speed-up.

## Full Replay measurements

All 4,170 ordered actions matched the independent uninterrupted causal
reference exactly on each claim below. Digest:
23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba.
Timing includes final frame construction, not the subsequent oracle hashing.

| Runtime / layout | Completed actions (serial sessions) | Indirect indexed seeks | Median | p95 | p99 | Max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Stage 22 / fixed 32 | 2,179 + 1,991 | 3,502 | 0.610 s | 1.004 s | 1.193 s | 1.501 s |
| Stage 23 / fixed 32 | 3,954 + 216 | 3,502 | 0.509 s | 0.780 s | **0.929 s** | 1.156 s |
| Stage 23 / fixed 24 (diagnostic) | 2,763 + 1,407 | 3,425 | 0.464 s | 0.681 s | **0.807 s** | 1.105 s |

The command host transport stopped the first Stage 23 process. The 216-action
suffix restored and validated the previous cursor before measuring resumes;
the independent causal digest remained the same. The fixed-24 comparator
was interrupted by the same host event and likewise resumed using its
validated predecessor. Stage 22 also needed two serial sessions. These are completed serial sequences, not uninterrupted
single-process timings and not pooled results from simultaneous shards.
The fixed-32 Stage 23 Linux timing clears the target within this measured
scope, not a physical-device threshold. Twelve indirect seeks took at least
one second; p99 does not mean every individual seek was under one second.
Fixed-32 remains the default with 57,331 reprocessed bars; fixed-24 processed
41,774 but used approximately one-third more storage, leaving
only 1,276,193 B of aggregate headroom. The separate fixed-layout ABBA
covered 127 identical disk targets per arm. Across arms, fixed-24 reprocessed
1,539 instead of 2,059 bars with median wall medians of 482 vs 504 ms;
tail overlap and the storage margin do not justify a default switch.
After that gate was measured, a fresh off-grid cohort of 256 unique cursors
outside the earlier oracles was generated from continuous Stage 22 execution
with no checkpoint access. Stage 23 fixed-32 matched all 256 on disk, with
p99 0.746 s and maximum 0.759 s in this separate uninterrupted Linux run.
Those 256 do not replace or dilute the full 4,170-action statistics.

A separately timed, genuinely **unindexed** first visit to cursor 6,000
reprocessed all 6,000 bars in 42.327 s wall / 42.323 s CPU, with loading/setup
0.835 s separately and peak RSS 106,080 KiB. It matched the independent
state hash; it is not an indexed or warmed result and not an instantaneous
alternative. Earlier cold wall observations under different system load do
not alone establish a causal speedup.

## Language, strategies, visuals, Android and feeds

- [Pine v5/v6 trade-ledger API](PINE_TRADE_LEDGER_STAGE23.md): actual entry
  and exit observation APIs; scoped local fractional and FIFO/ANY tests,
  constant-time reads. Native probes are separate; no new native broker
  parity claim or broad language certificate.
- Scalar compiled expressions and specialized positional binding were
  differentially tested on full Fractal. Both retained 78/78 native events
  and exact hashes in their separate ABBA runs. Median process CPU regressed
  33.001 → 33.944 s and 35.303 → 35.940 s respectively; neither was
  adopted. Independent instrumented run counted 14,182,057 AST evaluations;
  scalar-plan target tags account for 14.34% of calls, not time.
- Final integrated Fractal: 78/78 native events, 576/576 ordered geometry and
  text snapshots. Styles, native realtime and device motions are separate.
  Four private frozen AHV10 gates passed on the integrated runtime. The
  separate refreshed-feed diagnostic gave 183,696/183,696 state values
  and 11,481/11,481 capital-held observations. Confirmed cumulative
  drawdown matched 11,481 observations on each feed. An actual native tick
  path or private pending book is not inferred from historical arithmetic.
- Final integrated Forever: 180/180 historical ordered events over 10,944
  bars and 157/157 in the archived Replay. The diagnostic graph peak is
  still 185,017 live cells and 53,502 references; 198,968 KiB sampled
  peak process RSS, 808.813 s wall on this run. It first exceeded the
  unchanged app cap of 100,000 at bar 7,275. No general resource policy
  was adopted and the 14 older native discrepancies remain unexplained.
- [Visual protocol](../runtime_probe/VISUAL_MOBILE_STAGE23.md): mobile
  TradingView JPEGs vs actual Flutter render from the matching official
  Binance closed 5m window. Of 95 closed bars, 56 light/55 dark could be
  compared in the common A/B set. Median center/width residual: 1 px.
  A color threshold artifact explained a 47-pixel wick-core discrepancy;
  the opaque snapped variant was not adopted. Diagnostic heatmaps are not
  a pixel-exact certificate or physical motion measurement.
- [Phone-only Termux](../runtime_probe/ANDROID_STAGE23_TERMUX.md): archive
  SHA-256 920bb6436c6e243a30c103725c2c7c780003c4d8f91eb5c25dd383421289b170.
  This rewraps the exact delivered Stage 22 native synthetic payload, not
  the final Stage 23 ARM64 engine. Three Linux C/CPython tests on the exact
  payload each matched five frames and both cancellations via a transport
  double. Physical Android/loopback support and Flutter remain unverified.
- Public Binance BTC+ETH: 345.069 s, 4/4 WSS upgrades, 4/8 verified symbol
  windows, 2/6 adjacent symbol recoveries, 3,206 accepted updates and zero
  observed stale/sequence violations. REST: 4/16 accepted snapshots,
  10 CONNECT response deadlines, 2 HTTP 503 responses after successful
  tunnel and TLS. The independent official connector returned valid
  books for both symbols during the test; global provider outage not
  established. Authorized cTrader read-only session unavailable.

The tested code and fixtures-without-private-data commit is
[1b132d7](https://github.com/775878805Osamaha/TradeLab/commit/1b132d7fda16df98607529eab84cba44f0cbf9c3).
Six GitHub CI jobs passed: [Quant CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48627028955)
and [Flutter no-APK CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48627029011).
The first CI run caught a test fixture with an extra empty vector beyond
the allowed depth; only that test's valid-depth construction changed,
not the bounds or production runtime.

Full execution receipts, logs, isolated comparison images and manifests
are private owner deliveries, not repository data fixtures.
