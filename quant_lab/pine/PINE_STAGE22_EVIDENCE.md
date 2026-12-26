# TradeLab Stage 22: release-gate evidence

The baseline is the remote `f36f8bd0f30418b24de36f06f05329cadfe1e6d3`
on `integration/ai-quant-lab`. This draft is not release approval. Code,
tests, owner-only evidence and actual device qualification are distinct.

## Isolated implementation

- Replay: specialized transaction snapshots for evaluator-owned numeric TA
  state, keeping the same calculation, alias checks at the generic fallback,
  and discarded same-bar updates. Bulk graph restoration still checks finite
  values, per-edge budget, cancellation and reference identity; it does not
  change the versioned authenticated binary schema. Neither operation drops
  logical cells. Independent checkpoints do not include hidden wire paths.
- Checkpoint recovery: repair of a corrupted base in a still-authenticated
  pack only if causal re-evaluation reproduces exactly the base bytes pinned
  by authenticated dependent records. Healthy dependent bytes are retained.
  A bad manifest, ambiguous dependency or rejected write fails closed. Real
  worker interruption is tested separately from disk-full fault injection.
- Flutter: isolated editor, confirmed visible Replay prefix, indicator and
  paper-strategy chart lanes and trade marks, final authenticated index
  counts, explicit re-verification and generation fencing. Default chart
  untouched. Source/settings saved and restored through an actual Linux
  Flutter and C/CPython bridge with a persistent worker subprocess.
- Broker: market-only `FIFO` default and bounded opt-in `ANY`; named lots,
  full multi-lot ID and exact partial unique lot; ambiguous partial duplicate
  IDs fail explicitly. The Pine v5/v6 capture/comparison tool accepts fresh
  native logs but never treats a local ledger or price fixture as native
  order evidence.
- Android: [local USB smoke procedure](../runtime_probe/ANDROID_STAGE22_USB.md)
  with independent package and receipt pins. It checks the authorized wired
  target, architecture, Android API/page size/space, same boot, all payload
  hashes, CPython results and cancellation. Only a minimal receipt is
  exported; no app data, pairing detail or device identifier is included.
  No Android ARM64 runtime result is available without a device.
- Visual and motion: [matched triplet and scheduler tooling](../runtime_probe/VISUAL_MOTION_STAGE22.md).
  The actual lower-wick outlier concerned edge opacity affecting detection,
  not a proven change to the original chart's wick endpoint. The renderer
  opened the expected chart but timed out/crashed before a clean native PNG;
  JPEG diagnostics are not pixel parity. No new matched physical motion run.
- Linux resources and data: [process/worker boundaries and provider diagnostics](../runtime_probe/RESOURCE_AND_TRANSPORT_STAGE22.md).
  Existing limits/defaults remain unchanged. No provider-origin cause is
  inferred from a missing proxy CONNECT reply. No active cTrader read-only
  session; final Quant Lab holdout remains sealed and optional research is
  not part of core release.

## Verified receipts

