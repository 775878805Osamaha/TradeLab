# Stage 17: resource admission, Replay state, Android CLI and native probes

Baseline: `70baebd` on `integration/ai-quant-lab`. No production/Android app routing, no APK, no changed graph/diagnostic limits, no real trading, no source substitution, no risk policy changes, and no use of the research holdout.

## Forever and experimental resource policy

The transactional reference index is opt-in and uses the existing mutation journal. It reuses edge packets by identity and invalidates shared backing-store aliases when their mutable owner changes. Reachability, traversal order, depth and existing logical cell counts are kept; it discards only obsolete analysis packets, not reachable Pine objects. Independent randomized comparisons, rollback/failure cases, unreachable cycles, and weak-reference reclamation regressions are exercised. The default recursive/full validator remains the supported fallback. Scope binding operations use direct dictionary reads/restores without changing symbol lifetimes.

A generic [Linux supervisor](../runtime_probe/supervised_worker.py) provides a disposable offline wire-process, with provisional and final RSS observations, CPU and wall limits, bounded result buffers, isolated cancellation and concurrent reservations. A worker that hits a bound, times out, fails, or is cancelled publishes no partial output. Exact equality with direct Python output and genuine CPU, RSS/wall/cancellation rejection are tested. This is neither a general OS sandbox nor Android process isolation. A CI run reproduced Linux wait4 lifetime RSS inheriting the parent’s pre-exec high-water mark. The admission now uses the actual post-exec worker VmHWM (after response serialization), keeps the inherited wait4 value separately in the receipt, and rejects the result when the actual worker peak exceeds its measured bound.

| Candidate only | Existing logical envelope | Worker RSS / CPU / Wall | Owned checkpoints | Status |
| --- | ---: | --- | ---: | --- |
| Standard | 100,000 | 128 MiB / 30 s / 60 s | 32 MiB | Linux wire test only, unchanged application limits |
| Heavy indicator | 100,000 | 256 MiB / 120 s / 240 s | 64 MiB | Linux wire test only, unchanged application limits |
| Isolated analysis | Existing maximum 250,000 | 384 MiB / 1,800 s / 3,600 s | 64 MiB | Offline diagnostic classification only; not enabled in generic wire requests |

These are test envelopes, not a recommendation to use arbitrary limits. A host-provided capacity must cover each reservation; a script cannot choose or upsize it. The **100,096** legitimately reachable cells at the first over-limit candle remain ineligible for Standard and Heavy; compacting does not erase those cells. Peak RSS may include audit overhead; checkpoint byte estimates, owned physical memory and logical cells are separate units. Recommend keeping Standard unchanged and allowing only pre-selected, isolated offline diagnostics for larger graphs until an authorized ARM64 device proves per-worker headroom, responsiveness and robust concurrent cancellation. Adoption needs explicit owner approval after measured device validation. Do not infer a cause for the 14 older native differences from the aligned newer windows.

## Replay state and correctness

Replay accounting charges immutable sealed data once across anchors while keeping mutable state/checkpoint costs independently billed; no cap raises. Drawing audit event storage packs repeated field layouts without losing the exact output or dropping the existing history. The optional per-seek trace contains only bar ordinals, timing and resource counters, not feeds or strategy events. Cold forward gaps without eligible pre-existing checkpoints still require bar processing. No disk-restore format, unsafe serialization, assistance from a later bar, or automatic native lookahead rewrite was introduced. [Private AHV gate](../pine_replay_acceptance.py) compares pinned frozen data against uninterrupted **causal** execution, separately from native TradingView historical comparisons.

## Independent TradingView probes

- Two [language witnesses](probes/) compiled in their respective Pine dialects, then logged five values each (v5 and v6 documented arithmetic/color differences). Native data: v5 `2|2.5|255|137|235`; v6 `2.5|2.5|242|153|216`. The negative static request build in each dialect produced CE10123 (series symbol where simple is required), and the local frontend rejects both. Browser log transcription is not a connector export. Includes a conservative immutable alias rule; broader qualifiers, nested requests, field-history and RTL chart parity are unrelated and not certified.
- BTCUSDT 5m historical single-position Stop-Limit amendment, unarmed order only: 98/98 observed fields in 14 native bars (four fills/two closed positions, no cancellation fill), distinct reference scope from prior Limit and Stop. See [source](../pine_stop_limit_stage17_probe.pine) and [comparator](../pine_stop_limit_stage17_receipt.py). Prior 98/98 Limit and 98/98 Stop regressions remain independent. Activated amendments, order grouping, simultaneous ambiguous paths, general partial fills, Bar Magnifier and cross-instrument margin remain gated.

## Android and visual witnesses

[Android verification](../runtime_probe/ANDROID_STAGE17.md): a real x86_64 API 24 guest with observed 4 KiB pages received the slim bundle and streamed back all 903 installed entries for independent hash verification without unpacking in the host workspace. Five framed outcomes matched the Linux oracle and both cancellation cases passed. No APK. ARM64 and end-user Flutter/device timing, CPU/RSS, linker and thermal behavior remain separate.
Flutter CI generated and verified full-chart-region 760×480 light/dark screenshots with deterministic render regression and calibration receipts. These are isolated synthetic witnesses with the repo's chart renderer, not production routing. A real TradingView BTCUSDT 5m UTC image was captured read-only for orientation; its live data, viewport and calibration differ. It is not an input to a pixel-parity comparison. There is no matched pixel diff, live-motion, or on-device smoothness certification.

## Public market data

Sequence-floor handling rejects REST snapshots behind observed WebSocket history or a previously published watermark and stays within existing bounded same-route retries. Quote revocation precedes closing transport. Chronological phase receipts do not expose transport secrets. Repeated diagnostics saw both handshake-stage and REST-stage failures; no confirmed connectivity or speed improvement. The route probe reproduced failures prior to reported proxy CONNECT outside Pine, and did not identify a Binance origin cause. cTrader Read Only is still unverified; no alternate feed or credentials used.
