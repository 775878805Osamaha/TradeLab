# Stage 27: release-gate evidence

Exact base: `bf0f3cf5e0606af129d03921e49ecddc63686ab3`.
No merge, APK, enabled decoder, production chart change, market-source
substitution, holdout access, quota change or live trading.

## Implemented

- **Durable Replay:** graph resolve and binary capture no longer leave
  recursive implementation closures retaining their temporary arrays or
  cancellation callback after the synchronous operation. Success, failure
  and cancellation all release temporary references without collecting,
  changing the GC threshold, removing validation, merging decoded nodes or
  retaining graphs across checkpoints. The experimental C tape can reuse
  read-only token wrappers within a single already-authenticated parse;
  the ordinary decoder and existing Python graph validator stay separate.
  Mutable cycles and topology, alias distinction and strict provenance
  remain tested.
- **Cold execution:** scalar binding and dispatch shortcuts choose existing
  fallback on a type/schema mismatch; old versioned boolean/history
  semantics and Pine source are untouched. The evaluator also retires
  private recursive closures. On the non-overlapping pinned CPU4 ABBA of
  6,000 actual AHV10 bars: median wall 28.399→25.917 s, CPU 28.329→25.789 s,
  RSS 106,612→82,726 KiB and 4/4 exact. This is not comparable to a
  wall-time 38 s point from a different host load. Closure-only vs scalar
  specialization separate at 1,695 bars: 6.567→6.140 s median, same causal
  outputs. No unverified compiler/IR switch.
- **Pine native strategy:** same-ID resting stop/limit order amendments
  preserve the submission record, side, OCA group and quantity/trigger
  guards. Unknown features fail rather than approximating their impact.
  TradingView independently compiled v5 and v6 on standard
  BINANCE:BTCUSDT 5m UTC, 2026-12-07. In both, upper stop changed from
  46,683.24 to 46,665.63; filled once for 1.5 at 00:20 UTC, and the
  46,363.24 sibling never filled even after a later price crossed it.
  Local test matches stop intents, fill time/ID/price/quantity and the
  position/average-price series from the observed bars. This is not native
  evidence on Bar Magnifier, new margin features, or realtime tick order.
- **Isolated visuals:** horizontal pointer-span zoom with a 24 logical-pixel
  rebase zone prevents near-vertical two-finger strokes from changing
  candle spacing. Same Linux Flutter trace: 10→13.600615 px/bar before,
  10→10 after; deliberate horizontal pinch 10.329670→12.527473 with
  focal-candle drift under 1e-8. Existing tested PNG states did not change.
  Fresh native comparative images across multiple DPR/zoom levels are
  not established. No production viewport or device-motion claim.
- **Isolated runtime transport:** parse large JSON responses outside the
  Flutter UI isolate. Transport shutdown now starts the escalation deadline
  alongside stdout cancellation and fences responses after disposal.
  Real local Dart process witness parsed 200,000 characters, successfully
  used the next command, and killed a SIGTERM-ignoring child with an
  in-flight request after 2.012 s without publishing it. No Android/Flutter
  host assertion is implied by the standalone Dart test.
- **Termux:** public, synthetic package for the exact Stage 27 C source.
  48 Python/48 plain C and 16 shared-token restores of authenticated full
  and delta states matched; invalid MAC and pre-cancel were fenced.
  The task does not load R2 private fixtures or touch installed TradeLab.
  Stage 26's actual phone Fractal, archived AHV10 and Forever Replay
  receipts stay accepted *only* for their original R2 engine.
  The new user receipt verifies Stage 27 C source `8949d095…824c3357`
  on their physical Android 13 ARM64, with Termux Python 3.14.10 and
  4 KiB pages. It matched 48 plain C and 16 shared-token authenticated
  synthetic restores with the Linux projection, including fail-closed
  invalid MAC and pre-cancel. Compilation/import 1.174 s, total 9.863 s,
  peak RSS 182,036 KiB (synthetic probe, not full engine or app budget).
  Received file SHA-256
  `b23815f568ac639774045efa81261a8730dcac6a8beb8343ced74230e3e7c398`.
  No full Stage 27 device workload or Flutter assertion.
- **Forever experiment:** the archived and historical original sources
  remain unchanged. In a separate optional scalar-leaf graph scan,
  contiguous proven-terminal immutable array fields are validated in
  existing LIFO order without staging duplicate work items. Same real
  live-state validation ABBA: CPU 77.631→64.347 ms and traced temporary
  peak 3,833,916→3,801,100 B. The laboratory variant independently
  matched 180 historical and 157 archived actions in order. This is
  validation-only speedup, not a controlled whole program improvement.
  Peak stayed at 185,017 live cells/53,502 refs and the first 100,000
  crossing is still bar 7,275. The validator patch is an owner evidence
  experiment, not part of the integrated path or an Android budget.
- **New physical R2 receipt: full historical Forever.** Samsung Android 13 /
  ARM64 Termux, 4 KiB. Original archive/launcher/manifest and 119 listed
  SHA-256s verified; all receipt findings match the pinned Linux reference.
  The phone reproduced 180/180 ordered events on 10,944 bars, no extra,
  missing or order differences, at 185,017 live cells/53,502 refs. It ran
  1,692.614 s wall, 1,665.387 s CPU, peak RSS 69,164 KiB. This is the old
  R2 engine under its explicitly isolated diagnostic cap, not the
  standard application cap, a performance pass, or release approval.
  Original receipt SHA-256
  `b2ff6aa4f9315f267cb12fe8226eceb595f05aee6668f8d53e42ba4fe5a869e0`.
