# Stage 26: isolated TradeLab release work

Exact base: `a7176f117cabff4000822bb78cd13d8d21c97c7d`. No APK, main
merge, production chart changes, data-source substitutions, or risk-policy
changes. Research layouts and decoder are explicitly opt-in.

- **Replay:** The 18-bar writer is an opt-in per-store profile, with separate
  format marker and original HMAC/total caps. The available diagnostic CLI
  builds it without passing a different limit. The Linux-native tape
  experiment decodes only authenticated TLRBN002 bytes and keeps all later
  Python graph/alias checks. It is not enabled in the engine or in the app.
  Full 4,170-action results are separate from paired samples and tape-only
  timers. Runtime fingerprints prevent silently reusing an index built
  with different code or data. The pinned 61-position ABBA reproduced
  Stage 24→25 pressure: median wall 0.652→0.715 s, median CPU
  0.646→0.702 s, and ≥1 s wall cases 2→19 over 122 observations per arm.
  CPU rose even though scheduling also widened the tail. In a separate
  same-index 64-position ABBA, the optional C decoder lowered median
  whole-seek wall 0.557→0.353 s, but sample wall p99 was 1.098→1.145 s;
  sample CPU p99 improved 1.096→0.753 s. Instrumented exact seeks isolate
  median decoding CPU 166.6→14.6 ms; disk read, authentication and delta
  application were not comparably large. A separate six-position GC
  witness observed median 128.6 ms of collection inside the Python
  decode; after the C decoder, 152.2 ms of collection appeared inside
  graph reconstruction. This shows where observed collection landed,
  not a proof that GC alone explains the full tail.
- **Cold engine:** compact slotted AST nodes and direct assignment dispatch,
  no removed work, modified scopes or change to instruction budget. The
  pinned 6,000-bar ABBA on a separate snapshot was 39.690 → 38.468 s
  median wall with all independent state hashes exact. Small controlled
  sample, not a claim of a radical cold-seek improvement.
- **Broker:** paired resting absolute brackets on a single filled entry.
  Reserve explicit shares and settle each bracket's first hit once; do not
  fill both sibling legs. Ambiguous opening eligibility/equal-distance
  paths, competing orders, nonzero verification ticks, margin and multiple
  entries stay outside this new scope. Four originals from TradingView
  on standard BINANCE BTCUSDT 5m UTC (v5/v6 long and short) with eight
  partial exits and 56 exact Strategy Report fields. No margin
  liquidation, native ticks, or broad MTF/stop-order equivalence implied.
- **Charts:** opt-in workspace price ticks at stable nice increments and
  time labels aligned to real rendered candle centers. Both local themes,
  three zooms, four DPRs: 576 local candle measurements, not native parity.
  Separately, the new native TradingView light PNG calibrated at DPR 1,
  six pixels/slot has 24/24 measurable closed candles; max 1 px for body
  and wick edges in that crop. Axes, drawings, mobile FPS and the full
  light/dark viewport remain distinct. The original preference was restored.
- **Resources:** preserve the existing reachable-cell quota. A typed
  logical-cell prefix receipt is an optional error detail over the v2
  wire, never a partial success, an RSS surrogate, or a whole census.
  Report additional distinctly measured shallow allocation components
  without double-counting shared physical wrappers identified by census.
  No production cap or experimental storage default changes. A full
  fixed-layout historical experiment remained 180/180 ordered, peak
  185,017 reachable cells/53,502 references. The final integrated
  full-validator run separately matched 180/180 on 10,944 bars, with
  750.746 s runtime and 102,744 KiB peak process RSS. Across separate (not ABBA)
  host runs, shallow owned backing storage at completion fell
  10,210,304→4,617,080 B, while RSS was 94,440→92,984 KiB and wall
  719.950→899.362 s. This does not prove a speedup or justify promotion.
  The first crossing is still bar 7,275 at 100,096 live cells and 29,000
  references; the cap stays at 100,000. Physical Android memory and
  thermals remain a separate gate.
- **Binance:** opt-in one per-symbol bootstrap recovery ticket after
  exhausted transient REST, no untrusted snapshot bridge. Official
  BTC/ETH observation: 6/6 symbol windows, 4/4 scheduled reconnects,
  2,039 accepted diffs and no stale or out-of-sequence publication.
  The separate local timeout injection recovered BTC on the same official
  wire, 15.744 s after repair started. Ordinary fresh publication still
  took 24.85–31.69 s and no release reliability guarantee is made.
  cTrader still needs a currently authorized read-only session.
- **Android ARM64:** owner's physical Samsung Android 13/API 33, 4 KiB,
  Termux CPython, on Stage 25 R2's pinned engine and inputs. All 119
  manifest-listed files verified in the original pack; the archive,
  launcher, deck and engine identities matched. The owner's Fractal
  receipt agrees with the complete Linux reference object: 10,944
  bars, 78/78 ordered events, zero extra/missing and 576/576 drawing
  snapshots. Phone wall 153.299 s, CPU 150.731 s, peak RSS 82,560 KiB;
  same-deck Linux 61.400 s, 60.751 s, 74,660 KiB. The exact original
  receipt and hashes are retained privately. This is an original Fractal
  historical run, not native C-bridge/Flutter parity or proof on the
  Stage 26 binary. The physical AHV10 receipt independently matched the
  same pack's Linux reference for 11,481 frozen extended bars, 2,673
  monitored fields, 238 closes, 461 fills, and 15 margin events, including
  all three ledger SHA-256 values. Phone wall 183.120 s, CPU 180.091 s,
  peak RSS 121,464 KiB; same-deck Linux 71.946 s, 71.135 s, 99,752 KiB.
  The physical archived Forever Replay receipt also matches 157
  ordered events, no extra/missing, 4,608 execution bars and 576
  comparison bars with an exact event log SHA-256. Phone wall 193.587 s,
  CPU 190.583 s, peak 40,216 KiB; same-deck Linux 80.595 s,
  79.910 s, 30,412 KiB. Long historical Forever and separate persistent
  Replay need their own device receipts; 16 KiB is untested on this
  device.

