# Stage 28: release gates and device handoff

Exact comparison base: `76596f102768b5db0fd2f261b7416ccc7b4eb4ba`.
No APK, main merge, production chart/source/risk change, quota increase,
live trade or protected holdout access. Phone evidence and host evidence
are separate. Signed index keys and owner market files are not published.

## Signed-index recovery

Fault exercises used a temporary owner-only copy of two real Stage 27
signed packs. All 24 original pack SHA-256 values were checked unchanged.
The terminal altered record was rejected by authentication; the plain C
path recovered from a previous signed point and re-evaluated 15 bars.
Persist then restored the exact original pack bytes, and an independent
reopen restored the terminal anchor with no bars replayed. A separate
altered manifest skipped the whole damaged pack, falling back 465 bars
to a valid earlier pack rather than decoding corruption. Cancel kept the
last visible cursor and pack. Injected ENOSPC and an actual killed writer
before atomic rename left the exact committed pack readable; the next
success reaped the staging file. The CLI is a host lab acceptance utility,
not a production startup fixer and not a user data migration. Stage 27
default production modes are unchanged.

## Full physical-device package

The separate owner-only Termux deck uses exact Stage 27 staged tree
`886dcfef16af76e3808e656e2e14a5ce671af5ef` and 76 manifest pins.
It keeps prior R2 untouched, preserves all 87 detached numeric/string
input values in the original declaration order, and checks the exact
reference route; loss of original ordering would legitimately change
the checkpoint-provenance identifier. Build and seek are independent
commands and publish their own receipts without `os.link`. Data and
indexes remain offline and owner-private. Only the locally compiled
ordinary C decoder can be selected; no shared reference-token mode.
Ctrl+C is safe; no APK, ADB, root, or desktop required. Phone timing
and numerical parity gates must be checked independently. Existing
R2 results and Stage 27 synthetic phone C proofs do not count here.

**Physical Android build passed.** The user's Stage 28 Termux build
receipt from Android 13 ARM64 with 4 KiB pages matched the pinned
reference build projection: 11,481 bars, 638 anchors, 61,753,566 B and
238 closes/461 fills, no rejection or eviction. Index preparation
588.548 s wall, 535.128 s CPU, peak RSS 103,248 KiB; whole receipt
includes provisioning and took 592.343 s. Original receipt SHA-256
`f62793e4517a4cc39898834bbbb8da8e3e6ecd07d80879e82a053b716f37a9fb`.
This does not infer a phone seek result, decoder invocation or p99.

## Scope of other improvements

- **Pine Stop-Limit:** known, better-priced parent stop may activate
  at confirmed submission close while the child limit is still passive.
  It cannot fill against prior ticks; unsupported ambiguous cases remain
  rejected. Two independent native v5/v6 programs on BINANCE:BTCUSDT
  standard 5m UTC (Dec 7) logged later execution 00:05 at 46,473.24 for
  qty 1.5, commission displayed 69.71, matching local closed-bar behavior.
  That native candle touched both triggers; it witnesses fill/commission,
  not an independently isolated native activation chronology. Local
  tests use discriminating gaps and causal reopen. No Bar Magnifier,
  realtime tick, MTF, or broad broker certification inferred.
- **Visuals:** isolated plot drag locks the initial axis. The same
  pointer trace used to scroll 4.2 bars sideways; now it pans price
  from y=139 to y=172 px with zero horizontal movement and an unchanged
  price span. Active drag is cancelled on rewind. A local 11-test suite
  and 14 identical prior render hashes preserve both themes and the pinch
  fix. New native visual multi-DPR capture was blocked by a renderer crash;
  native broker log captures are not visual evidence. No FPS claim.
- **Cross-runtime journey:** opt-in Linux CI explicitly builds C decoder.
  Dart FFI drives the workspace/CPython; a separate host worker builds a
  signed binary pack, exits, and a fresh worker restores it through plain
  C. Local host worker proof compares the state after excluding only the
  documented checkpoint path/counter and verifies both fields separately.
  Large response processing/UI cancellation remain fenced. No Flutter
  APK Android result inferred.
- **Binance:** real first WebSocket setup, REST/buffer queueing, local
  validation, sequence bridge and first publication are logged separately;
  unobserved phases stay null. No direct attribution of failures to
  Binance; known repeated pre-response transport losses are measured
  where observable. 7-second first-stage timeout is a diagnostic opt-in
  only. In natural ABBA, baseline recovered 4/4 verified symbol windows
  versus 3/4 candidate. Median whole-path latency for verified windows,
  counting prior failed WSS attempts and backoff, 47.863→62.714 s. Zero
  stale quotes/sequence violations. No promotion. No cTrader connection
  without a current authorized read-only session.

