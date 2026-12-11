# Stage 32: direct Replay checkpoint capture and integration gates

Base `80aecfca992ac13576e265c9dee45bf29ed630cb` on `integration/ai-quant-lab`.
No APK, merge, production chart switch, risk policy, approved data sources,
resource cap, external subscription, or protected holdout changed.

## Direct canonical capture (opt-in, host lab only)

`pine_replay_segment_acceptance.py build --native-capture --profile-pack`
collects closed causal runtime data directly into the existing TLRBN002
lanes. It avoids the Python intermediate graph of per-node lists and
reference-token lists. The ordered, bounded native traversal uses an
in-memory identity map, retains each pending object until capture completes
and never writes pointer values. Alias and cycle relationships, scalar tags,
UTF-8, NaN rejection, type/depth/size bounds and reference numbering remain
canonical. Only the trusted local capture routine supplies binary tapes to
the laboratory writer. The reader, HMAC, compression/delta, atomic publish,
quota and authentication policy are unchanged. Cancellation and signal polling
are retained. This is normal GIL-enabled CPython, not a free-threaded claim.

An initial uninterrupted Linux build finished in 124.388 s (121.217 s CPU,
86,448 KiB peak RSS). Causal advance 82.497 s; direct capture including
binary encoding 20.630 s; pack write 21.155 s. All 638 published records
independently authenticated and produced Stage 31's ordered canonical
SHA-256 `3a4925be85a47f1df56bab0c741e58cb822908a61679b57f04619f8851ad75c6`,
including the full 966,557,537 canonical bytes before compression.
Stored bytes: 61,753,566 of 64 MiB; no evictions or rejections, with 238
closes and 461 fills. This initial run is not whole-build ABBA. A separate
follow-up freezes one code tree for four consecutive A/B/B/A full runs
using the same authorized input data and CPU affinity without quiet output.
No implied Android performance, or approval to enable the direct capture
by default.

The direct writer test interrupts publication, cancels, reopens prior state,
damages a later record, checks authentication failure and restages it. No
old anchor loss in this fixture. Code does not attempt to bypass durability
or recover state from a foreign/unauthenticated file.

## Integration and acceptance boundaries

- Broker: the offline **market** `strategy.close(qty_percent=...)` simulation
  uses remaining linked size over named lots; explicit quantity takes
  precedence. Preserve FIFO vs ANY attribution and reject unresolved same-ID
  ANY partial attribution. [Scope and native probe](PINE_BROKER_PERCENT_CLOSE_STAGE32.md).
  This does not generalize price exits, order interactions, Bar Magnifier,
  intrabar semantics or symbol-specific margin. Original strategy sources
  and ledger schema remain unchanged.
- [Flutter worker transport](../runtime_probe/REPLAY_FLUTTER_STAGE32.md):
  one fewer large replay-buffer copy at the caller and deterministic buffer
  release while awaiting cancellable decode; no blanket memory reduction or
  smoothness claim. Linux C/CPython/Dart smoke and timed synthetic pipe data
  belong to separate evidence categories. The actual device/app test,
  with frame timings, touch-to-present, lifecycle, cancellation, and power
  envelope, requires a separately approved test APK; no APK produced.
- Market data: a lab-only per-symbol Binance queue-overflow fence bounds a
  single same-wire recovery while a healthy peer stays subscribed. Six
  injected backpressure recoveries are not natural outages. Official route
  accepted 408 diffs with no stale-price/sequence violation, but a planned
  interruption with failed setup and retries took approximately 82 s. No
  actual overflow or natural disconnect occurred. Eight of 12 REST proxy
  CONNECT requests saw no reply; that is not proof of a provider fault or
  of sub-five-second recovery. cTrader remains read-only when authorized.
- Forever: no deletion, new resource policy or historical-state compaction
  claim based on RSS alone. Storage representation does not alter the
  number of strategically reachable cells. A process-isolation design is
  not permission to run heavier workloads on the phone.
- Release: do not issue a Termux retest or new APK based on host results.
  Existing original ARM64 receipts and packaging are unchanged. Android
  native Replay, Android Flutter, mobile motion, complete TradingView visual
  and Pine numerical confirmations, and approved live recovery remain
  separate gates.

## Plot, rulers and gesture witness

