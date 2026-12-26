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

## Controlled host result and device candidate

The C binder parses no file: it binds references after authenticated tape
decode and the original preallocation checks. It uses registered record
classes, preserves aliases and distinct mutable identities, and remains
disabled outside the explicit lab route. Requests supplying a cancellation
callback still use the checked reference Python binder. The graph ABBA on
29 authenticated anchors (116/116 exact canonical graph projections) reduced
median thread CPU from 76.515 to 24.954 ms; no separate reduction of GC is
claimed for the binder. An instrumented 17-position end-to-end ABBA, with
the lifetime patch held constant, gave disk-seek wall medians of 221.342,
129.333, 154.366 and 194.754 ms in A/B/B/A order. This is a paired sample,
not a tail estimate.

One continuous optimized Linux process matched all 4,170 state hashes,
ran the native binder on all 3,602 disk restorations, and retained every
one of the 638 signed anchors (61,753,566 bytes, existing limits of 64 MiB,
24 packs and 8 MiB per pack) without eviction/rejection. Arbitrary indexed
seek p50/p95/p99 were 165.406/250.556/298.829 ms; overall maximum was
760.688 ms, zero movements at or above one second, worker peak RSS
94,284 KiB. No movement was excluded. This is **one Linux qualification,
not a controlled cold A/B or new ARM64 performance result**.

The new private Termux ZIP passed a Linux preflight for the packaged engine,
both native extensions, 11,481 candles and all 4,170 ordered oracle entries.
It uses the code tree `dc0973072488171a7baf2e54a76a5c33881c5fe9` and the
owner's frozen inputs. A new authenticated index must be built in a new work
directory because the engine fingerprint changed. The prior index and
receipts are kept. Android physical acceptance remains open until two new
receipts prove the full parity and performance requirements.

An isolated host sample split explicit output work: in 16 indexed AHV10
moves, table operations took mean CPU 4.620 ms, table snapshots 0.083 ms,
concrete TickOutput allocation 0.051 ms and the final frame copy 0.536 ms.
There were no line/box drawing operations in that sample. Inline plot
evaluation remains in the measured interpreter step; these are not general
rendering costs or ARM measurements.

Regression: 526 integrated Pine tests and 17 Termux lab tests passed. AHV10
observer retained the exact 2,673 native values and 238/461/15 ledger.
Fractal retained 78/78 and 576/576 geometry; Forever retained 180/180 history
and 157/157 archived in the lifetime candidate, with the same logical bound
failure in the standard profile. No new matched TradingView PNGs or physical
Flutter proof. The paired Binance connection experiment remains disabled.

[Code](https://github.com/775878805Osamaha/TradeLab/commit/6980c7eaa940a06332cafbe530071fb45a4d5e00)
passed [Python CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48776087962)
and [Flutter CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48776088092)
(6 successful jobs). Flutter CI explicitly exercised the new projection and
rewind probes. Nothing built an APK.
