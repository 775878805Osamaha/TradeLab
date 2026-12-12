# Stage 30: physical Replay evidence and isolated candidates

Base: `eeaffb3a2bd62398adf7732e7e7c99b94e063930`,
`integration/ai-quant-lab`, draft PR #761. No APK, holdout, main merge,
production chart, risk, budget, or source changes. Original phone files stay
in the owner's evidence, not in the Git branch.

## Verified on physical Samsung Android 13 ARM64

Both original bytes matched these independently provided SHA-256 digests:

- Build: `ec898ba77925516a77a7a853243a7cfb465692f55dd7e292ea552e76369801df`
- Seek: `ad043e4756842df8edda1a8447254503d0ce33b9913a1fb3cbe6cf7272cfb993`

The two original receipts identify the same pinned deck, Git tree, Android API
33 and 4 KiB pages. The approved verifier confirmed the complete 4,170-motion
ordered oracle digest `23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`,
638 checkpoints, 3,602 plain C decodes and 3,602 native graph binds, 238 closes,
461 fills, 61,753,566 B across the existing 24×8 MiB / 64 MiB bounds, zero
rejections or evictions, and 31,037 replayed bars. This validates receipt
consistency against the frozen oracle, not cryptographic device attestation.

| Physical Termux metric | Stage 28 | Stage 29 native binding |
| --- | ---: | ---: |
| All moves p50 | 454.076 ms | 321.112 ms |
| All moves p95 | 749.559 ms | 474.452 ms |
| All moves p99 | 848.149 ms | 538.289 ms |
| Arbitrary indexed p99 (acceptance) | 856.738 ms | 557.047 ms |
| Maximum | 1.092691 s | 1.495390 s |
| Seek peak RSS | 131,504 KiB | 89,984 KiB |
| Seek total elapsed | 1,812.969 s | 1,245.475 s |

The build on the new engine used 648.912 s total, 584.096 s CPU and
100,384 KiB peak RSS. This is not an ABBA comparison with the older phone
build. Distinct independent cohorts prove at least two seeks ≥1 second:
1.140727 s (first cohort) and 1.495390 s (second cohort). The original full
receipt provides **no full threshold count, ordinals, or per-phase clocks**.
The older 68-sample profiler cannot explain those two transitions retrospectively.

## Stage 30 implementation and gates

- Session-local opt-in suppresses only receipts for intermediate Replay bars
  that are neither returned nor checkpointed. Calculation, drawing/table
  mutation, validation, alert state, history, ledger cursors, and all final
  observable output still run. No Pine source, storage cap, or production default
  changes. See `test_pine_replay_quiet_bar_stage30.py`.
- The acceptance runner records **all** moves ≥1 s and the top 16 ordinal
  timings without filtering the suite. Optional `--profile-tail` publishes
  separately and records exclusive authenticated read/decode, reconstruction,
  native binding, apply, execution, frame copy and GC, plus thread CPU,
  off-CPU and scheduler wait where available. Profiled times cannot pass the
  physical performance gate. Build receipts split causal advancement, graph
  capture, and pack writes. The no-hard-link atomic publisher is unchanged.
- Flutter Replay transport uses bounded raw-byte views and decodes large UTF-8
  and JSON off the Flutter UI isolate. Native process tests include split
  multibyte UTF-8 followed by a malformed frame, worker retirement, and
  queued-request isolation. Not evidence about phone FPS or device lifecycle.
- Binance retires consumed bootstrap book / frame payloads before monitoring
  without changing publication, recovery, sequence, route or retry policy.
  Controlled local ABBA (101 buffered diffs) retained 12,911,786→536,281
  traced bytes at the first verified live read; same published sequence.
  This is retained fixture allocation, not actual reconnect latency or RSS.
- Versioned paired trailing activation extends fixed-quantity historical
  broker support; see [scope and native probe](PINE_BROKER_TRAILING_PAIRS_STAGE30.md).
  The official Pine rule is documented; do not mistake local tests for newly
  captured broker execution from TradingView.
- Headless Termux parity remains separate from Dart FFI / Flutter release,
  native visuals and motion, live Binance recovery and cTrader authorization.
  Forever's logical limit remains in effect; do not replace it with RSS.

## Local regression and original image evidence

The integrated Linux engine retained the frozen-R2 AHV10 observer comparison
(11,481 bars, 2,673 observer values, 238 closes, 461 fills, 15 margin events,
exact ledger digests), Fractal 78/78 and 576/576 geometry/text, and archived
Forever 157/157. These are not a fresh run of all four disjoint AHV10 suites or
claims about native realtime paths. Earlier full 183,696-value evidence is
unchanged, not counted as new Stage 30 work.

New original TradingView Chart Snapshot downloads: **four lossless 977 × 942
PNGs**, BINANCE:BTCUSDT 5-minute UTC, light/dark, two historical zooms.
Native-only red/green registration matches between the two themes at each
zoom; this is a provenance check, not a TradeLab pixel score. Native chart
CSV requested a paid upgrade; native unsaved Pine execution requested
sign-in. No purchase, sign-in, or saved changes. Exact aligned OHLCV, chart
pixels, multi-DPR and movement/touch measurements remain open.

