# PERFORMANCE

## 2026-12-23 · P06-25 · Depth reconnect observation boundaries

7cebc7a6 reports elapsed observation gap across two qualified windows. Overlap, empty samples or a nonadvancing sequence cannot qualify the reconnect. Local synthetic Python tests 11/11. No live claim. Isolated from EP39 cTrader.

Test sustained venue reconnect independently. P06-25 remains on integration/ai-quant-lab.

### Prior checkpoint


## 2026-12-23 · P06-29 · Require a fresh closing quote

09e87ae1 checks final quote sequence and elapsed time since the last published frame before qualifying a window. Reproduced two failures before change. Synthetic Python tests 10/10 with warnings treated as errors. Covered clock rollback, 3999/4000 ms boundary, expired quote and unsampled update. No live or Android performance claim. Outside EP39.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/09e87ae180b700cea76cd7e4f5c42a0f4318e761)

Verify sustained public feed reconnect separately. EP39 protected run 51364920687 remains on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Detect depth reader exit while queue is idle

cefb948250f5ee9aab7acd42fe8a7022cf5493fa races reader termination against queue receipt. Reader error or EOF wins over queued data. Timeout and cancellation release the pending consumer. Local Python synthetic suite with warnings as errors passed 8/8. No venue, phone or CI claim. Outside EP39.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/cefb948250f5ee9aab7acd42fe8a7022cf5493fa)

Review sustained venue reconnect separately. Protected EP39 replacement 51364920687 tracked on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Reject depth batches after reader termination

f894e6ab reproduced two false qualifications on the final queued message (EOF and malformed JSON). Recheck reader completion after queue wait. Local synthetic tests 6/6 after fix, previously 2 failed. Both scripts and spot_feed.py matched GitHub bytes. No push CI run observed for this scripts-only commit. No live venue or phone claim. EP39 source unchanged.