- Verified code head [`8963293`](https://github.com/775878805Osamaha/TradeLab/commit/8963293722af7ad4b49826b7060db2cbbc9494f8), with successful [Quant PR CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48617128455) (five jobs) and [Flutter PR CI, no APK](https://github.com/775878805Osamaha/TradeLab/actions/runs/48617128277). The exact prior run exposed missing Python subprocess CWD in two Linux lifecycle witnesses; the fix is test-only. Quant CI ran 997 tests (39 optional skips); the five current Linux Flutter FFI/worker checks passed.
- End-to-end Replay correctness: **4,170/4,170** transitions, **4,122** distinct positions, **1,000** new positions disjoint from the prior accepted cohort and off the 32-bar grid. Independent continuous-oracle digest `23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`. Five pinned contiguous real subprocesses (no in-memory checkpoints), final runtime, all counts include final frame construction. Quantiles below are nearest-rank wall time, not a single-process certificate.
- Indexed nonanchor (3,502 movements): median/p95/p99/max **0.792 / 1.189 / 1.373 / 2.678 s**; new cohort nonanchor p99 **1.346 s**. Exact-anchor p99 0.756 s; active p99 0.175 s; backward p99 1.299 s. **The general one-second gate has not passed.** Keep predictive prefetch off.
- Disk layout: **359** retained at stride 32, 24 packs, **49,490,120 bytes**; 64 MiB / 24 packs / 8 MiB per pack unchanged, no eviction or rejection. Index build 342.334s wall / 317.377s CPU; peak 125,188 KiB. Final ledger 238 closes / 461 fills.
- ABBA on 64 fixed held-back indexed cursors per arm, same pinned CPU, physical host shared: median of arm medians **851.3 → 761.9 ms wall** and **726.6 → 625.7 ms CPU**, identical result hashes. Keep this separate from the general p99. The original contiguous 170 serial positions have p99 1.155 s.
- Fresh original TradingView screenshots, native language/broker captures, phone ARM64 and physical motion were not measured and are still gates. The exact same closed historical sources were preserved; strict causal original Forever/Fractal HTF refusal is not a model failure and was not weakened.
- Separate uninterrupted replay timing had 1,915 verified checkpoints in the movement sequence when this report was captured; its unfinished rows are not used as a full benchmark.
- Its verified prefix already contains 155 nonanchor moves at/over 1 s. For at most 4,170 movements, the 42nd largest observation alone lower-bounds the final p99: at least 1.170 s; remaining motions cannot make this run subsecond.
- Unindexed first cursor 6,000: exact oracle, actually evaluated 6,000 bars, 88.586s wall / 58.931s CPU, excluding the separately reported 2.842s setup. Wall result on shared host is not a measured speedup versus Stage 21.
- Fresh integrated AHV reopen: 359 authenticated states, 0 bars evaluated, 0 bytes rewritten, same 24 pack hashes. The eager verification cost 128.004s wall / 126.913s CPU and 114,320 KiB RSS, **not instant app startup**.
- Adaptive spacing kept 359 anchors at the planning stage, using **measured** per-bar CPU and per-pack exact restore. Modeled maximum 1.265 → 1.036s (not wall). A separately packed candidate retained 359 positions (49,533,184 bytes), built in 248.725s wall. 128 independent off-anchor seeks per ABBA arm matched, median-of-arm medians 654.4 → 697.9 ms. The measured median regressed and the 32-bar layout stays selected; this sample is not a general p99. Stride 16 was not enabled: whole-history retention within the same caps is unproven.
- AHV10: all four locked private gates passed. On the separate fresh-feed diagnostic: 183,696/183,696 observed values, 11,481 capital-held; each frozen and fresh drawdown prefix 11,481/11,481. Cumulative confirmed drawdown and workbook scopes are not the hidden native tick path. Includes 15 liquidations, 15 remaining sizes, 238 equity points and the scoped tester comparisons; full execution artifacts delivered privately.
- Forever: exact archived 157/157 and historical 180/180; 10,944 candles, 885.04s CPU / 955.40s wall on the audited long execution. First default cap crossing runs at 7,275 with 100,096 live cells. The current clamp remains; no Android promotion or proof for the 14 older differences.
- Fractal: 78/78 events across the 10,944-bar historical run and 576/576 ordered geometry/text bars; not native styles, realtime rollback or motion. Full Fractal ABBA (n=2 per arm) does not establish a speed-up.
- The scoped v5/v6 × cap × FIFO/ANY experiments locally matched 504 bar observations, 336 closed lots and 392 fills. Fresh TradingView extraction failed before capture and is not credited.
- Device/data next steps and proof boundaries are in the [Master Acceptance Matrix](MASTER_ACCEPTANCE_MATRIX.md). No permission for any APK, source/production change or activation was exercised.
- Separate full Linux AHV recovery build: kills at anchors 15 and 180 and deliberate cancellation at 90, then only missing bars; reopened all 359 without a write. A bad late base on the real graph did NOT repair: byte-level diagnosis found one equal-valued but separately allocated table-journal key tuple after reconstruction. Authenticated deltas correctly rejected the different base, all 24 packs unchanged and no partial publication. The smaller safe exact-byte repair test does not close general corruption recovery.
- Independent exclusive profiling (four matched sampled moves, percentages of attributed CPU after separating instrumentation overhead; not ordinary wall): TA/history 37.3 → 11.1%; binary decode 14.5 → 21.7%; AST 11.0 → 20.3%; reference binding 10.3 → 14.3%; reconstruction 4.4 → 6.8%; MTF lookup 3.7 → 5.5%; broker 1.2 → 2.3%; drawing 1.5 → 2.7%; final frame construction 0.09 → 0.13%. Disk read, authentication, decompression, scope/session rebinding and attribution remainder are recorded separately in the sample receipts. A proportion increasing after TA reduction is not proof that the operation slowed.
- Full Fractal profile: 14.18 million AST evaluation calls, 22.507s exclusive under cProfile (not ordinary wall). Synthetic 100k/million scopes retained all result hashes; median 6.23 → 5.86s and 54.98 → 56.54s wall respectively, n=2 per arm. No generalized speedup, no IR or bytecode default.
- Record-gated Linux worker load tests/wall cancellation are valid only on that host and scoped sample. Fresh Binance run observed 4/4 WS upgrades, 2/8 symbol-period holds, 1,303 accepted updates, no adjacent verified recovery and 10/16 REST attempts without an observed CONNECT response before the configured deadline. Zero observed stale price leaks; stability is not certified.
