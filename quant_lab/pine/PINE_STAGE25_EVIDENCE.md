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
- **Forever:** retire references to obsolete rollback preimages after the
  transaction ends rather than waiting for Python GC. The previous confirmed
  graph and all reachable or replay-observable objects remain intact. The
  archived journal-only comparison matched 157/157 in both runs and observed
  peak RSS 36,140 → 30,528 KiB. Wall time increased in that shared-host pair;
  no wall speedup is claimed from it. The 100,000-cell application bound and
  separate existing 250,000 diagnostic bound did not change.
- **TradingView:** the fresh browser rendered its actual BTCUSDT 5-minute
  workspace. That workspace contained multiple charts/studies and differing
  market time; it is not a new matched visual reference. No external native
  broker report or signed clean PNG is substituted by a local test.
- **Broker:** scoped absolute protective-bracket verification, partial
  quantities and explicit guard failures have local tests in both Pine
  versions. [Capture probe and limits](PINE_STAGE25_VERIFIED_BRACKETS.md).
- **Isolated chart:** opt-in trend-line anchors, undo and prefix-safe drawing,
  long-press crosshair drag, and reused candle/Pine projections. Linux real
  native worker/editor/Replay journey and 95 genuine Binance candles, both
  themes. Existing 14/14 gesture images unchanged. Not native TradingView
  image parity, physical gesture latency, or the production chart.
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