[Evidence](https://github.com/775878805Osamaha/TradeLab/commit/f894e6ab4ceb8a489f1e6b92a38f6c2262ea76c2)

Test sustained reconnection separately. Release job 158101575594 remains on integration/ai-quant-lab.

### Historical checkpoints


## 2026-12-23 · P06-29 · Exact price heatmap indexing

088039dc passed 18 Flutter and 4 Python cases in job 158102963277. Index each side per visible column, retain 24 samples and skip missing prices. Added a large BigInt price, side change, clipped peak and input mutation test. Removed per-cell Builder and linear scans. No device timing claim. Outside EP39.

[Actions](https://github.com/775878805Osamaha/TradeLab/actions/runs/51189021134) · 088039dc2dfff5f29760e1e71598d366d842903f

Check sustained reconnection and frame timing on device. Track protected EP39 only on integration/ai-quant-lab, run 51188614118.

### Historical checkpoints


## P06-29 · Depth imbalance · 90a54807

Quantity imbalance uses up to 20 levels per side and drops on disconnect. No new permissions or phone benchmark. Keep isolated from EP39. Check sustained live venue reconnection separately. Integration release decisions remain on integration/ai-quant-lab.

### Earlier branch notes

## P06-29 · Resume sequence protection · aa2ccfdd

The recent ID cache is bounded to 20 inactive markets. No stored depth snapshots or new app permissions. Keep this branch separate from EP39. Continue venue reconnect and manual refusal checks. Refer to integration/ai-quant-lab for release decisions.

### Earlier branch notes

## P06-29 · Symbol lifecycle · c4e93dca

Isolated depth changes only. No live connections or release input changes. See TEST-RESULTS.md. Keep isolated from EP39. Check mobile resume with a revoked market and preserved manual refusal. Live venue qualification remains open. Release state belongs to integration/ai-quant-lab, request 51161459818.

### Earlier branch notes

## P06-29 · Isolated transport diagnostic · 711c2930

No performance claims from mocked time.

## P06-27 · [Offline recipient review](evidence/recipient-v2/OFFLINE.md) · dc968257

The Linux socket restriction test provides no latency or Android performance measurement.

## P06-27 · Termux enrollment approved for testing only

No phone timing or new Replay measurement.

## 2026-12-22 · P06-27 · recipient transition

No new performance measurements. Prior Linux IPC evidence unchanged.



## 2026-12-22 · P06-27 · b80486f9 · current

Phase 05B job 157708236345 · synthetic Linux IPC only. 638 authenticated anchors and 4170 independent frames, p50 1.343 ms, p95 1.656 ms, p99 1.708 ms. Cold 6000 seek 191.628 ms, peak worker 65872 KiB. Not a Samsung benchmark.


## 2026-12-22 · P06-27 · Serialize watchlist ownership and close pinned-report read recovery · prior 656f0d28

No new timing claim. Keep host IPC separate from Samsung.


## 2026-12-22 · P06-27 · Bind 144 private distribution decisions and complete the embedded Expat notices · prior c2431573

379d9e86 Linux synthetic IPC only. 638 anchors and 4170 frames, p50 1.221 ms, p95 1.571 ms, p99 1.692 ms, peak 66204 KiB. Pine skipped four, supplemental skipped one.


## 2026-12-22 · P06-27 · Gate a one-time protected public certificate comparison without a build · prior 379d9e86

No new timing claim. Keep host IPC separate from Samsung.


## 2026-12-22 · P06-27 · Protect risk, forward and chart history from stale or unreadable records · prior 88e6c663

No new timing claim. Keep host IPC separate from Samsung.


Archived b89a5b33 Integration.md reports separate Linux GitHub IPC p99 1.893 ms, cold 248.762 ms. Do not combine with previous 19.27 ms series or claim handset performance. Recheck identical fixture before comparison.

2026-12-21 · P06-12 · fixed synthetic fixture only. Linux CPython 3.12.16 on the session host, 11,481 source rows, PRNG 34. TRADELAB_TEST_FULL_SYNTHETIC_IPC=1 python -m unittest -v replay_lab.test_full_context_ipc from quant_lab. Cold seek cursor 6000 342.99 ms. Indexed nearest-rank p50 1.957 ms, p95 3.345 ms, p99 5.382 ms, max 26.339 ms, 0 requests ≥1 second. Worker VmHWM 58,684 KiB sampled before repair. 638 anchors, 4,170 projections, 24 packs, 524,159 bytes. [Raw test output](evidence/replay-ipc-linux.txt).

GitHub [8f2feca5 Python job](https://github.com/775878805Osamaha/TradeLab/actions/runs/50687823833/job/156407863083) cold 332.635 ms, p99 2.138 ms, max 2.520 ms. Separate host from local. Variation from historical 1.893 ms warrants repeated same-runner samples before inferring regression. No Android measurements.

[GitHub Linux 6af49ffd](https://github.com/775878805Osamaha/TradeLab/actions/runs/50689052328/job/156411764220) opt-in worker, 4170 seeks, 638 authenticated anchors, 24 packs, 524159 bytes. Nearest rank ms p50 1.368, p95 1.687, p99 1.735, max 2.280, cold 192.303, 0 ≥1 s, worker VmHWM 65908 KiB. CI runner sampling is variable. Slower p99 on the prior run was not repeated here. No code speedup claim.

[Phase 06 math](https://github.com/775878805Osamaha/TradeLab/actions/runs/50689052335/job/156411764091) synthetic Linux hourly input. 10000 candles, 10 TA-Lib series matched. 64 Kalman endpoints, maximum absolute error 4.405364961712621e-13. 4 Pine studies × 6 sources × 800 bars with 18 prefixes per study. The four overlap the numerical suite. Do not sum the counts or infer complete TradingView parity.

[Linux push worker](https://github.com/775878805Osamaha/TradeLab/actions/runs/50690682284/job/156417020929) cb7cabbd4c73b0d8e3ebb288968a70eeea4d0d4a · 4170 indexed requests, 638 anchors, p50 0.948 ms, p95 1.222 ms, p99 1.465 ms, max 3.580 ms, zero at least one second. Cold 159.099 ms. Worker VmHWM 65992 KiB. Same fixture, different host scheduling, no device or speedup claim.

[Final PR Linux IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50692404604/job/156422444061) · 4170 projections, 638 anchors. p50 1.454 ms, p95 1.883 ms, p99 2.003 ms, maximum 2.646 ms, cold 203.264 ms, worker peak 65916 KiB. Zero indexed requests ≥1 s. Synthetic process, no handset measurement.


## 2026-12-21 · Phase 06

[2dd2452d](https://github.com/775878805Osamaha/TradeLab/actions/runs/50693829838/job/156426959303) → [aad482b7](https://github.com/775878805Osamaha/TradeLab/actions/runs/50695563629/job/156432414591) · Linux synthetic process IPC, 638 anchors and 4170 projections each. p50 1.810 → 1.818 ms, p95 2.323 → 2.337 ms, p99 2.389 → 2.403 ms (+0.014 ms), max 2.968 → 2.959 ms, cold 344.753 → 345.215 ms, worker peak 66004 → 66144 KiB, zero ≥1s. Same CI method, physical runner equivalence unknown. No end-to-end or Samsung inference.

[Six local controls](evidence/ipc-controls.json) using TRADELAB_TEST_FULL_SYNTHETIC_IPC=1 and FullContextIpcTests.test_full_index_4170_projections_corruption_and_repair on unchanged IPC code. Three initial p99 values 5.329, 5.245, 5.420 ms, later 4.124, 3.815, 3.796 ms. Host variance prevents attributing a speedup.


## Phase 06 · 2026-12-21 · Recovery checks

[a45520c1 Linux IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50696851729/job/156436534658) · 638 anchors, 4170 projections. p50 1.826 ms, p95 2.344 ms, p99 2.413 ms, max 8.203 ms, cold 342.743 ms, worker peak 65956 KiB. Zero indexed ≥1 s.


## 2026-12-21 · 67cc9276 and next batch

[67cc9276](https://github.com/775878805Osamaha/TradeLab/actions/runs/50698409134/job/156441445424) synthetic Linux IPC · 638 anchors, 4170 independent projections, p50 1.208 ms, p95 1.581 ms, p99 1.768 ms, max 2.181 ms, cold 223.511 ms, worker peak 66268 KiB. Zero indexed ≥1 s. Different runners and unchanged Replay implementation preclude a speedup claim.


## 2026-12-21 · 517cc527

[517cc527 Linux synthetic IPC](https://github.com/775878805Osamaha/TradeLab/actions/runs/50699934200/job/156446210975) · 638/638 anchors, 4170/4170 projections, p50 1.270 ms, p95 1.659 ms, p99 1.841 ms, maximum 2.351 ms, cold 229.688 ms, worker peak 66244 KiB. No indexed request ≥1 s.

[Five reports](evidence/linux-ipc-runs.json) · ubuntu-26.04 image 20261214.36.1, CPython 3.12.16, TRADELAB_TEST_FULL_SYNTHETIC_IPC=1. Unchanged quant_lab sources and fixture. p99 series 2.389, 2.403, 2.413, 1.768, 1.841 ms. The nearest repeat differs by 0.014 ms. Exact value not reproduced. No controlled CPU affinity, hardware identity or device interaction timing.


## Phase 06 · 2026-12-21

No IPC worker or fixture changes. Compare CI on current HEAD before drawing conclusions.


## Phase 06 · 2026-12-21

[6175932c](https://github.com/775878805Osamaha/TradeLab/actions/runs/50787829809/job/156730260032) · same synthetic process test, ubuntu-26.04 image 20261214.36.1 and CPython 3.12.16. 638 anchors, 4170 projections. p50 1.359 ms, p95 1.672 ms, p99 1.720 ms, cold 188.530 ms, peak 65960 KiB, zero ≥1 s. Linux only.


## Phase 06 · 2026-12-21

632397af · Same synthetic IPC fixture and Linux image as 6175932c. Push job 156738036789 p99 1.785 ms, PR job 156738068341 p99 2.402 ms. Same source spread 0.617 ms. Nearest difference to 2.389 ms is 0.013 ms. Both 638/4170, no requests ≥1 s. Cold 191.082 and 341.906 ms. Host CPU not fixed. [Raw extracts](evidence/632397af-results.txt).


## Phase 06 · 2026-12-21

084bff1e · [156744343549](https://github.com/775878805Osamaha/TradeLab/actions/runs/50792019252/job/156744343549). Same Linux fixture, p50 1.824 ms, p95 2.341 ms, p99 2.439 ms, cold 341.188 ms, peak 66168 KiB, 638 anchors, 4170 projections. No indexed requests ≥1s. This is process IPC only. Drag preview uses the existing closed-candle prefix without per-move worker seeks.


## Phase 06 · 2026-12-21

0dd7bd84 · [job 156751325759](https://github.com/775878805Osamaha/TradeLab/actions/runs/50794067307/job/156751325759) · Linux synthetic IPC p50 1.823 ms, p95 2.341 ms, p99 2.419 ms, cold 345.986 ms, worker peak 66152 KiB. Zero ≥1s, 638/638 anchors and 4170/4170 projections. Five p99 samples since f9fee9a4 span 1.720 to 2.439 ms with median 2.402 ms. No exact reproduction of 2.389 ms. No chart touch or device latency inference.


## Phase 06 · 2026-12-21

6aed09a7 · same Linux IPC sample p99 2.362 ms, cold 298.286 ms, 638 anchors, 4170 frames. Flutter preflight failed independently.


## Phase 06 · 2026-12-21

95a47248 · job 156762499247, same Linux image and Python version. IPC p50 1.003 ms, p95 1.269 ms, p99 1.322 ms, cold 173.267 ms, 66048 KiB, zero ≥1s. Seven samples including both 632397af events span 1.322–2.439 ms. The source worker is unchanged. CPU identity and contention are uncontrolled. No causal speedup claim.


## Phase 06 · 2026-12-21

bf033203 Linux IPC p50 1.797 ms, p95 2.302 ms, p99 2.368 ms, cold 345.048 ms, peak 66156 KiB. Cross-market lookup scans the closed prefix once per switch.


## Phase 06 · 2026-12-21

db553177 · Linux Ubuntu 26.04 image 20261214.36.1 Python 3.12.16. 638 anchors, 4170 projections. IPC p50 1.010 ms, p95 1.277 ms, p99 1.380 ms, cold 169.923 ms, worker peak 65948 KiB. No indexed request ≥1s. UI and device performance separate.


## Phase 06 · 2026-12-21

Local synthetic 20k depth updates, 1k levels/side. Same quote digest all 6 trials, wall 0.368–0.516s before and 0.304–0.461s after. RSS 30080 KiB. No speed claim or UI timing. [Log](evidence/spot-depth-and-stdlib.txt).

## Phase 06 · 2026-12-21 · P06-27 / P06-26 / P06-29 / P06-08

Prior 638 anchors, 4170 transitions and 896 comparisons remain scoped to prior receipts. No new handset or speed assertion. 68 to 52 resolved Maven coordinates is inventory only.

## 3078181d · 2026-12-21

Three paired Linux runs of 20000 contiguous synthetic updates, 1000 levels each side, quote on every update, 20 levels sampled every 100, 120 retained. Identical quote digest over six trials. Prior 0.324–0.353 s, updated 0.273–0.356 s. No speedup claim. Host Replay log reports 638 authenticated anchors, 4170 synthetic frames, 24 packs, 524159 bytes total, 28341 largest. No Samsung measurement.

## P06-26/27 · profile source

No new timing claim. Offline resolution checks reproducibility, not chart speed.

## 55e067d5 · graph verified and product integration pending

Depth session capped at 120 frames and heatmap window at 24. These are implementation bounds. No Samsung timing collected.

## 884ff862 · investigation and correction

Comparing reviewed runtime hashes uses existing JSON receipts. No mobile benchmark.

## b94a48ad · product verified, binary inventory submitted

Linux synthetic Replay run reported 24 packs totaling 524159 bytes, largest 28341. No new Samsung latency measurement. Depth retention is bounded to 120 frames, displaying up to 24 fresh samples per level. No sustained-stream benchmark yet.

## P06-27 · separate resolution and signing inspection

No performance conclusions from failed configuration.

## P06-27 · external artifact identity

[02842445](https://github.com/775878805Osamaha/TradeLab/actions/runs/50846726374) ARM64 passed. External inventory rejected an unknown or repeated coordinate. Record each reference and require identical file paths on repetition. Reject unknown coordinates and conflicting files. No APK or signing. Diagnosis pending CI.

## 5d10ac38 · verified external files

48 external archives total 58,713,747 bytes on the CI runner. This is neither APK size nor phone memory. No device benchmark.

## 053b2566 · distribution follow-up

Local network diagnostic only. Binance first window 20034ms, Hyperliquid 20006ms. No device claim.

## e357e929 · source evidence and private rehearsal

[Public probe](evidence/e357e929-public-depth.json) · Binance 19 frames in 20029 ms and 19 in 20002 ms after forced reconnect. Hyperliquid 2 in 20002 ms, unqualified. Receipt and availability times distinct. No inferred exchange timestamp for Binance. Linux only.

## 602932ee · owner binding and disclosure

Second Linux observation Binance 20 and 20 frames over 20027 and 20001 ms. Hyperliquid 2 frames in 20002 ms, unqualified. No handset measurement.

## P06-27 and P06-29 · isolated candidate and public depth

Local public BTCUSDT diff-depth sampled 21 and 22 complete frames with availability spans 20138 and 20939 ms. Two 20 s targets at nominal 1 Hz with a deliberate disconnect give multiple sequence boundaries and a fresh bootstrap. Last read may cross the target. No Samsung or endurance result.

## EP39 · third-party terms and freshness

Binance public partial depth 20+20 observations on c4e28fe3. Hyperliquid two observations only. The 4 s silence limit and 30 s stability interval are policy values, not measurements. No device performance inferred.

## 7ada313d · source verification

CI completion records source validation only. No new phone timing or memory result.

## P06-27 · storage isolation and chart evidence

Bounded 100-candle evidence now includes the last eligible indicator row only. No new Samsung latency or memory measurement.

## P06-27 · version fields and distribution evidence

No Samsung measurements. Pending preference writes are unlinked when completed.

## d0037628 · source qualification

No new device benchmark. JDK and Flutter CI durations are excluded from phone measurements.

## P06-27 / 26 / 29 · disposable Android storage and stale connection guard

12 s is a defensive limit for a stalled opener, 250 ms is the chart validity check interval. Neither is a latency measurement. No new device measurements.

## P06-29 gate depth lifecycle and P06-27 recover Android probe · dc7848cd baseline

125 synthetic IDs for 120-frame eviction. No mobile performance claim.

## P06-29 use Flutter workspace dependency resolution for depth tests · b0dc6bce baseline

No timing result from setup failure.

## P06-26 validate outer archive paths and record ART and DOM evidence · 97db091e baseline

120 frames retained across 125 IDs and duplicates. No benchmark.

## P06-29 preserve manual depth retry across foreground transitions · a070fbf5 baseline

Two synthetic pause cycles per refusal kind. No measured S20 timings.

## P06-01 reuse witnessed Footprint prefixes and fix P06-29 test imports · d2b54000 baseline

Same-index reads reuse totals. Adjacent forward movement adds one interval after a continuity check. Backward seeks recompute. One prefix retained. No wall-clock claim.

## P06-12 reject off-grid and pre-archive Replay comparisons · 8aef2619 baseline

One retained prefix. Synthetic cursor totals passed without claiming latency improvement.

## P06-27 reconcile dependency, notice and shaded runtime evidence · ea3e9555 baseline

Replay correctness only, no physical measurements.

## P06-23 exercise the provider policy test with a local research worker · c68caf80 baseline

ea3e9555 hosted synthetic IPC 05B/05C: 4170 frames each, 638 anchors, p50 1.375/1.839 ms and p95 1.692/2.360 ms. No Samsung extrapolation.

## Phase 06 recovery · 2026-12-22 · through 2441ca3f

Host-only IPC results above use synthetic frames. No device latency, RAM or endurance measurement.

## P06-27 · Launch approved isolated app-context qualification · base 97568d5a

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-23 · Expire stale model catalogs and test delayed policy and plan replies · base e2399bf2

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record real application Keystore and interrupted migration results · base 052703f1

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-23 · Verify catalog and policy recovery and launch Android caller qualification · base 0710c8f9

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Add isolated candidate SBOM and notice verification plus source identity gate · base 6f779476

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record Android dispatcher recovery and candidate identity evidence · base 28e1c3bd

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Stage guarded Android plugin in the generated TradeLab candidate profile · base 90319dfe

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Bind saved agent reviews to their Pine experiment, source and dataset · base 8d482c5e

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Restore single agent screen declaration and repair digest predicate · base b40fa6b0

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Protect saved watchlists and risk reviews on storage faults · base acda7da5

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-25 · Protect pending read-only authorization across storage faults · base d57f91ab

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Compile all guarded Java plugin sources against the Flutter profile embedding · base 8b7cd820

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Protect forward diagnostic recovery and enforce warning-free guarded plugin compilation · base e332754b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Recover rate-limited Kotlin fetch with identical pinned Maven mirror · base a1cdfe00

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record Android probe and strict plugin compile outcomes · base 8c5f800e

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Preserve unreadable study layout during chart edits · base e651eadc

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Index storage consumers and isolate first-use tests · base 6136b641

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Release completed chart storage futures across remounts · base 669418b6

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Capture first-use results and chart recovery checks · base 305cf1f8

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## 2026-12-22 · 305cf1f8 regression checkpoint

05C 157635868479 · synthetic Linux IPC, 4,170 requests. p50 1.391 ms, p95 1.715 ms, p99 1.902 ms, max 7.749 ms. Cold 6,000 unindexed 190.315 ms. Worker peak RSS 65,956 KiB. No device inference.

## P06-27 · Bind EP39 source, dependency lock and private verifier to guarded storage · base ab058fa7

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Protect appearance, chart viewport and drawing edits during recovery · base c3c0dc5d

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Retry only rate-limited online Gradle checks with bounded parallelism · base abb300a1

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-14 · Protect Quant report snapshots and chart interval and style memory · base 8fdfbe83

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Reconcile native and product profile gates with the guarded dependency set · base 0dfcbbf2

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-15 · Protect intent and agent timeline independently across failed reads and stale saves · base a651c9ed

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-20 · Preserve pending public history on malformed restore or stale completion · base b7b50344

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Record per-consumer storage coverage and post-integration binary evidence · base 7719c5e5

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Archive verified post-integration SBOM, attribution and regression receipts · base a2184651

7719c5e5 Linux synthetic IPC 638 anchors and 4170 frames. p50 1.499 ms, p95 1.992 ms, p99 2.101 ms, cold unindexed 267.916 ms, peak worker RSS 66096 KiB. Host metrics only.

## P06-08 · Protect chart interval and indicator favorites from stale editors · base b8e22d5b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-08 · Record b15edf79 chart and research regression outcomes · base b15edf79

b15edf79 · Linux synthetic host job 157654091823. 638 authenticated anchors, 4,170 synthetic frames, 24 packs. Indexed p50 1.359 ms, p95 1.669 ms, p99 1.710 ms, max 2.037 ms. Cold unindexed 189.899 ms. Peak worker RSS 65,916 KiB. No phone comparison.

## 2026-12-22 · Flutter channel cc6aedda and product b15edf79

b15edf79 · Linux synthetic host job 157654091823. 638 authenticated anchors, 4,170 synthetic frames, 24 packs. Indexed p50 1.359 ms, p95 1.669 ms, p99 1.710 ms, max 2.037 ms. Cold unindexed 189.899 ms. Peak worker RSS 65,916 KiB. No phone comparison.

## P06-27 · Guard Replay checkpoints and named layouts across overlapping chart editors · base 2196fc01

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind cTrader pending record consumption to the exact restored device proof · base 3e3e5646

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind product notices and inspect staged ARM64 dependencies for both runtimes · base 18d5ec0b

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Check recipient validity, private output isolation and independent manifest digests · base a0e8f231

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Bind checked background commits, staged Android sources and distribution notices to the product SBOM · base 85f89c8f

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Protect scoped indicator edits against partial decode and concurrent updates · base 867c6876

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-01 · Recheck drawing shelf snapshots after confirmation and test remount recovery · base 9aa40634

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Fence stale Market Scout receipts, expose reload and exercise signed native reports · base 1bcff47c

9aa40634 host only · 638 anchors, 4170 frames, indexed IPC p50 1.668 ms p95 2.155 ms p99 2.494 ms peak worker 66164 KiB.

## P06-27 · Include the missing CPython HACL attribution and require both signed Quant render journeys · base bd66796a

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## P06-27 · Match native Quant capture paths and verify PNG headers, dimensions and hashes · base dec202fa

No physical Samsung measurements. Host and emulator timings excluded from device acceptance.

## 2026-12-22 · P06-27 · 355b1bad · current decision

[bd66796a Python job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51066777497/job/157676806281) · fixed synthetic Linux process IPC. 638 anchors, 4170 frames, 24 packs. Indexed p50 1.232 ms, p95 1.612 ms, p99 1.826 ms, maximum 2.305 ms. Cold 6000 seek 231.009 ms, worker peak 66220 KiB. Runner variability precludes a phone or speedup claim.