- **New physical R2 receipt: persistent Replay seeks.** The same Termux
  handset matched 170/170 actions and the pinned output SHA-256
  `73fd637e09f0de970d768a8010fab6af2e9f971855819775f08a244ea06ce69e`.
  All-action p99 1,290.294 ms, max 1.328664 s, 754 replayed bars,
  44.544 s elapsed and 118,692 KiB peak RSS. This is the R2 170-action
  deck, not the 4,170-action suite or the Stage 27 C decoder. The separate
  device index-build measurement requires its own receipt. Original
  receipt SHA-256
  `e798b4a97c1bb37b1d75012ef1a7f25ccb824c0abd630c2232f08c72cfa9545b`.
- **Binance:** the shared reader immediately fences published quotes on wire
  loss. A clean remote close during an unfinished interval can use the
  already-bounded opt-in retry. A second opt-in proof fences explicit
  snapshot coverage exhaustion and attempts an authorized refresh above
  the previous sequence boundary; crossed books and malformed transport
  do not qualify. Actual controlled clean close on the official wire:
  36.164/36.165 s to fresh BTC/ETH, 16 s witnessed hold per symbol.
  It was a *local* close, not a natural Binance outage. Separate natural
  diagnostic with 100-level snapshots: 2/4 complete holds, 585 accepted
  updates, no stale quotes or sequence violations, and the other holds
  fenced on coverage exhaustion. The requested recovery latency is not
  proven improved. No current authorized cTrader session.

## Controlled versus observed speed

- **Build:** on the full host run we observed 381.970→282.615 s wall
  across Stage 26/27 sessions (CPU 368.177→280.714 s). On the controlled
  1,260-bar/70-anchor prefix ABBA, the same pinned index occupied
  4,902,289 bytes in all arms; median wall 24.012→22.846 s and CPU
  23.621→22.614 s. Do not attribute the larger full-run difference to a
  single change or use the prefix to claim full-build ABBA.
- **Closure lifetime:** the deterministic regression checks immediate
  lifetime release, distinct nodes and deliberate cycles without
  changing runtime GC. Exact 32-position paired wall median
  0.261→0.268 s; this arm was not faster in median.
- **C reference-token memo:** same Stage 27 index, 32-position ABBA,
  equivalent ordered results; median wall 0.288→0.299 s. This branch is
  experimental only. Retain the independently callable plain C baseline
  and keep both experiment modes out of the shipped app.
- **Tail diagnosis:** a separate 170-position instrumented replay exact
  against the legacy oracle did not reproduce the first observed long
  seek at step 143; GC telemetry remains diagnostic, not an explanation
  attributed to a specific layer without corroboration.
- [No-APK Python CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48669882385)
  and [Flutter Range CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48669882613)
  passed all six jobs for code `f9081506a696b29efe94cf5174f707d7f65e1654`.
  The Flutter job observed the actual Pine workspace/Replay journey, both
  new child-process checks and touch-span widget tests. Local Flutter CLI
  reruns also encountered compiler/temp space failures; those failed local
  attempts are not counted as release evidence. Standalone host Dart
  child-process/ordered/cancellation/retry witnesses passed independently.

## Complete uninterrupted Replay and preservation runs

Each row includes all 4,170 independent-oracle matched actions in the
original order, 4,122 distinct cursors and 3,364 arbitrary indexed actions
on the 638-anchor layout. The repeated output digest was
`23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`.
Nearest-rank wall timings for arbitrary indexed actions follow. These
are distinct full host processes, not a full-cohort ABBA.

| Run | median (s) | p95 (s) | p99 (s) | max (s) | ≥1 s in all 4,170 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Stage 26: original opt-in C | 0.3285 | 0.5456 | 0.6761 | 0.9927 | 0 |
| Stage 27 laboratory memo | 0.2778 | 0.4328 | 0.5609 | 1.8209 | 1 |
| Stage 27 plain C, no memo | 0.2650 | 0.3996 | 0.4722 | 0.8427 | 0 |

**Host latency outcome:** the plain opt-in run passed both numeric thresholds for this one full fixture. Replay always preserved the digest and anchor budget. The plain C run used peak RSS 116,856 KiB. The memo branch is not selected for promotion. This does not approve a device or change app defaults.

**Source preservation:** Integrated Linux Fractal 78/78 events and
576/576 geometry snapshots, Forever 180/180 historical and 157/157
archived; the full historical diagnostic retained its original
185,017/53,502 peak cell/reference count. AHV10 original + observer and
extended + full state gates retained 234/453 and 238/461 closes/fills,
15 margin events, 238 realized curve points, and 21 workbook metrics
within display tolerance. A separate fresh-reference comparison matched
183,696 evaluation values and 11,481 capital-held results. Frozen and
fresh each matched the 11,481 confirmed cumulative drawdown projections.
These checks do not infer native intrabar ticks or unavailable fields.