The read-only offline Forever witness now keeps original-array-slot identity
through visible array operations. Frozen SwingPivot/AnchorPivot promotion
functions observed all 17/32 original slots in discriminating fixtures.
That evidence rules out simplistic tail pruning, not every possible
liveness reduction. The independent diagnostic again found 100,096 logically
live cells / 29,000 references at bar 7,275 under the existing diagnostic
cap, with 100,017 cells exclusive to FVG. The Standard 100,000-cell gate
therefore stays closed to admission. The speculative wide-array frontier
failed to show a meaningful speed/memory win on the archived model roots
and was not integrated.

## Measured engineering decisions

A same-index Linux seek ABBA (16 indexed targets per arm, all exact) did not
qualify the quiet-bar path as a speed improvement: median paired thread CPU
186.873→188.641 ms (candidate faster on 8/16). The controlled repeat of the cold four-arm 6,000-bar oracle matched all four
digests, with median wall 28.239→27.728 s, only 1.8% lower and inside the
baseline swing. GC callback counts 1,035→989 per arm; generation 2 remained
8 in each arm. This is not a reliable cold or GC tail speedup and does not
reach <10 s.
Keep this path opt-in and do not ask the physical-device owner to retest it
on the strength of correctness alone. A table-copy and audited-output
candidate were not qualified or activated.

The ordinary full Linux index took 279.366 s; the integrated quiet
candidate took 281.188 s, including 121.528 s graph capture, 95.337 s pack
writes, and 64.308 s causal advancement. They are complete observations,
not build ABBA. The experimental graph encoder eliminated repeated scalar
dispatch and field-set materialization. Its 25-anchor paired CPU ABBA was
99.247→87.431 ms for graph encoding, faster at 18/25 anchors, with identical
canonical binary bytes per sample. One separate full build took 272.275 s
(112.872 s capture) with the same 638 anchors and storage bytes. An independent read-only traversal
authenticated every checkpoint in both indexes and confirmed exact canonical
binary state bytes at 638/638 positions (ordered binary digest
`c004dd19aa8b95dac3c8cbf3e1b9a3709310cc55b4abb5de41d1b891a466ee1f`).
Remains experimental; no ARM64 speed inference or default publication.

A separate primitive-matrix validation patch avoids building temporary row
arrays without changing any logical graph charge. Matrix-heavy 120-bar
Pine ABBA was output-exact at 7.736→2.496 s (targeted synthetic workload,
not AHV10 or Forever). Kept out of the integrated engine so those measurements
cannot be mistaken for release performance.

The standalone Forever diagnostic completed 180/180 ordered events over
10,944 bars (no missing/extra/order-only events), peak 185,017 logical cells
and 53,502 references, digest
`c67afa2c23f5a6d92d0a8d2f2c432493666081a4c8c31e89787702af01a07c04`.
739.714 s and 104,216 KiB were diagnostic host observations, not a
controlled whole-indicator speed comparison against prior versions.

A fresh **read-only live Binance** probe used the approved public routes
with 30 s holds and one planned 5 s outage across BTCUSDT and ETHUSDT:
4/4 holds, both symbols re-synchronized, 1,216 accepted diffs, zero
stale-quote or sequence violations. From reconnect initiation, fresh
data returned in 19.947 s (BTC) and 18.319 s (ETH). WebSocket establishment
was 9.683/9.716 s, REST snapshot 10.218/8.509 s, validation and bridging
together under 8 ms in both. This separates local reconciliation from
transport but does not attribute the wire delay to Binance or prove a
natural-outage improvement. cTrader still has no authorized read-only
session here.

The full array-custody diagnostic independently retained 180/180 and the
same event digest. At bar 7,275 it tracked 27,701 original array slots:
899 were later read or yielded, 45 overwritten/removed without an observed
read, and 26,757 unobserved. At the peak cohort it tracked 51,371:
1,561 read/yielded, 45 overwritten/removed, and 49,765 unobserved.
Scope ends at the last confirmed archived bar; observations are a lower
bound and authorize **zero removals**.

## Full integrated isolated Linux Replay

One uninterrupted process, 4,170/4,170 exact against the four
independent development-oracle cohorts, with exact ordered fingerprint
`23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba` (also compared row-by-row to Stage 29). Retained 638 anchors,
61,753,566 bytes, 31,037 reevaluated bars, plain C decode and native
graph binding 3,602 each. Arbitrary indexed (3,364 calls):
p50 192.353, p95 304.426, p99 370.101 ms. All-move
max 602.762 ms, 0 ≥1 s; peak RSS
105,312 KiB, CPU 694.289 s, wall 695.658 s.
Raw trace SHA-256 `da3bfa6e9886c4fd73f754f75c145e2c044705650bf4b39f4e5610efe58a114d`. This is not a controlled
Stage 29-to-30 speedup or new phone qualification; do not promote the lab
flag based on one complete Linux run.
