# Stage 31: implementation and qualification

Base: `b362811bb4d6943bf590fd2ab562d7d7be783ba7`. No APK, main merge, production
chart activation, data-source replacement, resource limit or risk change.

## Build and Replay
The isolated Replay build CLI now offers `--native-encode` (binary layouts
only) and `--profile-pack`. The C writer accepts the established, bounded
in-memory data graph and encodes the same TLRBN002 token/number/string lanes;
the existing delta, authentication, atomic pack publication and restore path
remain responsible for disk safety. It is not loaded by default. Unit coverage
checks exact bytes including signed zero, UTF-8 surrogatepass, shared graph
tokens, signed integer bounds, layout depth, limit and cooperative cancellation.

An instrumented full Python build measured 638 anchors and 61,753,566 bytes
without eviction, with 238 closes/461 fills. Of 101.21 s attributed to the
pack-publish stage, binary encoding took 83.47 s, compression 9.39 s, delta
matching 6.23 s and atomic publication itself 0.52 s on this host. Graph
capture separately took 136.99 s. This does not support weakening fsync or
batching publication to address the main cost. Native candidate measurements
and exact independently authenticated canonical byte comparisons are a separate
qualification step. Do not promote Stage 30 silent output. No Android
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
are not included in Git. See [pixel QA](../../flutter_app/tool/PINE_PIXEL_QA.md).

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
