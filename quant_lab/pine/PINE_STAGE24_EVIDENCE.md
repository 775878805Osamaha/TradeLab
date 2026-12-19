# TradeLab Stage 24: measured Replay engineering and isolated device path

Baseline: [Stage 23 documentation head](https://github.com/775878805Osamaha/TradeLab/commit/93dcf0389ab200542d90f872ae3685cc961b27c0).
The first child added the phone-only launchers and a count-only protected Replay
audit command. The [Stage 24 code](https://github.com/775878805Osamaha/TradeLab/commit/c51b4014e2f2a58f01cb85ab87d5513f48d08425)
extends that work. See the [master release gates](MASTER_ACCEPTANCE_MATRIX.md).
Nothing merged to main; production chart, risk policy, source selection,
private reference files, logical cap and APK are unchanged.

## Replay speed, identity, and verification

- Typed TA scalar deques validate mutations at ownership boundaries. Ordinary
  deque inputs still receive exact scalar admission checks. Owning a scalar
  sequence does not relax evaluation, rollback or graph constraints.
  The experimental engine authenticated/decompressed all 359 baseline and
  optimized TLRBN002 records and matched their raw payloads byte-for-byte;
  the runtime source change intentionally produces new provenance.
- The final-code same-pin cold ABBA measured a 6,000-bar first unindexed
  visit: median wall 47.007 to 39.731 seconds, process CPU 45.326 to 38.422
  seconds. Setup separately 0.841 to 0.791 seconds; peak RSS median
  106,102 to 106,540 KiB. All four reproduced the same frozen causal
  digest. This does not skip history, and cold still takes tens of seconds.
- The final-code fixed-32 build wrote 359 anchors, 24 packs, 49,508,970 B,
  wall 214.304 seconds, CPU 207.823 seconds, peak process RSS 124,000 KiB,
  no rejected or evicted anchors, 238 closes and 461 fills. The separately
  timed Stage 23 build was 251.782 seconds wall, not a paired ABBA claim.
  The 64 MiB total, 24 files and 8 MiB individual caps are unchanged.
- The 12 Stage 23 slow indirect seeks were predeclared and re-run using
  their exact predecessors in the isolated typed-window benchmark.
  The median of arm medians changed from 0.735 to 0.657 seconds wall,
  and max from 1.004 to 0.940 seconds. There were 24 observations per
  engine arm group, 1 versus 0 at or above a second. This is a targeted
  comparison, not a claim that every user seek is below one second.
- [Optional parallel host audit](../runtime_probe/REPLAY_PARALLEL_AUDIT.md):
  same guarded Linux host/affinity, 359/359 restored each; read-only
  deep audit 90.139 to 54.137 seconds with two processes. Concurrent
  sampled summed PSS rose from 97,724 to 208,882 KiB (six matched samples).
  The mobile path and worker default are not switched. A faster signed
  directory listing is still not full state verification. The isolated
  Flutter audit UI displays checked/rejected counts, never future frames.
- A real corruption regression on a copy of the final 359-anchor index
  rejected the bad base at 11040 and its 14 dependents, then repaired
  the targeted pack in 4.750 seconds by recalculating only 32 causal bars.
  All 24 original pack bytes matched after repair; the other 23 inodes
  were untouched. The independent full causal checkpoint state and
  238 closes / 461 fills were exact.

## Integrated 4,170-action compatible Replay

The finished Stage 24 fixed-32 trace matches all 4,170 actions exactly
(ordered SHA-256 23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba).
A compute-transport disconnect prevented one uninterrupted process. The first
serial session finished 1,664 validated actions; the remaining 2,506 ran
serially in a fresh process after re-verifying the immediate causal
predecessor. These are not sharded/pooled runs.

For 3,502 indirect indexed seeks, median was 0.459 s, p95 0.666 s, p99
**0.780 s**, and maximum 1.063 s (two observations at or above a second).
Stage 23 comparable trace p99 was 0.929 s, max 1.156 s (12 observations).
All 12 previous slow actions were re-run at the identical positions and
predecessors with matching output digests; their largest new wall time was
0.912 s. This coincides with the separate targeted pinned-core ABBA evidence,
but the two full traces are not claimed as an isolated ABBA experiment.
The whole workload still reprocessed 57,331 bars and no file limits changed.

## Scoped model, chart, market and phone changes

- All four locked AHV10 checks passed. The distinct refreshed-feed witness
  had 183,696 / 183,696 matching state values and 11,481 / 11,481 held
  capital values. Both frozen and refreshed cumulative-drawdown receipts
  checked the 11,481 confirmed prefix values, not a native tick path.
- Final integrated Fractal regression: 78 / 78 original events and
  576 / 576 ordered geometry/text records. Archived Forever Replay:
  157 / 157 exact events. The integrated long run matched all 180 original
  ordered events over 10,944 bars (755.338 s, peak process RSS 199,488 KiB,
  same 185,017 cells / 53,502 references). Stage 23's long 808.813 s and
  198,968 KiB were from another run, not a controlled speed comparison.
  The unchanged standard cap is still crossed at bar 7,275.
- Three Forever graph prototypes were measured separately and not promoted.
  The worklist reduced temporary allocation on a synthetic fanout but
  regressed CPU in the archived same-core ABBA (82.837 to 87.593 s).
  The append journal reduced the synthetic temporary preimage allocation
  on 48,000 slots (768,320 to 1,466 bytes); the actual archived ABBA was
  neutral and exact in all four arms, and its separate long experiment
  stopped during transport loss. None justifies a higher production cap.
- [Relative Pine exit probes](PINE_STAGE24_RELATIVE_EXITS.md) add true
  tick-distance exits for the bounded already-filled case, including
  version-specific precedence where applicable. Local probes cover
  v5 and v6 success, gap behavior, partial quantity and authenticated
  recovery. There is no new native TradingView broker verdict.
- [Isolated chart witness](../../flutter_app/tool/PINE_NAVIGATION_WITNESS.md):
  pan, pinch, independent price/time rulers, crosshair and reset shared
  the rendering transforms. Actual Flutter light/dark frames used 95
  already-confirmed Binance candles and UTC labels; original TradingView
  mobile JPEGs were kept separate. This is neither phone frame latency nor
  evidence of editable native drawing or pixel-perfect chart parity.
- [Binance opt-in recovery](../runtime_probe/BINANCE_RECOVERY_STAGE24.md):
  one same-route retry and private catch-up of contiguous buffered
  events before releasing a fresh quote. In the controlled delayed REST
  case old output was blocked, three diffs applied privately and the first
  fresh output published; a sequence gap released nothing. The official
  short baseline and candidate both synchronized 2/4 symbol windows and
  both recovered 0/2 adjacent outages. It did not establish a live
  reliability improvement. cTrader read-only session was unavailable.
- [Phone diagnostics](../runtime_probe/ANDROID_PHONE_DIAGNOSTICS.md)
  offer an English-only Termux launcher and normal app-private Bionic
  execution attempt using the same 906 previously signed native files.
  This avoids focus-sensitive pairing, computer, ADB, root and APK
  in the direct path. No validated physical Samsung receipt yet. The
  companion loopback-only diagnostic shows a fixed English reason code without
  disclosing ADB output, pairing codes, addresses or device identifiers.
  A rejected Android policy is reported, not bypassed.

[Quant no-APK CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48639493776)
and [Flutter range CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48639493759)
passed on the tested code. The first run exposed native BLAS threads in
unittest discovery. The Linux process audit regressions now run in a fresh
single-threaded test child; the actual native-thread guard was not weakened.

Execution receipts, reference deltas and chart rasters are available only in
the owner's private delivery. Raw feeds, keys, session state and private
fixtures are not bundled into the repository.
