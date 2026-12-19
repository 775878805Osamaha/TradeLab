# Stage 20: authenticated binary Replay, same-data Flutter capture and release gates

Base `daa626925802bbff95671c784698996ecbbf8c9a`.
[Tested runtime and isolated tools](https://github.com/775878805Osamaha/TradeLab/commit/4724d9a4b3acfcddddb4cafb8b3645aceaf2c219)
continue [draft #761](https://github.com/775878805Osamaha/TradeLab/pull/761)
on `integration/ai-quant-lab`. **No release approval.**
See [Master Acceptance Matrix](MASTER_ACCEPTANCE_MATRIX.md).
Private market data, source recordings, ledger values, checkpoint files and
original raster captures were kept out of GitHub and CI.

## Same-data visual execution

Flutter 3.50.2 rendered the **186** sealed BINANCE:BTCUSDT five-minute
candles at their actual archived values. Private diagnostic viewport:
477×813, UTC, 0.01 price tick. Filled-candle witness repair and absolute
package-URI type consistency apply to the isolated QA path only.
The four real PNGs are uncalibrated, calibrated light, calibrated dark,
and calibrated wick-snapping control. Colors and layout were not copied
from vendor code, and no production chart default changed.

The original archived viewport still comes from JPEG and contains
overlays. The comparison cropped the same 300,915 pixels and reported raw
RGB errors without hiding font/anti-aliasing and overlay differences:

| Variant | Mean absolute R | G | B (each out of 255) |
| --- | ---: | ---: | ---: |
| Uncalibrated local Flutter | 18.619 | 18.859 | 18.612 |
| Calibrated light Flutter | 14.544 | 14.654 | 14.439 |
| Calibrated wick-snap light control | 15.074 | 14.977 | 14.735 |

The noisier snapping control was not selected. Independent raster
silhouette measurements retained **21/186** candles: median absolute
differences were **0.5 px** x-center, **1 px** top wick, **1 px** bottom
wick and **1 px** silhouette width. Maxima were **1/14/3/1 px** respectively.
Rejected: 113 clipping/overlay/short masks, 44 neighboring same-color
overlap, eight ambiguous chromatic traces. No independently measurable
body-width pair survived the narrow original spacing and JPEG; the wick
and silhouette result is not a body-width verdict. Dark Flutter output
has no matched dark native comparator.

The official scratch TradingView render crashed before an aligned native
lossless snapshot or new Pine logs could be captured. Reencoding archival
JPEG as PNG was not treated as lossless. No pixel, full visual, native
RTL, or motion parity approval. Paired raster overlays, diagnostics,
private fixture and checksum manifest were delivered owner-only.

## Replay implementation

Opt-in, data-only `TLRBN001` version over authenticated packed records:
typed little-endian token/float/int lanes, compact inline integers,
interned UTF-8 strings, reference tokens and bounded vector lane. Auth is
checked before graph restore using the existing explicit trusted codec
configuration, with exact source/input/market/runtime/route provenance.
Explicit limits cover bytes, counts, text, numeric range, depth, finite
float, references and complete lane consumption. Retains the existing
graph allowlist and rebinds to the independently compiled seed. No
pickle, general class resolver, caller path override or executable
deserializer. Binary and legacy JSON formats remain explicitly separate,
default storage behavior unchanged.

The worker was killed after authenticated binary anchors had been
persisted. A fresh worker reopened the exact state with zero reprocess
for its saved anchor; mismatched codec refused. Prior corruption, ENOSPC
and incomplete write checks remain in force. The independent
continuous AHV10 oracle used no persistent archives: 11,481 chart bars,
238 closes, 461 executions, 2,122 distinct expected-position hashes.
Targets are 170 original + 1,000 prior independent + 1,000 new independent
(850 fresh arbitrary destinations and 150 consecutive movements, with no
overlap with the older targets). This is separate from selecting anchor
layout.

### Controlled codec and sparse-layout evidence

Six real graph positions in a codec-only ABBA isolate showed median raw
bytes 3,063,007 → 1,629,180; whole-record zlib median 303,153.5 → 242,578;
bounded decode median CPU 188.28 → 150.27 ms and wall 240.59 → 176.48 ms.
These exclude HMAC/inflation, graph binding and bar replay. Small
same-engine core-pinned real seek ABBA (24 independent targets, four arms,
same outcome digest and 350 replayed bars per arm) improved median seek
wall 727.19 → 562.19 ms and CPU 726.32 → 556.43 ms at stride 32; peak
RSS ranges 134,436–134,568 → 115,688–116,028 KiB. Six-position 64/128
diagnostics also matched hashes; not a p99 or Android certification.

| Spacing | JSON delta physical bytes | Binary delta physical bytes | Retained in each |
| ---: | ---: | ---: | ---: |
| 32 | 58,865,987 | 49,464,909 | 359 |
| 64 | 30,777,877 | 25,691,524 | 180 |
| 128 | 16,642,068 | 13,669,871 | 90 |

Same-engine causal storage study; no evictions. Binary writes used more
CPU at 64 and 128 in the shared-capture sweep; do not infer universally
faster index building. Exact integrated stride-32 path retained 359/359
in 24 files, **49,465,585 bytes**, 0 rejected/evicted; build **333.74 CPU /
393.57 wall s**, **125,176 KiB** peak RSS; 238 closes / 461 executions.
The unchanged 64 MiB / 24-file / 8 MiB-per-pack limits apply. No proof that
a full 16-bar binary grid fits; do not adopt it or accept early-history
eviction. No default density or automatic adaptive layout is promoted.

The experimental past-only backward prefetch guesses from published
navigation, never loads a cursor beyond the visible point, evaluates no
bars, and charges admission to the existing bounded memory tier. It is
not registered in production. No claim of general adaptive spacing, mmap,
lazy future state, or elimination of graph reconstruction.

## Language, broker, state and integration

- Re-evaluate bounded immutable/unshadowed global request aliases within
  declared remote context in v5 opt-in and native v6 routing; preserve
  alias independence from chart values and four closed causal legs.
  Archived native **84/84 nested** and **528/528 weighted TA** rechecked.
  New local alias probes matched 60/60 against derived archived direct
  observations; no fresh native results after the editor crash.
- Implement isolated historical protective trailing activation,
  ratcheting, fractional exits and cancellation and Replay persistence, with
  rejection of unsupported ambiguous cases. New local 14-bar fixture:
  four closures and seven fills; previously native 98/98 ×3, 262/262
  and 277/277 rechecked. No new native trailing evidence. No realtime,
  general pyramiding, Bar Magnifier, margin parity or live execution.
- Separate four original/monitor/extended/state AHV10 gates re-run
  privately; synchronized fresh data: 183,696 state fields, 11,481
  capital-held values. Both vintages evaluated independently for 11,481
  observed cumulative drawdown points. 234/238 closes and 453/461
  local fills, 15 margin events, 238 realized equity values and 21
  Tester measures retained. No inference of native tick path or hidden
  pending state.
- Isolated Flutter workspace can explicitly mount persistent playback
  controls. A late result after new scrub, cancellation, symbol/timeframe,
  feed or script change cannot be applied. Real Linux Dart↔Python process
  exercised two lanes, forward and backward, with controlled separate
  stale, malformed and retry checks. No production registration and no
  proof of Android process/UI behavior or full Strategy Tester integration.

## Android and motion

Exact ARM64 Native CLI archive built twice byte-identically on Code
`4724d9a`; 952 internal pins / 904 payloads audited. Native outputs
and expected Linux synthetic smoke reverified, but still **no ARM64 run**.
The updated [local no-APK runbook](../runtime_probe/ANDROID_STAGE20_LOCAL_DEVICE.md)
uses a read-only doctor, then pins the boot before any permitted upload and
after the smoke; a boot mismatch rejected the shell transfer path in test.
No local ARM64 target, authorized cloud project or reservation. The
approved-device package is synthetic only, and no external private
fixture transfer occurred.

The offline Perfetto pair comparer rejects mismatched gesture/data/workload,
viewport, refresh rate, thermal/animation settings, trace identity or
measurement windows. It does not invent touch-to-present or UI/raster
load from frames; no real traces obtained. 60/120 Hz budgets remain
targets, not measured outcomes. No APK.

## Provider and risk status

Discontinued generations remained fenced during public Binance
diagnostics, with repeated clocked proxy, TLS, transport-ready, Upgrade
and same-REST-response observations. Setup failures remained, including
connection attempts with no observed CONNECT reply; not a provider
origin-fault verdict. An independent 120-second repeat verified 2/6
symbol holds (2,414 accepted diffs, zero stale/sequence violations);
10/12 live snapshots did not observe a CONNECT reply. The exact guarded
short run verified 2/6 30-second holds, 612 accepted diffs and 0/4
adjacent recoveries. On that run eight snapshot attempts ended before
the CONNECT reply; two TLS-complete requests spent most of their 11 s
budget before reaching that boundary. Quotes stayed withheld through
the two planned blackouts; not evidence of fast recovery or release
availability. No production feed or failover promotion. cTrader
remained read-only and was not exercised without authorization. Kronos is
off by default; LEAN, FinGPT and Google Gen AI remain optional. No final
holdout, paid service, live trades, main merge or risk changes.

### Isolated prefetch and resource evidence

Across three selected backward navigation triples on the real integrated
AHV10 binary grid, 12 ABBA outputs were exact (six cold seek, six with
prefetch). A capped earlier state was admitted in all six warm arms.
Median subsequent seek was **363.2 → 20.1 ms**; charging the prefetch
work increased the warm total median to **506.0 ms**. Admission retained
at most 5,024,441 estimated bytes here and never moved the visible cursor.
Scope is successful predicted backward navigation, not a random cohort,
not automatic acceleration, and not a layout promotion.
No workload requiring future-dependent lookahead was modified to do
causal Replay; the pinned Forever and Fractal observer routes retain their
strict rejection, separate from authorized historical/archive diagnostics.

The existing experimental resource envelopes (not approved policy):

| Profile | Per-worker RSS | CPU / wall limit | Checkpoint budget | Logical-cell ceiling | Concurrent limit |
| --- | ---: | ---: | ---: | ---: | ---: |
| Standard | 128 MiB | 30 / 60 s | 32 MiB | 100,000 | 4 |
| Heavy Indicator | 256 MiB | 120 / 240 s | 64 MiB | 100,000 | 2 |
| Isolated Analysis | 384 MiB | 1,800 / 3,600 s | 64 MiB | 250,000 diagnostic only | 1 |

Proposed profile reservations count potential external checkpoint space
in addition to RSS. E.g. two Heavy envelopes reserve 640 MiB before OS
and UI headroom; this is an arithmetic upper envelope, not a phone
measurement. An independent Full traversal remains the correctness
reference. Compact runtime hints skip scanning only proven atomic
scalar slots while counting every cell, preserve reverse traversal
order, and disable themselves when a non-atomic write cannot be ruled
out. Neither technique logically shrinks reachable graphs. No change
to the app's 100,000 or isolated diagnostic 250,000 cap.

### Integrated engine and cold-visit measurements

Forever's exact diagnostic Full path preserved **180/180** ordered events
on 10,944 candles, zero missing/extra/order differences, with the
unchanged peak **185,017 cells / 53,502 references**. It reached 100,096
cells at candle 7,275 and therefore still does not fit the app ceiling.
Stage20: **861.40 CPU / 895.73 wall s**, 212,220 KiB peak RSS; sampled
median/p95/p99 **86.45 / 189.27 / 228.63 ms** over 86 sampled steps.
Stage19 separately measured 886.37 CPU / 1,072.31 wall s and 216,148 KiB;
different host conditions make the wall delta non-causal, and the sampled
p99 did not improve. The isolated archived Replay route retained
**157/157**, with the original missing comparative feed declaration.
Neither Stage20 render nor engine work establishes a cause for the 14 old
native-to-native changes.

Core-pinned real Fractal ABBA retained 78 ordered events with identical
digest; median CPU was **35.86 → 38.75 s** (worse in this experiment,
do not claim whole-runtime acceleration). The separate native drawing
observer matched 576/576 in all three ordered geometries. Synthetic
EMA/history ABBA preserved every digest at each workload:
100k median execution wall **4.14 → 4.34 s**; 1M **48.69 → 42.63 s**.
These are different controlled comparisons and do not prove physical
device timing or broad indicator speed. No default Bytecode/IR or
resource policy was introduced.

In a fresh integrated process deliberately deprived of both memory and
disk checkpoints, the first visit to bar 6,000 matched the independent
oracle only after evaluating all 6,000 bars: **77.61 wall / 77.04 CPU s**
with **0.95 s cold process/input setup** separately. This distinguishes
unindexed first visit from exact anchor or warmed-seek timing.

[Five exact Python PR checks](https://github.com/775878805Osamaha/TradeLab/actions/runs/48590220688)
and the [exact Flutter no-APK gate](https://github.com/775878805Osamaha/TradeLab/actions/runs/48590220773)
passed; the independent [Python push gate](https://github.com/775878805Osamaha/TradeLab/actions/runs/48590201874)
also passed. CI did not receive owner-only reference fixtures; the
four private gates and original-state sheet checks ran separately.

The experimental Full path's actual Linux observation exceeds Standard
in cells/RSS/CPU/wall and Heavy in cells/CPU/wall. It fits the listed
isolated host diagnostic envelope arithmetically, which is one worker,
not Android/concurrency approval. The narrow literal-input cache skips
only repeated validation of an immutable pure input expression with the
same exact override; changed overrides, input-qualified state and
unsupported forms still run their original validation paths.

The Replay-tranche-only full 2,170-seek run (a separate executable
measurement from the exact integrated run) matched 2,170/2,170,
median/p95/p99/max **0.603/1.033/1.250/1.653 s**, cold setup 1.168 s,
28,729 bars reapplied and peak 123,872 KiB. The newer independent
non-exact disk subset (855 actions) was **1.149 s p99**, and the prior
857-action cohort **1.319 s**. In a selected post-hoc prior-tail case
31 reapplied bars cost 503–539 ms CPU versus about 299–341 ms for
checkpoint read/application, so decode is not the only latency bottleneck.

### Exact integrated 2,170-transition timing

**2,170/2,170** published results matched the independent continuous
causal oracle on the exact Stage20 integrated runtime. The same exact
digest was independently reconstructed by four read-only correctness
shards (shard times are not the latency gate). SHA-256 of ordered state
digests: `57fdd6ac0cb13b557677b033aee46b973c98e6dbdf63b692f0c2804d9a739913`. Same final 238 closures and 461 fills;
28,729 candles reapplied during the measured seeks. Fresh process
cold setup alone took 1.352 s wall, excluding live index building.
Peak process RSS during the single-process run was 123,680 KiB; the
worker's measured transition block took 1205.07 CPU / 1211.84 wall s.
Shared-host load includes the diagnostic runs, not device evidence.
No protected holdout.

| Integrated cohort | n | Median ms | p95 ms | p99 ms | Max ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Legacy 170 | 170 | 6.65 | 769.07 | 928.66 | 1095.61 |
| Prior independent 1,000 | 1,000 | 651.46 | 1132.52 | 1365.14 | 1573.68 |
| New independent 1,000 | 1,000 | 574.60 | 924.15 | 1065.52 | 1344.50 |
| New non-exact disk | 855 | 621.35 | 943.34 | 1103.40 | 1344.50 |
| First visit from disk | 1,766 | 652.13 | 1037.14 | 1293.24 | 1573.68 |
| Exact disk anchor | 62 | 340.69 | 489.60 | 611.57 | 611.57 |
| Arbitrary indexed | 1,744 | 660.38 | 1046.15 | 1296.76 | 1573.68 |
| Active/warm (no disk hit) | 364 | 11.87 | 22.49 | 219.83 | 522.30 |
| Revisited, all tiers | 48 | 525.35 | 1183.24 | 1298.18 | 1298.18 |
| Backward | 937 | 609.37 | 953.03 | 1147.65 | 1573.68 |
| Overall | 2,170 | 587.91 | 1014.19 | 1272.82 | 1573.68 |

**The general latency gate is not certified.** The legacy mix is not a
representative non-exact disk cohort. For the new routed arbitrary subset
the measured wall p99 was 1.103 s (CPU p99
1.079 s); no sub-second general approval or default
promotion. Exact cold setup, first unindexed visit, directly restored
anchor, ordinary indexed, warm and backward seek scopes are separate.
