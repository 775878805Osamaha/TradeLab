# Stage 29 ARM64 follow-up

This follows the isolated Stage 29 code at `3180a294787b7dae7602ac42f86b0ed9a80c3e11`.
The production chart, sources, quotas, offline/no-live-trading boundary, holdout
and risk policy are unchanged. No APK or merge to main.

## Physical device diagnosis

The owner-supplied Samsung Android 13 ARM64 receipt, SHA-256
`51967d98fd7139a755fd094cc159f4630b2e751c056a0184c07d8eecd21dc15f`,
matched all 68 sample movements. Its ordered projection independently
recomputed from the original four frozen causal oracles is
`671b0c218dba635281ff98ef28f7d20de25678ca82b53d5779f595f43543975f`.
All 638 index anchors and original packs were unchanged. The timing groups
describe a selected sample; they do not replace qualification over 4,170
movements or attest to the device. The [portable verifier](../replay_lab/verify_termux_seek_profile.py)
validates the provenance, ordered sample pin, phase accounting and device scope.

| Exclusive phase | Mean wall | Share of sampled wall |
| --- | ---: | ---: |
| Object graph reconstruction and reference binding | 229.880 ms | 42.443% |
| Causal bar execution including runtime output | 182.870 ms | 33.763% |
| Observed GC callbacks | 68.655 ms | 12.676% |
| Inflate | 18.599 ms | 3.434% |
| Plain C tape decode | 14.903 ms | 2.752% |
| Final frame copy | 1.220 ms | 0.225% |
| File reads | 0.446 ms | 0.082% |
| HMAC | 0.408 ms | 0.075% |

Across 64 indexed samples, thread CPU was 98.254% of elapsed time,
with observed mean runqueue time 3.536 ms. Five indexed generation-2
GC observations were 147.915–172.677 ms; peak RSS was 132,668 KiB.
Neither the average nor any GC event proves what caused the earlier
phone's full-run maximum. Reading, authentication and tape decode are
unchanged; the targeted work is object construction and runtime ownership.

## Shorter object lifetime in the isolated runtime

The runtime initialization scanner, per-bar type inference and TA
snapshotter no longer retain private recursive callbacks (or their alias
memo) after returning. Aliases, cycles, transaction rollback and numerical
inputs are preserved. GC stays enabled; focused weak-reference tests catch
retention before GC. In exact same-core cold AHV10 ABBA (6,000 candles),
all four states match the frozen causal oracle; median wall 24.912 →
23.147 s, CPU 24.886 → 23.109 s, GC CPU 1.675 → 0.640 s, and peak RSS
65,448 → 65,388 KiB. This is not Android timing or a 10-second cold pass.

## Other independent gates

- The Binance probe retires and drains a stopped symbol's queue while its
  healthy sibling continues; it does not change approved sources, retries,
  timeouts or update sequence validation. Forty-five local tests; no live
  recovery-speed claim or authorized cTrader session.
- On the isolated Flutter chart, a validated timestamp-indexed revealed
  prefix is shared across projections. Rewind does not expose future
  anchored drawings. A standalone host projection ABBA tests that workload;
  it is not production Flutter, physical device motion/FPS or visual parity
  with matched TradingView references.
