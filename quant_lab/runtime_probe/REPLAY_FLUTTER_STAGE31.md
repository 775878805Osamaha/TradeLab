# Isolated Flutter Replay worker: decoder ownership and device gate

The work applies to the opt-in Replay process and playback controller. It does
not change the production chart, application defaults, data sources, engine
semantics, authenticated checkpoint formats, wire limits, or risk controls.

## Ownership

- The existing bounded, ordered stdout protocol still validates the outer
  envelope and its generation on the owner isolate, before publishing a frame.
- Large UTF-8/JSON frames enter one explicitly owned decode isolate via
  transferable bytes. A large causal seek validates its cursor and visible
  length and seals the fresh decoded JSON tree in place. Only recursively
  read-only payloads are returned to playback; existing caller-owned, small
  messages still use the copying validation path.
- Timeout, malformed decode, or disposal fences the generation and terminates
  the process and the decoder (including cancellation before spawn completes).
  A replacement lane waits for both exits. The latest pending scrub wins; a
  symbol or timeframe switch cannot publish the last worker's result. A market
  change with no owned worker does not grow the retirement future chain.
- The two-second process-kill escalation and five-second teardown deadline
  remain unchanged. No global GC changes, weakened verification, new network
  access, or output from unopened future bars.

## Reproduction on Linux

Dart parser/lifecycle tests are in `flutter_app/test/pine_replay_decode_stage31_test.dart`.
They need no emulator. The explicit child-transport cases also need
`TRADELAB_PINE_TEST_PYTHON` to point to an absolute local Python path.

A real host path (C ABI, embedded CPython and Dart FFI, without Flutter UI)
can be checked from `quant_lab`:

```sh
TRADELAB_DART="$(command -v dart)" TRADELAB_DART_TEST="$(command -v dart)" \
python -m unittest runtime_probe.test_stage16_app_workspace \
  runtime_probe.test_stage14_app_ffi runtime_probe.test_replay_worker -v
```

The repository's Flutter CI runs separate widget journey and lifecycle gates.
The Linux process/isolate tests do not measure Android rendering or hand
gestures, and Termux Replay does not load Flutter.

## Bounded IPC fixture, Linux only

Standalone Dart receiving a fixed synthetic 90,000-row UTF-8 response over a
real Python subprocess pipe was measured on one logical CPU (ABBA, 7 timed
seeks per arm after 2 warm-ups). The normalized result is 3,780,021 bytes,
with identical SHA-256
`fb23486ef69683a238364ba9a5508377799b5e6c8ade7b273e6df0e960acfa76`.

| Pooled per-seek median | Previous | Cancellable prepared frame |
| --- | ---: | ---: |
| Wall time | 759.93 ms | 670.13 ms |
| Largest gap in 2 ms event-loop sampling | 251.58 ms | 81.05 ms |
| Dart current RSS after seek | 347.63 MiB | 365.14 MiB |
| Dart process high-water RSS as sampled after seek | 429.84 MiB | 469.64 MiB |

There is no memory improvement demonstrated by this stress fixture. Changing
tree placement and lifetime can affect Dart high-water heap behavior. These
are synthetic transport/event-loop figures, not display frame deadlines,
Gesture/FPS evidence, a performance release certificate, or handset results.
The candidate remains isolated.

## Remaining physical Android gate

No APK is authorized or needed for the existing Termux acceptance. It does not
exercise this Flutter code. A separate profile-capable, explicitly approved
isolated app build and an authorized ARM64 device/session are required for the
following experiment. Leave the installed production app and its data alone.

1. Open the isolated Pine editor with a non-private feed, run an indicator and
   a paper strategy, and start Replay. Use the real packaged C/CPython bridge and
   the process launcher rather than an in-memory worker substitute.
2. Trace a run long enough for a large frame, start a different symbol/frame
   while decoding, enqueue rapid scrubs, then explicitly cancel. Confirm no
   frame from the retired context becomes visible, the decoder and child both
   exit, and a fresh same-context/native seek succeeds. Repeat with a torn worker
   reply and forced crash, confirming ownership cleanup and recovery.
3. Record Android FrameTimeline/Perfetto and Flutter UI/raster timeline in
   the same trace. Save peak RSS, encoder/decoder spans, actor generations, FFI
   errors, seek/cancel latency, frame-time percentiles and refresh rate. Report
   Linux synthetic event-loop gaps separately from handset frame times. Repeat
   controls for light/dark and held/rapid gestures; use authorized original
   TradingView reference inputs before claiming parity.
