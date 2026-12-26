# Stage 25: release gate evidence

Base: `3e8eed6cf1b6d13ef8d575efdf31d9fb0e9b4c26` on
`integration/ai-quant-lab`. **No release activation.** No APK, main merge,
risk or production-chart change, real order transmission, new resource limit,
or reserved holdout access.

- **Android synthetic CLI, physical:** see the [owner-local Android evidence and
  full-engine follow-up](../runtime_probe/ANDROID_STAGE25_DIRECT_PARITY.md).
  The original receipt stays in the owner's private Stage 25 archive.
- **Pine:** guarded input-expression preparation reuses previously validated
  immutable arguments only while lexical values and overrides are identical.
  One causal diagnostic at 1,695 matching AHV bars counted 147,465 → 87 input
  validations. Fully bound untyped calls use a precomputed parameter plan.
  Typed/overloaded/dynamic cases keep the normal evaluator. History allocation
  preserves logical lengths, values, and ownership.
- **Replay:** write-side checkpoint delta creation reuses one authenticated
  independent base chunk map per store, not a decoded snapshot. It does not
  change authentication, cursor provenance, cancellation, format, storage
  budgets or make future state visible. Verified on 55 real AHV records across
  four packs in eight alternating arms. CPU 1.026 → 0.619 s for the scoped
  delta construction plus verification work; this is not a seek benchmark.
- **Opt-in Replay packing experiment:** re-sealed all 359 established states
  with the same one-hop state format (24 files), 49,508,970 → 35,632,216 bytes;
  all 359 raw state payloads exact after authenticated reopen. A separate
  full 11,481-bar causal build at stride 18 retained 638 anchors from 18
  through 11,481 in 61,753,566 bytes, no eviction or rejection, and retained
  238 exits/461 executions. Not the deployed default or a sub-0.5 s p99 claim.
- **Forever:** retire references to obsolete rollback preimages after the
  transaction ends rather than waiting for Python GC. The previous confirmed
  graph and all reachable or replay-observable objects remain intact. The
  archived journal-only comparison matched 157/157 in both runs and observed
  peak RSS 36,140 → 30,528 KiB. Wall time increased in that shared-host pair;
  no wall speedup is claimed from it. The 100,000-cell application bound and
  separate existing 250,000 diagnostic bound did not change.
- **TradingView:** used the real Data Window and a separate private native
  chart, not the existing user layout. Five closed BTCUSDT 5-minute candles
  matched the official Binance data (20/20 price fields; 5/5 displayed
  volumes). The native Strategy Report yielded four v5/v6 bracket cases and
  40 matching fields, with supported-scope caveats in the
  [broker receipt](PINE_STAGE25_VERIFIED_BRACKETS.md).
- **Isolated chart:** trend-line anchors, undo and prefix-safe drawing,
  long-press crosshair drag, and reused candle/Pine projections. Real
  Linux worker/editor/Replay journey, actual Binance candles, both UI themes.
  The ruler now inherits the theme font; exported evidence refuses a missing
  real font instead of silently using opaque test glyphs.
- **Calibrated dark native raster:** on a lossless 24 closed-candle crop at
  six pixels/bar, the opt-in workspace painter measured all 24 candles
  at both segmentation thresholds. After snapping wicks/body to device
  pixels, all wick endpoints and body edges were within one pixel in the
  crop; the center difference was at most half a pixel. This is a candle
  raster measurement after independently calibrating the visible native
  grid, not full viewport pixels, native light theme, antialias equality,
  other zooms, or physical Android gesture latency.
- **Data:** opt-in same-WebSocket sequence-gap repair revokes affected quotes,
  restores only that symbol via official REST, and requires a fresh contiguous
  bridge. In a live Binance BTC/ETH test with a **locally injected missing BTC
  frame**, BTC recovered in 12.635 s while ETH stayed connected; both had
  101 verified fresh updates after recovery, no stale/sequence violation.
  A separate disconnect/reconnect observation verified only 2/4 symbol windows
  and zero adjacent recoveries. No release-grade reconnect claim. No authorized
  connected cTrader read-only session was available.

Independent release gates stay listed in the
[master acceptance matrix](MASTER_ACCEPTANCE_MATRIX.md).

## Integrated closeout

- **Authenticated Replay, ordinary 32-bar layout:** 4,170/4,170 exact states,
  digest `23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`.
  After the cloud command transport stopped, the 2,311-action prefix was
  preserved and the independent predecessor hash validated before executing
  the remaining 1,859 actions. This is two consecutive processes, not one
  uninterrupted latency run. For 3,502 arbitrary indexed seeks: median
  0.507 s, p95 0.808 s, p99 0.977 s, max 1.495 s, 29 at or above 1 s.
  This full observed wall p99 was worse than Stage 24's 0.780 s under different
  host conditions. No global speedup or 0.5-second release threshold is claimed.
- **Measured optimization scopes:** fresh 6,000-bar causal ABBA wall median
  39.339 → 36.726 s (CPU 38.817 → 36.485 s), same independent digest. In
  the 38-target ordinary layout ABBA, both former slow cases remained below
  0.663 s for the candidate; this is not the entire corpus. In the separate
  128-target comparison repeated over four arms, dense stride 18 reduced
  sampled median 0.504 → 0.433 s and p99 1.111 → 0.657 s (all 512
  replayed outputs exact, one arm interrupted and resumed). The profile
  remains optional research. The normal 359-checkpoint writer and all memory
  and file bounds are unchanged.
- **Full Forever:** integrated 10,944-bar historical run, 180 exact events
  in order, no extras or omissions; archived run also 157 exact. Physical
  process RSS 94,440 KiB on the full Linux run, versus 199,488 KiB in the
  earlier full run (not a controlled cross-stage benchmark). Full current
  execution: 719.950 s. The same 185,017 cells/53,502 references are reachable;
  the standard limit still rejects at bar 7,275. In the paired archived
  journal-only test, peak RSS fell from 36,140 to 30,528 KiB without changing
  reachable cells. Do not relax app caps or infer Android capacity.
- **Locked arithmetic:** all four AHV gates passed; 234/238 exits, 453/461
  fills, 15 liquidations, 21 tester values and 238 points retained. Fresh
  main-feed diagnostic: all 183,696 state values and 11,481 capital values,
  with frozen and fresh 11,481/11,481 confirmed drawdown prefixes kept
  separate. Fractal 78 events and 576 geometry/text snapshots exact; native
  styles and intrabar ticks are still separate.
- **Physical Android:** owner verified the pinned synthetic run. The full-deck
  preflight found Termux Python 3.14 did not expose `os.link`. R2 fixes receipt
  writing only; all 120 other package members are identical. Missing-hard-link,
  concurrent-writer, legacy-receipt and interrupted-write tests passed; no
  new full-engine Android receipt is yet assumed. The private deck's AHV,
  Fractal, archived Forever, and Replay 359-anchor build plus reopened 170
  motions were separately reproduced on Linux.