## Complete Replay runs (not prefix timings)

Each Stage 26 row used a single uninterrupted sequential process with
all 4,170 actions from the original locked cohort (4,122 unique cursor
positions), and every state SHA matches the independent causal reference.
Setup and verification timings are separate; percentiles are nearest rank
over arbitrary **indirect** indexed seeks, not the fast exact-anchor cases.

| Runtime / spacing | Matching actions | Arbitrary seeks | Median | p95 | p99 | Max | ≥1 s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Stage 24 historical recording / 32 | 4170 | 3502 | 0.459 s | 0.666 s | 0.780 s | 1.063 s | 2 |
| Stage 25 historical recording / 32 | 4170 | 3502 | 0.507 s | 0.808 s | 0.977 s | 1.495 s | 29 |
| Stage 25 runtime experiment, Python tape / 18 | 4170 | 3364 | 0.482 s | 0.776 s | 0.945 s | 1.888 s | 23 |
| Same experiment, optional C tape / 18 | 4170 | 3364 | 0.365 s | 0.616 s | 0.780 s | 1.937 s | 9 |
| Integrated Stage 26, optional C tape / 18 | 4170 | 3364 | 0.328 s | 0.546 s | 0.676 s | 0.993 s | 0 |

The per-store budget was unchanged: 64 MiB, at most 24 packs, at most
8 MiB each. The final integrated build retained all 638 planned anchors,
from bar 18 through 11,481, plus the replayable true origin. It used
61,753,566 bytes across 24 packs; largest 3,014,227 bytes, no evictions or
rejections, original pinned inputs, 238 completed trades and 461
fills. Index preparation cost 381.970 s wall, 368.177 s CPU and peak RSS
122,600 KiB; this cost is **not** amortized out of the trade-off.
The final seek process peaked at 146,040 KiB. Across the 3,312 movements
that are arbitrary on both indexes, Stage 25→26 p99 was 0.980→0.676 s.
The matching complete-run output digest is
`23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`.
The denser profile reevaluated 31,037 instead of 57,331 bars in this
cohort, with no lookahead or prefetch. The full recorded result improves
the observed tail, but **does not qualify the 0.5 s gate**. Separate
arm placement/host load matters; attribute component effects only to
the matched ABBA or the instrumented samples described above.

## Acceptance and safety

- In final integrated Linux acceptance, Fractal matched 78 ordered events and
  576 geometry-and-text snapshots; archived Forever matched 157 without
  additions, omissions or reordering. Four AHV10 reference gates also passed.
  On the separately pinned fresh reference, 183,696 historical evaluation
  values and all 11,481 capital-held values matched. The confirmed cumulative
  drawdown receipt matches on 11,481 bars in each of the frozen and fresh
  scopes; it does not observe native tick trajectories.
- The isolated Flutter journey crosses editor persistence, a real embedded
  execution service, a strategy run and a separate Replay process; the
  scoped Linux rerun and typed resource-limit tests passed. The initial
  combined Flutter launch hit a Dart compiler failure and is not counted.
- [Code CI: no APK](https://github.com/775878805Osamaha/TradeLab/actions/runs/48662494655)
  and [Flutter range CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48662494478)
  ran on the code commit, with all six jobs successful.

### Reproduce the isolated dense Replay run

From the repository root, use already authorized development data and the
four original oracle files (not the reserved holdout). Use a fresh owner-only
store and a fresh progress file. The following is a template for the pinned
host experiment, not a command for the owner's production Android app:

```sh
export PYTHONPATH=quant_lab
python -m pine_replay_segment_acceptance build "$FIXTURES" "$EXTENSION" "$SOURCE" "$STORE" \
  --mode binary-dense --stride 18
python quant_lab/replay_lab/build_native_tape.py "$LOCAL_BUILD"
python quant_lab/replay_lab/verify_native_tape.py "$LOCAL_BUILD"
python quant_lab/replay_lab/run_native_seek.py "$LOCAL_BUILD" \
  "$FIXTURES" "$EXTENSION" "$SOURCE" "$STORE" --mode binary-dense \
  --oracle "$ORACLE1" --new-oracle "$ORACLE2" \
  --additional-oracle "$ORACLE3" --additional-oracle "$ORACLE4" \
  --progress "$NEW_TIMING_TRACE"
```

The budget check counts pack bytes and actual pack count, not just a reported
writer estimate. Archive trace digests, not the causal state packs or their
seal. To measure the Python decoder at identical spacing, run the ordinary
`-m pine_replay_segment_acceptance seek` command with the same inputs and a
different fresh trace. Do not read p99 of a prefix as the full-population p99.
