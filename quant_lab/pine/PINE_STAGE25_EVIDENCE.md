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