The existing private native inputs (four original PNGs; 61 displayed
historical OHLC candles) were used without synthesizing missing TradingView
data. In real Linux Flutter at 977×942 and DPR 1, the isolated calendar grid
aligned 66/66 expected price lines and 37/37 time lines within one pixel.
The central region's RGB mean absolute error in the four captures was
1.6172→1.3941, 1.9485→1.7456, 1.8685→1.6439, and 2.3095→2.1033.
The test includes the rendered rulers and reports excluded annotations/
volume/legend separately, rather than claiming full viewport RGB parity.

A real host Flutter recognizer replay panned 3.724 bars while preserving
price scale and spacing; pinch zoom kept the anchor within 2.22e-15 bars.
Near-vertical action kept spacing unchanged. The crosshair changed 3,422
plot pixels and no ruler pixels. These injected Linux events establish
behavior, not mobile frame rate or touch latency. Native volume precision,
annotations/indicator legend, full chart text, drawing controls, inertia,
multiple DPRs, and Android are not certified. Off by default.

## Terminal host validation

The full build ABBA used one frozen tree, one CPU affinity, the same pins,
ordinary output and four sequential independent stores. A used the prior C
encoder on Python's intermediate graph; B captured directly to the native
wire.

| Build | A1 | B1 | B2 | A2 |
| --- | ---: | ---: | ---: | ---: |
| Wall (s) | 262.861 | 103.264 | 100.980 | 245.780 |
| CPU (s) | 262.637 | 103.221 | 100.881 | 245.557 |
| Capture wall (s) | 147.365 | 14.592 | 14.619 | 139.185 |
| Peak RSS (KiB) | 102,832 | 84,772 | 84,752 | 102,960 |

Wall median **254.320 → 102.122 s**, about 60% lower. Each run stored
61,753,566 bytes and independently matched all 638 authenticated tapes to
the Stage 31 raw-tape digest. Note that B capture already includes binary
encoding, which A counts under pack publication. A separate integrated
run built in 109.842 s and independently produced the same 638 raw tapes.
This clears the **Linux build** target; the faster lab path is not an
ARM64 or production default.

A separate ordinary-output Replay on the integrated route matched
**4,170/4,170** transitions and eight ordered fields per transition, with
638 checkpoints, 31,037 replayed bars and 3,602 regular C tape decodes and
native graph binds. All-move p50/p95/p99 **211.338/359.853/420.355 ms**;
indirect indexed p99 **430.362 ms**, max **608.038 ms**, and zero moves
at or above one second. Ordered output SHA-256
`23d83b6d5177c21683f0f86ddebc98326d80fe7a2185bd59f6053f480168f3ba`.
Compared with the archived Stage 30 witness, the four prior slow ordinals
were 271.180, 232.132, 321.400 and 231.999 ms, respectively; this
cross-stage comparison is not latency ABBA. The ARM64 goal remains open.

The guarded TA delta candidate stays separate. It avoids copying whole owned
numeric windows on an eligible bar transaction. Exact 6,000-bar Linux ABBA
median CPU 35.741→33.980 s; isolated execution CPU median 150.582→138.553 ms
over the 96 scoped A/B transitions. Neither result clears the <10 s cold
gate or qualifies Android. No runtime toggle was enabled in the integrated
run.

The isolated slotted-UDT trial retained the exact Forever 180 historical
and 157 archived events. The synthetic capacity witness measured 7.18%
less retained allocation at the same 185,017 cells / 53,502 references;
actual archived CPU did not materially improve. In the real diagnostic FVG
alone still held 100,017 cells at bar 7,275. No deletion, cap change, or
policy adoption. Linux frozen-witness checks retained AHV10 238 closes/461
fills and Fractal 78/78 events, 576/576 snapshots.

The code commit `d43e8e6fdc74a26b7d3abab03746b30d5f9ee6d7` passed
[Python CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48818844141)
and [Flutter range CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/48818844296).

The separate guarded TA delta prototype also completed a fresh-index
qualification. Its 638 authenticated tapes independently matched the same
ordered raw digest, using a newly built route with no provenance override.
All 4,170 moves and ordered fields matched: indirect indexed p99
359.790 ms, overall max 577.389 ms and zero ≥1 s. This was a separate
full execution on a different pinned host core, not timing ABBA against
the integrated 430.362 ms witness. The prototype stays opt-in/outside the
integrated default, and the short cold improvement remains above 10 s.