## Experimental decisions

- **Cold scalar IR:** bounded generated internal AST is independent of
  Pine-source evaluation and never selected by the integrated build.
  After fixing a literal-cache registration regression, the final
  controlled 6,000-bar ABBA matched all four exact causal hashes and the
  integrated-independent 508-test suite. Median wall 31.443→31.956 s
  (+1.63%); CPU 31.345→31.755 s (+1.31%); RSS 82,728→83,388 KiB.
  Corrected candidate matched 576/576 native Fractal geometry/text
  snapshots. Profile evaluator calls fell from 3,121,157 to 1,915,930
  on the shorter instrumented scope, but actual cold speed did not
  improve. The <10-second gate remains open; no promotion.
- **Forever logical ownership:** independent traversal and reference
  identity-set checking attribute all 185,017 charged cells at committed
  bar 10,831. FVG alone exclusively owns 184,938; 25 are shared between
  roots and 54 exclusive to other roots. 53,493 slots hold references
  and 131,524 are scalar/empty; the independently tracked graph has
  53,502 object identities, with only one multiply inbound node (21
  owned slots). SwingPivot and AnchorPivot object fields and array slots
  account for 170,427 cells (92.11%). No unrooted charged cells found.
  Root-resolved fields may still be referenced by subsequent bars, so
  removing them would require a separate proof of semantic liveness, not
  a deduplication or RSS redefinition. The gate still trips at committed
  bar 7,275 (100,096). No cap increase. The Stage 27 scalar-leaf scan is
  still opt-in research. A synthetic snapshot-copy proposal without
  model-level evidence is not integrated.
- **Tail profiling:** in the 250-action instrumented prefix, the largest
  earlier long actions did not repeat. For example action 188 was
  0.341 s when instrumented, with about 0.094 s CPU on its observed GC
  callbacks in that run. That is not an attribution of the separate
  observed 3.284-second action. No GC thresholds changed and no samples
  hidden or substituted.

## CI and reference preservation

[Python no-APK CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48675139554)
and [Flutter range CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48675139626)
passed all six jobs on integrated code `e6f1fc716ae08b9cb8f1e7b080a7b9700b5b8cb4`.
The Flutter workflow required the plain C witness file within the actual
widget journey and checked native disk reopen, stale frame fencing,
large response parsing, and force-termination fallback. Production
Flutter registration and chart defaults stay as before.

Four integrated AHV reference gates passed. Frozen 234/453 and extended
238/461 close/fill ledgers retain 15 margin events. The fresh diagnostic
compares 183,696 confirmed evaluation values and 11,481 capital-held
points; frozen and fresh both match 11,481 cumulative drawdown values
without inference about native intra-tick price trajectories.

## Completed host repeats: keep the production gate open

All three Stage 27 plain-C published cohorts (original plus two new
full repeats) used the 638-anchor layout, exact locked source and
timestamps; all 4,170 state hashes matched in each complete single
process. The following latency values are nearest-rank wall timings
over 3,364 arbitrary indexed moves; counts ≥1 s are across the full
4,170. The quiet repeat means **no intentionally co-pinned load**, not
a claim that the entire host was idle.

| Run | Median s | p95 s | p99 s | max s | ≥1 s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original Stage 27 | 0.2650 | 0.3996 | 0.4722 | 0.8427 | 0 |
| Stage 28 replay repeat, no injected co-load | 0.2770 | 0.4477 | 0.5590 | 3.2838 | 3 |
| Stage 28 same-core synthetic load replay | 0.3659 | 0.5766 | 0.6939 | 3.0498 | 5 |

The deliberate same-core companion attempted 15 ms CPU per 60 ms;
its observed aggregate CPU fraction was 25.0% of wall time.
It is a synthetic load scenario, not a claim of an attributable Android
slowdown or matched-core ABBA. No timing samples were dropped. Stage 27's
original 0.472 s p99/zero ≥1 s numeric pass is **not repeatably qualified**
across these conditions.

The **separately delivered exact owner ZIP** also completed a full Linux
host build and a fresh separate seek process: 638 anchors, 24 packs,
61,753,566 B, no rejection or eviction, then 4,170/4,170 and
3,602 plain C calls. Arbitrary p99
430.896 ms, overall max
0.635 s, seek process peak
99,808 KiB. The package fixes input declaration-order
identity independently of fixture values and compiled the original plain
C source; it did not use the memo option. This is a **Linux** package
qualification, not an Android result or a performance waiver.
