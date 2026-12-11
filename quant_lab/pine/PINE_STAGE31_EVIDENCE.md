# Stage 31: implementation and qualification

Base: `b362811bb4d6943bf590fd2ab562d7d7be783ba7`. No APK, main merge, production
chart activation, data-source replacement, resource limit or risk change.

## Build and Replay
The isolated Replay build CLI now offers `--native-encode` (binary layouts
only) and `--profile-pack`. The C writer accepts the established, bounded
in-memory data graph and encodes the same TLRBN002 token/number/string lanes;
the existing delta, authentication, atomic pack publication and restore path
remain responsible for disk safety. It is not loaded by default. It retains the
GIL when calling the Python object API; host RSS is not bounded by wire bytes.
Unit coverage
checks exact bytes including signed zero, UTF-8 surrogatepass, shared graph
tokens, signed integer bounds, layout depth, limit and cooperative cancellation.

An instrumented full Python build measured 638 anchors and 61,753,566 bytes
without eviction, with 238 closes/461 fills. Of 101.21 s attributed to the
pack-publish stage, binary encoding took 83.47 s, compression 9.39 s, delta
matching 6.23 s and atomic publication itself 0.52 s on this host. Graph
capture separately took 136.99 s. This does not support weakening fsync or
batching publication to address the main cost. Native candidate measurements
and exact independently authenticated canonical byte comparisons are a separate
qualification step. On 28 actual authenticated anchor graphs (112 paired
A/C/C/A samples), median encode thread CPU per arm was
126.372 / 7.207 / 6.891 / 124.983 ms, all bytes exact. An independently
built native index had 638/638 canonical tapes equal to the Python baseline,
with ordered SHA-256
`3a4925be85a47f1df56bab0c741e58cb822908a61679b57f04619f8851ad75c6`
(cursor, canonical size and payload hash); no bytes were changed by auditing.
It kept 638 anchors and 61,753,566 disk bytes. Its build wall/CPU was 293.823 /
265.607 s versus a separate 365.838 / 334.402 s integrated Python run, not
controlled whole-build ABBA. Encoding in these two complete builds was
14.719 vs 95.647 s wall. Do not promote Stage 30 silent output. No Android
performance claim; Stage 29 physical arbitrary-indexed p99 remains 557.047 ms.

## TradingView and strategy
The original four Stage 30 PNGs calibrate across the two native themes and
zooms. A TradingView Data Window witness captured the 61 historical displayed
5-minute BINANCE:BTCUSDT rows in order, with UTC date/time checked on each
hover, without subscribing or using an exchange feed as a reference. The
chart displayed indicative data and the volume column is display-rounded;
the witness is not raw Pine Logs, complete OHLCV, nor device motion parity.
Pine Editor accepted an unsaved public probe, but *Add to chart* required
sign-in. No new native execution result exists for either trailing pair or
percentage exit. Exact source/witness rows and protected acceptance inputs
are not included in Git. Actual Linux headless Flutter Skia PNGs aligned
33/61 visible candles at the two zooms in both themes. Snapped widths reduced
the max width error from 5 to 1 px and 2 to 1 px. An additional off-by-default
lower-wick candidate reduced the snapped Zoom B max wick error from 2 to
1 px with no other measured geometry changes; the previous two render modes
remain byte-identical. This is not complete chart or device certification.
See [pixel QA](../../flutter_app/tool/PINE_PIXEL_QA.md).

`strategy.exit(qty_percent=...)` works in the historical named single-entry
simulation scope, with original size retained through partial fills and
explicit qty taking precedence. [Scope and replay tests](PINE_BROKER_PERCENT_EXIT_STAGE31.md).

## Flutter, Forever and feed
- [Isolated Replay transport](../runtime_probe/REPLAY_FLUTTER_STAGE31.md):
  cancellable off-thread UTF-8/JSON decode plus frame sealing; stale-request
  fences and worker retirement. Host tests are not Android Flutter or FPS
  evidence. No memory improvement claimed.
- Forever: nothing changes the 100,000-cell application limit or authorizes
  deletion of reachable/live state. FVG retains required historical access.
  Experimental journal and diagnostic runs are kept separate from app admission.
- Binance: one-ticket fast reconnect is experimental, gated to confirmed
  previously publishing wire close/reset. Controlled injected outage evidence
  is distinct from official network results: 30.011–37.786 s in the candidate,
  with zero stale/sequence violations. No natural outage exercised the flag;
  no live speedup or <5 s claim. cTrader needs authorized read-only access.
