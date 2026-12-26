# Stage 33 acceptance evidence

Base `9ce914abc829a2f3e47d9901439e685fd7282159` on `integration/ai-quant-lab`.
Engineering changes: `d92912eb480152bf1b2e9f96624b10c8e824133d`.
The standalone APK job uses explicit user authorization for the isolated app only.
[Build 1340](https://github.com/775878805Osamaha/TradeLab/actions/runs/48834371086)
is signed ARM64, with a verified independent app ID and assets; it has not been
launched during this qualification on the physical Samsung handset. No APK is
built by this documentation closeout.

| Gate | Verified Stage 33 scope | Release requirement still open |
| --- | --- | --- |
| Linux causal Replay index build | Direct capture retains 638 canonical checkpoints, 61,753,566 bytes / 24 packs; permanent storage/auth unchanged. Stage 32 complete ABBA passed 150 s. Stage 33 packaged build on Linux executed full on CPython 3.12 and 3.14.10 without hard links; each 638 byte-exact. | ARM64 physical build qualification with separate build/audit metrics; no default promotion. |
| Damaged index/partial write | Signed record tamper repaired exactly from causal replay; manifest corruption, ENOSPC, cancellation and killed writer tested. Package-level SIGINT and SIGKILL never exposed a partial index. | Device durability and restart; expected behavior for process-kill staging is private uncommitted scratch, not a valid index. |
| 4,170 arbitrary seeks and ARM64 tail | Full controlled warm A/B/B/A exact same process-level workload, only opt-in TA variant; 4,170/4,170 exact in each arm, 638 verified anchors. Arbitrary indexed p99 A1/B1/B2/A2 was 451.516/328.956/329.382/318.564 ms. All four had zero moves ≥1 s. Candidate improvement did not repeat; stays optional. Historic handheld arbitrary indexed p99 557.047 ms. | Repeat physical ARM64 <500 ms and none ≥1 s; no extra handset seek merely to prove index build. |
| Cold Pine 6,000 bars | Exact C numeric and transactional journal experiments; guarded TA preserved three original scoped benchmarks; did not meet <10 s. | Uninstrumented repeated <10 s and whole-language semantics on varied symbols/versions, no default until qualified. |
| Pine v5/v6 simulator | Unique already-filled named pyramiding lot, qty_percent absolute historical resting exits; distinct FIFO and ANY boundaries fail closed elsewhere. 554 Pine regressions and frozen private AHV/Fractal/archived Forever replay. | Native TradingView run of new compound cases, Bar Magnifier/intrabar, margin and trailing completeness. |
| Forever standard admission | Separate Linux process verified 180/180 over 10,944 and archived 157/157, 185,017 cells, 53,502 refs, peak 62,976 KiB; cooperative control/supervision/reap; no partial publication. | FVG alone 100,017 at bar 7,275 exceeds standard limit. No approval to change policy. Device thermal/UI budgets and app integration unproven. |
| Visual native comparison | 4 native light/dark PNGs at two zooms; 66 price / 37 time lines ≤1 px; confirmed candle geometry remains; volume tops 178/188 ≤1 px and all ≤2; full RGB MAE reduced. | Header/typography differences, official references on alternative DPR, more drawings/indicator coverage and coverage of all controls, no full parity claim. |
| Motion on physical device | Real host gesture harness verified anchoring, inertia stop, crosshair ruler labels, edit/remove with stable viewport. | Paired TradingView and Flutter physical touch-to-present, frames/jank and pressure test; no terminal/engine FPS proxy. |
| Flutter integrations | host prepared open 106.07→12.30 ms median worst UI gap on large requests, 131.15→69.49 MiB Dart max RSS; no overall latency claim. Separate native Dart real FFI/CPython 9/9 CLI frames and disk class reopened authentically on Linux. | Android 13 ARM64 installed-app launch/install, runtime/assets/natives, persistent preview, risk isolation and graphics; no actual hardware measurements yet. |
| Engineering Preview 33 | Standalone build only with `com.tradelab.engineeringpreview33`. ARM64 Clang link/ABI/static dependencies checked. No private case payload. | Physical installation and startup pending. Current preview does not deliver full AHV10 replay, full Forever import (source exceeds existing limit), or cTrader OAuth. |
| Binance and cTrader | Official ABBA baseline 8/8, experimental overlap 2/8; no stale/sequence emissions. Delayed CONNECT diagnosed separately; experiment not promoted. | <5 s validated fresh sequence within specified network; natural recovery and authorized cTrader read-only session. |
| Production / sealed final test | Unchanged. | No promotion, no risk/cap/route changes, no real trading and no main merge. |


## Warm Linux controls

Each fresh same-code process executed all 4,170 ordered moves on the same
pinned logical CPU with GC enabled, 3,602 native decode/bind operations and
31,037 reevaluated bars. Reference A and guarded TA candidate B both used
the same read-only authenticated index. The independent checkpoint census
verified all 638 raw records byte-for-byte (61,753,566 bytes on disk). Peak RSS
in order: 105,512 / 105,564 / 105,692 / 105,416 KiB.

| Arm | Arbitrary indexed p99 (ms) | All-move maximum (ms) | All moves ≥1 s |
| --- | ---: | ---: | ---: |
| A1 | 451.516 | 649.237 | 0 |
| B1 | 328.956 | 539.713 | 0 |
| B2 | 329.382 | 419.613 | 0 |
| A2 | 318.564 | 430.751 | 0 |

B1 was 122.559 ms faster at p99 than A1; B2 was 10.818 ms slower than A2.
All four passed the host threshold. This is not evidence that B consistently
improves the tail, and warrants no default or Android acceptance change.

The separate cold numeric and transactional journal experiments compare against
a guarded TA baseline, not against each other: median 28.757→27.792 s and
28.031→26.815 s respectively. Do not combine the improvements.
Packaged index construction on Linux took 97.015 s (CPython 3.12) and
110.670 s (CPython 3.14.10 with hard links absent); their audits are separate.

## Build and CI provenance

- [Exact APK source](https://github.com/775878805Osamaha/TradeLab/commit/72d40ac41091e325b4b43b29ca176e55796948a2).
  Version 0.33.0, code 3340, build 1340, ARM64 only.
  APK SHA-256: `688ce3dabbed07a389dd7d3da356a53643ac614d46c089ce968f5c4190cde6b9`.
- APK workflow and separate Flutter Range job passed.
  The [general Python suite at that snapshot](https://github.com/775878805Osamaha/TradeLab/actions/runs/48834371112)
  found one harness error: the subprocess in a kernel-guard test did not
  inherit unittest discovery's module search path. The closeout pins its
  module working directory and checks child stderr on failure. The 13 focused
  tests pass from a clean environment; the real CPU/parent-death assertions
  and production runtime are unchanged.

No release policy, main merge, risk or market-source change, live trading,
or holdout access. Private source, feed inputs, seals and original receipts
are not Git artifacts.
