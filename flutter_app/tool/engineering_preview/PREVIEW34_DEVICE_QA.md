# Engineering Preview 34 — physical Android acceptance

**Status:** Test procedure and Android metrics collector implemented; do not
generate, install, or distribute a new APK for the device run without a new
approval. No Stage 34 handset measurements are implied by host tests. A
Stage 33 report is the independent baseline, not evidence about this change.

## What each number means

| Metric | Available signal | Do not substitute |
|---|---|---|
| Flutter engine cadence | Flutter `FrameTiming` count / explicit collection window | display refresh or presented frames |
| Android app-window timing | `Window.OnFrameMetricsAvailableListener`; app-window `TOTAL_DURATION` distribution, known deadlines, sample/callback-window counts | Flutter chart surface presentation |
| Callback reports missed | `dropCountSinceLastInvocation` on the Android metrics listener | dropped displayed frames |
| Android thermal state | `PowerManager.currentThermalStatus` at start and stop (API 29+), ordinal severity | temperature or peak thermal state |
| Main-process RSS | Dart `ProcessInfo.currentRss`, sampled peak | process PSS, memory attributable to a worker, or memory outside the process |
| Worker RSS | unavailable for in-process Python/FFI on this path | whole app RSS or isolated stack estimates |
| Display FPS, dropped-presented frames | pending an independent presentation trace for the chart surface | engine callback cadence, Window metrics, refresh rate or inferred gaps |
| Touch-to-present | pending input-to-changed-frame correlation and a presentation trace or optical capture | an input event, `INPUT_HANDLING_DURATION`, touch-to-build, or next-vsync delay |

The Android receipt window starts and stops with the native listener, which is
not assumed simultaneous with Flutter’s measurement window. Hardware
acceleration and focus are required to start. The listener is not active unless
the user opts in from diagnostics. Samples are per-session, bounded to 16,000
and interpreted only as the callback subset. Missing callbacks near stop,
non-rendering time, declined platform capability, irregular refresh and
first-draw filtering are not proof of zero drops. Report loss, invalid duration
and truncation are represented explicitly. Deadline exceedance is available
only for callbacks with a positive platform deadline, not inferred from refresh
configuration. The capture includes no raw input, chart data, paths, tokens,
timestamps identifying individual frames, or upload to a network service.

