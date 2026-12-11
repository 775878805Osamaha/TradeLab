# TradeLab 34: actual Android reference capture (no APK)

The target reference is installed native TradingView Android, not desktop
Chrome and not the Google Play promotional composite. A practical owner
reference takes 15–25 seconds: BTCUSDT from Binance, 5m, UTC, same chart
range, one horizontal pan, one pinch centered around an identifiable candle,
and one long press/crosshair movement. Save a still in light and dark with
stable scale. Do not include account screens, notifications, credentials,
script source or a private chart. Record Android app version, capture dimensions,
orientation, locale and display/font scaling if known. A screen recording
supports visible motion measurements only; no touch sensor timestamps assumed.

Android Developer Options → System Tracing can make a local System Trace on
Android 13, including a Quick Settings tile, without ADB, Root or a new APK.
See the [Android on-device procedure](https://developer.android.com/topic/performance/tracing/on-device).
Testing the installed apps now can give a TradingView/Preview 33 baseline,
not a physical Stage 34 reading. A raw system trace may include unrelated app
and process information; keep it local by default. Sharing raw trace requires
a separate informed choice. A limited receipt should contain coverage, device
refresh mode, verified frame statistics and the intended target package only.

Actual metrics gate: a unique intended surface/frame token associated to
each compositor present; deduplicate by display token. Record intervals with
missed, invalid or stale coverage separately. Do not infer display FPS from
scheduled Vsync or Flutter engine counters. Touch-to-present requires an input
event timestamp and a causal association to the first visibly responding
presented frame on a common clock; temporal-nearest matches are not sufficient.
The [Perfetto FrameTimeline docs](https://perfetto.dev/docs/data-sources/frametimeline)
explicitly exclude SurfaceView support; Flutter's default surface can thus
leave this method without reliable expected/actual coverage. Record
unavailable rather than substituting Window.FrameMetrics or extrapolating
a Linux test. Independently measured contact-to-pixel is possible with an
external high-frame-rate camera if one is available; no such device is assumed.

On a separately approved build, repeat the paired gestures with light/dark
references and small/large presets. Capture frame presentation, touch
response, thermal status, and worker/main memory as distinct fields.
Stage 34 has no authorized Android build or physical result at this point.

## Offline compositor measurement (receipt v2)

The analyzer now matches each non-dropped app frame's display token to exactly
one real SurfaceFlinger slice from the same trace; the compositor slice's end,
not the app slice's end, is the presentation timestamp. A missing, ambiguous,
non-presented or chronologically impossible match rejects the receipt. Two
valid app updates sharing one compositor frame count once. A frame presenting
at or after the end of the half-open window is reported separately and never
counted as displayed in the window, even when the app finished in time.
Durations between distinct presentations come from those compositor timestamps.

`charted_presentations_per_window_second` counts this exact chart-layer cohort
only, not screen refresh rate. A frame starting before the gesture window is
outside the cohort, even if it presents in the window. `dropped_surface_frames`
counts explicitly classified chart-surface drops, not missed display refreshes
or lost HWUI callbacks. The trace must cover the full gesture and the intended
chart layer: analyze locally, keep raw traces private, and treat missing
SurfaceView or touch-to-present causal coverage as unavailable. Older v1
receipts remain historical evidence for app timing, but must not be mixed with
v2 compositor comparisons.
