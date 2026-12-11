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