See [Android Window callback](https://developer.android.com/reference/android/view/Window.OnFrameMetricsAvailableListener),
[FrameMetrics](https://developer.android.com/reference/android/view/FrameMetrics),
[thermal status](https://developer.android.com/reference/android/os/PowerManager#getCurrentThermalStatus()),
and [Perfetto FrameTimeline](https://perfetto.dev/docs/data-sources/frametimeline).
Notably, Perfetto’s documentation warns about SurfaceView coverage. Before
claiming display FPS or jank, identify the exact Flutter chart layer and confirm
valid compositor evidence for it; do not use an enclosing Activity’s layer.
If this chart surface is unsupported or the trace cannot correlate a presented
buffer, explicitly leave FPS/dropped frames unknown. A separate high-speed
optical capture with a narrow chart-only viewport can test response from visible
touch to visible chart motion, subject to camera resolution and refresh, or a
system trace can do so only with trustworthy touch-to-frame linkage.

## Android journey (after owner approves the isolated build)

1. Install only the isolated preview package beside the existing production
   app. Verify the built commit, digest, Android API and ABI. Start cold on the
   Samsung device. Do not place a real order or use an unapproved OAuth path.
2. Open the BTCUSDT chart with confirmed Binance historical bars. Measure
   viewport area and safe insets, rotate if supported, switch light/dark, pan,
   pinch, and move the crosshair; check edge candles and OHLC separation.
3. Open the Pine editor from the chart, create a named script with an automatic
   local ID, enter a v6 EMA with an explicit color, save and apply it. Check the
   rendered curve and reopen the editor. Inject one deliberate syntax error in
   a scratch script; verify a useful line/column, then cancel the edit.
4. Enter Replay from the same chart with the exact accepted market scope. Seek
   forward and backward, exit Replay, and confirm no future-window values
   appear. Test offline and repeated enter/exit as distinct cases. Exercise cache
   invalidation on symbol/timeframe switch; do not edit production or accounts.
5. In the local strategy catalog, verify unavailable private presets are
   disabled with a reason, without exposing source, IDs, payload keys or hashes.
   Test only local data verified by its existing safe import route.
6. Open Advanced Diagnostics and record fixed-duration active interactions
   separately (idle, pan, pinch, crosshair, Replay seek). Keep device brightness,
   refresh setting, charging state and power/thermal conditions comparable;
   repeat at least three sessions and note screen changes and sample loss.
   Export only the bounded diagnostic JSON. Never forward raw device traces,
   screen recordings, private strategies, account credentials or chart fixtures
   unless that disclosure has been separately authorized.
7. The prepared `integration_test/preview34_native_diagnostics_test.dart`
   exercises the real isolated Activity's Android channel, thermal fields, two
   sessions and an old-token cancellation on Android profile. This test does
   not claim display, dropped-frame, input or full-flow acceptance. The manual
   chart/edit/Replay sequence above still needs to be verified on the approved
   physical-device build.

The separate `integration_test/preview34_chart_journey_test.dart` target
requires `TRADELAB_PREVIEW34_PHYSICAL_QA=true` as a Dart define and a profile
build on the device. Use the generated isolated Android host and verified
runtime, with a fresh scratch workspace and the approved real Binance network.
It exercises the real app root, the fullscreen viewport, programmatic gestures,
the editor, native Pine v6 EMA, and native Replay backward/forward/exit. It
fails rather than silently substituting historical bars if real network data is
unavailable. Neither test is auto-run by CI. No production data may be used
as the scratch workspace. No such test was executed here.

For comparison, the owner’s Stage 33 Samsung Android 13 ARM64 session reported
195 Flutter engine frames in 4.639 s (~42.04 engine frames/s), total-span p99
7.858 ms, max 9.755 ms, and main-process sampled RSS 222.09 MiB. Neither the
engine cadence nor the app main-process memory reports actual display FPS,
touch latency or standalone Python memory.

### Scoped resources and finger-arrival receipt

For the separately approved device build, use the advanced diagnostics panel
only during the stated workload; finish the recording and copy the local JSON.
Test with the chart in focus and repeat after temporarily taking focus away.
Focus loss freezes the Android window, memory, thermal and input receipts;
a later stop exports the frozen data, not an expanded window. The Flutter
engine timing window is separate. Do not upload a trace, input stream, or PID.

- `android_main_process_pss` samples the preview process's
  [Android PSS](https://developer.android.com/reference/android/os/Debug#getPss())
  on a different thread from frame callbacks. Nominal interval 2 seconds,
  capped at 63 attempts. The largest sample is not a continuous peak, not RSS,
  and not an estimate of an independent worker. PSS collection itself consumes
  resources; keep the same diagnostic settings on both sides of a comparison.
- The thermal histogram contains operating-system
  [thermal status](https://developer.android.com/reference/android/os/PowerManager#getCurrentThermalStatus())
  codes, not degrees or real-time peaks. Unsupported/failed samples are absent.
- `android_touch_arrival` measures **finger-down event time to Activity
  dispatch** using Android uptime milliseconds. Pointer positions, event
  timestamps and IDs are discarded. It excludes subsequent Flutter work and
  compositor/display presentation. No p95 with fewer than 20 events and no
  p99 with fewer than 100; invalid clocks or a 2,048-sample cap make those
  aggregate latencies unavailable. Successful input arrival is not evidence
  of chart response, pan/zoom parity, or touch-to-present.
- Verify worker RSS from its own authenticated worker process, not the UI
  process. Display FPS, presented/dropped frames and touch-to-present still
  require attributable compositor/presentation or synchronized external
  evidence. Neither Flutter engine timing nor FrameMetrics is that evidence.

### Isolated Replay worker PSS and close

Within the synthetic Full Replay pane, open worker tools and press **Sample
worker PSS once** after a session opens. This is current-worker-only, measured
off the main thread. A successful manual sample reports KiB and either
`debugPss` (Android Debug PSS) or `memoryInfo` (Android Debug.MemoryInfo total
PSS, only when the direct call does not return a valid sample). Both APIs
measure the calling worker. Another tap during the cooldown is `rateLimited`,
not a zero sample; transport expiry is `timeout`, and failure does not
produce a substitute value. Historical manual PSS at release is not a
measurement of freed memory.

Check the explicit release receipt separately with an idle worker and while
index preparation is in progress. A confirmed close waits for the bound
generation's Binder death (or observed dead Binder); a still-live transport
at the deadline is quarantined, not reported as released. Successful close
does not turn a suppressed in-flight result into proof of operation-level
cancellation. No device claim is made without evidence from that device.
