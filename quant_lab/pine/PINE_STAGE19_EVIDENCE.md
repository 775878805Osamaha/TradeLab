# Stage 19: release evidence and remaining gates

**Not ready to release.** Base: `664a92722e7df8ee5bafce29bc0403d3d1224bab`.
All changes are on `integration/ai-quant-lab`; [#761 remains a draft](https://github.com/775878805Osamaha/TradeLab/pull/761).
[Runtime and integration](https://github.com/775878805Osamaha/TradeLab/commit/c33fdb8aecde9cbb1b04e65b913b99913811da46) ·
[QA and adaptive plan](https://github.com/775878805Osamaha/TradeLab/commit/2ed9687e312aa7cc1af400fb18872d9ed6f57957) ·
[current acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md).
Private market observations, complete state/ledger exports, and checkpoint
files do not leave approved private storage. Only scoped summaries/code are in Git.

## Causal Replay

[Packed format and commands](../runtime_probe/REPLAY_SEGMENTED_INDEX.md):
one independently authenticated record per anchor and one bounded full base
per bucket; delta applies only against its exact authenticated raw base.
Versioned, capped, data-only encoding with quarantine/fallback to an older
eligible state or causal recomputation; no general object deserializer. Immutable
input and versioned provenance distinguish all source/settings/feed/route
variants. Same 64 MiB and 24-file ceilings; bad or incomplete records are not
treated as completed work. Corruption, exact-base substitution, ENOSPC,
cancelled writes and a real killed writer were tested. Claim does not extend to
strict cancellation latency inside every codec operation; the pack JSON encoder
currently performs one bounded-schema C serialization before checking raw size.
No general cross-session cache or holdout prewarm.

The isolated Flutter preview streams counts from an independently opened
private process after **exact** host authorization; callers cannot establish
authorization with a wire path or editor setting. No bars, evaluated
outputs or future state are projected to the visible cursor. Cancellation
retires the worker; authenticated independent anchors that already committed
can be read after process restart. Archived Forever native Replay and
diagnostic historical matching are **not** equivalent to strict causal
simulation: the original observers reject at visible cursor 0 (Forever
1100:41, Fractal 555:60, unoffset HTF access). No source rewrite was used.

The adaptive planner is opt-in and optimizes a measured per-bar reexecution
proxy with explicit per-bucket and total budgets. It does not choose a
production stride or imply p99. Predictive prefetch, general incremental graph
serialization, multi-level deduplication/compaction and actual Android
storage/recovery are not yet certified.

## Native calculation evidence

- **Broker:** [historical OCA](PINE_BROKER_OCA_STAGE19.md) matched 277/277
  observations on the 17-native-bar BTC 5m test (six native closures, ten local
  fills). Verified sibling cancellation, fractional reduction, zeroing and
  distinct price levels on the same historical leg. The extra native study
  does not generalize to tick equality, pyramid legs, Bar Magnifier, gap
  priority and margin. The three old amendment comparisons each remain
  98/98 and paired exit reservations 262/262.
- **AHV10:** four private jobs re-run on runtime hash
  `80d43e0e4a6d150716b4924a83b978aaf0d707b070a3daa8e276382234c1939c`.
  Frozen original 234 closes/453 fills, extended 238/461, 15 margin
  liquidations and 15 independent remaining-quantity checks, 2,673 scoped
  observer values, 238 realized equity observations and 21 Tester measures.
  Updated same-reference main chart matched all 183,696 observable state
  values and 11,481 capital fields. Both vintages separately match 11,481
  cumulative confirmed drawdown fields. The different gold vintages are not
  interchangeable; no claims about hidden pending orders or actual native
  intrabar price/equity paths. Complete run logs and separate original/fresh
  receipts are in the owner-only AHV10 archive.
- **Pine:** [dynamic local contexts](DYNAMIC_REQUESTS_STAGE19.md) add chart
  function/loop-local dynamic symbol and timeframe selectors and up to four
  direct scalar nested legs on closed fixed feeds with lookahead off.
  Explicit v5 opt-in and v6 default remain distinct. Independent reruns of
  frozen earlier receipts preserve 84/84 native nested values and 528/528
  weighted TA values. Both new native probes are ready, but the chart
  renderer crashed before they produced original records. Indirect
  expression closure, further depth, live nested routing and other language
  features remain explicitly unsupported.
- **Fractal:** 78 ordered native events and 576/576 historical geometry/text
  snapshots rechecked on the integrated runtime. Native colors/styles,
  rollback and new Gold/ETH/alternative-window scenes did not pass a new gate.

## Visual, motion and Android

- Real native 186-bar BTC 5m/UTC feed at 0.01 price tick. The archived
  reference is JPEG-origin; retaining a PNG crop does not turn it into a
  lossless reference. Five observed time-ruler marks yield 2.194444 px/bar;
  eight price-ruler marks support 0.354867 px/USDT with a max price fit
  residual of 0.647 px. Actual TradeLab Dart viewport and price-transform
  functions were run for all 186 horizontal centers and 744 OHLC y
  coordinates against that **fit** (arithmetic residual <1e-9 px). That is
  not independent detection of every candle or cross-renderer raster parity.
- Diagnostic witness uses authentic fixture, 2 decimals and candlesticks
  rather than reusing an unrelated generated chart. The fresh permitted
  TradingView scratch layout crashed during initialization and no fresh
  lossless aligned native screenshot was verified. The local Flutter SDK
  download was unavailable; public Flutter CI passed its local/synthetic
  chart tests but did not receive the private fixture. No matched
  TradingView/Flutter light/dark before/after PNG, color/text verdict,
  or true cross-renderer heatmap is claimed. Owner-only overlay is geometric.
- ARM64 archive repeats deterministically and verifies 951 manifest entries,
  of which 904 guest payloads are independently verified. The exact
  c33fdb8 runtime uses the previously attested aligned NDK native binaries
  because native C sources did not change, and latest compatible Python
  files. The shipped Linux synthetic expectation was independently
  regenerated byte-for-byte. No authorized ARM64 device, guest run, Flutter
  execution, full private fixture execution or thermal claim. The package
  contains an authorized-device preflight and commands, not an APK.
  [Official Android Device Streaming via CLI](https://developer.android.com/tools/agents/android-cli/commands/device_remote)
  is a conditional alternative for the synthetic CLI smoke: a compatible
  physical device can be connected to ADB. An authorized existing project,
  confirmed remaining no-cost quota and approval to send only that payload
  are required first. [Spark streaming quota](https://firebase.google.com/docs/test-lab/usage-quotas-pricing#android_device_streaming_quotas).
  No project, billing, reservation or transfer was started.
- [Perfetto motion gate](../runtime_probe/ANDROID_MOTION_STAGE19.md) adds a
  loss-rejecting FrameTimeline measurement path and data/gesture identity
  checks. No comparable real device traces, touch-to-present evidence,
  FPS or native jank number was acquired.

## Read-only providers and optional research

Direct official market-data control and optional combined stream each passed
4 × 90-second holds over two BTC/ETH generations (3,612 raw, 3,609 shared).
Quotes stayed revoked through forced 10-second blackouts, with no observed
sequence regressions. Reconnect to fresh quotes took ~31 seconds raw and
~41 seconds shared on separate non-ABBA trials. Earlier failed shared
recovery remains in the evidence. Transport tracing isolated some waits
before the HTTP proxy's CONNECT reply, not a Binance-origin determination.
No provider/default changed, and there was no authorized cTrader session
available to exercise. Kronos stays off; LEAN/FinGPT/Google Gen AI remain
optional; no acceptance threshold, strategy risk policy, trading, holdout,
production chart or APK was changed.

## Measured performance, not device certification

The frozen AHV10 oracle was generated without any durable checkpoints. The
original 170-transition workload and the new independent stress workload
are separate. The frozen feed contains 11,481 chart bars, 238 closed legs
and 461 fills. Record-level digests agree when the verified runs cover the
same transitions.

| Fixed-index sample (full AHV10) | Anchors / durable bytes | Build (CPU / wall) | Seek median / p95 / p99 / max, wall | Reprocessed bars / peak RSS |
| --- | --- | --- | --- | --- |
| Stage 18 hybrid baseline (separate run) | 23 / 6,134,518 | 200.98 / 312.99 s | 4.73 ms / 2.60 s / 5.73 s / 6.67 s | 3,126 / 193,804 KiB |
| Stage 19 exact integrated packed 64, 170/170 | 180 / 30,777,877 | 274.70 / 473.13 s | 8.35 ms / 1.325 s / 1.639 s / 1.765 s | 1,269 / 137,384 KiB |
| Stage 19 isolated Replay tranche packed 32, 170/170 | 359 / 58,906,065 | 358.13 / 501.77 s | 9.21 ms / 1.534 s / 1.800 s / 2.208 s | 754 / 140,352 KiB |
| Stage 19 isolated Replay tranche packed 64, 170/170 (contended host) | 180 / 30,802,515 | 265.27 / 307.84 s | 22.23 ms / 4.511 s / 6.574 s / 7.495 s | 1,269 / 137,336 KiB |

The 64-stride integrated run matched the prior outcome digest
`73fd637e09f0de970d768a8010fab6af2e9f971855819775f08a244ea06ce69e`;
cold process/open/fingerprinting took 1.20 wall seconds separately. In that
170 run, 31 arbitrary indexed seeks had p99 **1.765 s** and eight exact disk
restores are separately measured. The 32-stride isolated Replay run
excludes other runtime changes; its 32 arbitrary disk seeks had p99 **2.208 s**.
A separate fresh, unindexed visit to bar 6,000 matched the oracle after
processing all 6,000 bars in 65.60 s wall (1.01 s cold-open separately).
None proves <1 s at p99. Higher CPU/write time, cache size and host contention
make this comparison distinct from a controlled claim of global speedup.

On the exact integrated build, selected packed data bytes were
30,773,701 vs 46,954,575 compressed bytes if those same records were each
encoded whole. 38,867,725 raw bytes were reused from authenticated bases.
At isolated 32 spacing the corresponding 58,899,741 vs 93,509,009 selected/full
bytes explain why the whole-record comparison would exceed the same 64 MiB
budget. In a CPU-pinned serial exact-anchor ABBA diagnostic (16/16 each),
median CPU of full vs delta was 532 vs 555 ms, without faster delta restore.
A separate instrumented profile points to schema/depth scanning, JSON and graph
restore, rather than disk blocks or delta application, as the main CPU costs.
Real layout measurement is required before selecting any default; no increase
to application or diagnostic limits.

The opt-in adaptive plan, given a separate per-bar CPU profile of the whole
11,481-bar stream, selected 180 anchors under a conservative 56,951,280-byte
estimate. Its **reexecution proxy** was 1.177 s worst vs 1.893 s uniform at
the same cardinality. It does not measure disk restore, actual byte
admission or seek distribution, and is not used to choose the measured
independent stress destinations or auto-promote a production policy.

### Graph-validation comparison

Instrumented isolated archived run (4,608 processed, 576 compared), same
ordered digest for all four variants. Wall readings varied with shared
host load; no full model speedup is implied.

| Validator | CPU seconds | Wall seconds | Peak RSS (KiB) | Native archived events |
| --- | ---: | ---: | ---: | ---: |
| Full | 108.864 | 121.694 | 39,308 | 157/157 |
| Ordinary index | 106.588 | 123.133 | 38,308 | 157/157 |
| Packed index | 120.380 | 267.941 | 38,976 | 157/157 |
| Experimental adaptive | 112.595 | 161.747 | 39,744 | 157/157 |

The adaptive rule selected packed for only 20/4,608 bars. There is no case
here for making that heuristic or either index the default. Keep Full as the
independent reference and benchmark larger/differently-mutating workloads
before promotion. Standard, Heavy and Isolated Analysis contracts are still
host-only experimental; device budgets and any resource policy change need
approval. Long-running Forever retains reachable references; storage
compression and deduplication cannot reduce its logical count. No explanation
for the 14 old native differences was established.

Final integrated Full validator plus compact storage/journal: **180/180**
ordered native historical events on 10,944 bars, zero missing, extra or
order-only differences. The separate final archived Replay comparator
matched **157/157** on 4,608 processed / 576 evaluated bars. The long
diagnostic crossed the unchanged app cap at candle 7,275 (100,096 cells)
and peaked at **185,017 cells / 53,502 references**, 216,148 KiB RSS,
886.37 CPU / 1,072.31 wall s. The earlier selected Stage 18 diagnostic
reported 806.42 wall s; these are different graph options and host load,
not a controlled proof of a speed improvement. No cells were hidden or
pruned. The resource and mobile gates remain open.

### Engine scaling and verification

Process ABBA rechecks used the same core and separate receipt digests, but
wall measurements were noisy. The Fractal experiment preserved 78 events,
with paired CPU medians 34.30 and 33.60 s; it did not establish a
material full-engine improvement. The synthetic 100k reference/EMA CPU
median was ~5.93 vs ~5.70 s and 1M ~54.12 vs ~55.07 s (wall at 1M varied
from 57.8 to 132.0 s), with identical output hashes at each scale. Neither
small dispatch allocation changes nor old MTF memory improvements imply an
Android/indicators-simultaneous performance pass.

[Exact core Quant PR](https://github.com/775878805Osamaha/TradeLab/actions/runs/48581401914),
[exact core Flutter](https://github.com/775878805Osamaha/TradeLab/actions/runs/48581401772),
[QA Quant PR (five jobs)](https://github.com/775878805Osamaha/TradeLab/actions/runs/48582194562),
[QA Flutter (one job, no APK)](https://github.com/775878805Osamaha/TradeLab/actions/runs/48582194603),
and both Quant push runs succeeded. Local QA suite ran 886 Python tests
with 838 passes and 48 optional skips; Dart process progress and reopening
and the isolated Flutter cancellation widget were separately tested. Private gates were separate; GitHub did not receive their fixtures.

### Six-spacing frozen AHV10 storage study

All methods used the same 64 MiB, 24 segment and 8 MiB per segment ceilings.
This table is the isolated Replay tranche; the integrated stride-64
performance row above is the separate final-runtime recheck.

| Spacing (bars) | Encoding | Retained / attempted | Physical bytes | Coverage |
| ---: | --- | ---: | ---: | --- |
| 16 | base + deltas | 359 / 718 | 62,159,665 | 12 packs evicted; first retained 5,760; **reject layout** for general-range coverage |
| 32 | base + deltas | 359 / 359 | 58,906,065 | Entire range from first planned anchor |
| 64 | base + deltas | 180 / 180 | 30,802,515 | Entire range from first planned anchor |
| 128 | base + deltas | 90 / 90 | 16,655,775 | Entire range from first planned anchor |
| 256 | base + deltas | 45 / 45 | 9,568,626 | Entire range from first planned anchor |
| 512 | base + deltas | 23 / 23 | 6,001,044 | Entire range from first planned anchor |
| 64 (control) | whole per anchor | 180 / 180 | 46,990,510 | Entire range from first planned anchor |

The shared-graph sweep evaluated 11,481 bars **once**, comparing equivalent
frozen states and storage writes at the selected intervals. For the shared set
(16/128/256/512 delta and 64 whole) wall/CPU were 731.96/508.01 s and peak
RSS 148,424 KiB, not a fresh end-to-end build per entry. Independent 32/64
builds are above; per-layout write CPU/wall/evictions are in the private
receipt. The study rules out dense 16 for full coverage with this implementation
without raising the disk budget. It does not prescribe 32 or 64 as a default.

On six selected common late-history destinations per grid (three exact
and three nearby), all 36 digests matched the continuous result; the
16/32/64/128/256/512 wall medians were 483/436/551/474/428/372 ms,
respectively. The same few selected positions and one workload only
isolate restore behavior and do not substitute for random-seek p99.

### Completed independent seek stress

The opt-in Stage 19 Replay tranche verified **1,170/1,170** actual
AHV10 transitions in one fresh process: 170 previous targets plus 850
seeded arbitrary actions and 150 clustered sequential actions, selected
independently of checkpoint layout. All 1,000 additional transitions
matched the continuous oracle. This is a separate runtime tranche from the
exact final 170 run above. At stride 64: 917 disk restores, 252 active
origins and one cold origin; 29,644 bars reevaluated; RSS 142,724 KiB.
Wall median/p95/p99/max: **0.955/3.018/5.017/7.526 s** over all 1,170.
The new 1,000 alone were **1.003/2.302/4.297/5.973 s**; 864 of those
were independently selected, non-exact disk restores (**p99 4.397 s
wall / 2.165 s CPU**). Exact state digest:
`0ee245dff30d7e9bf9042f3b57240f794a2683d7b60d38a2c12ea6db1a8494bd`.
No one-second general-seek approval or promotion.
