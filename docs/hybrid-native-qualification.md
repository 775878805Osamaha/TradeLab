# Hybrid Native qualification: first integration batch

The Flutter application shell and chart remain the reference implementation.
This batch changes the navigation and research presentation, not trading,
strategy calculation, replay data, or broker authority. A renderer swap is not
enabled by this work.

| Candidate | Existing evidence | Admission gate |
| --- | --- | --- |
| Flutter CustomPainter | Production chart widget and existing Linux captured chart/gesture cases; Flutter scheduler timings are a separate opt-in pipeline signal. | Freeze a phone profile on the target model before comparing alternatives. CPU recording, raster, compositor presentation and pointer latency are separate metrics. |
| Kotlin Android View/Canvas | The repository contains a Kotlin app and Android integration code, not a parity-qualified replacement for the Flutter chart. | Run a same-device prototype behind a reversible flag only after checking coordinate/gesture and output equivalence. Account for platform-view embedding, text layout and data-copy overhead. |
| C++/GPU-backed renderer | No candidate qualified for the shared chart in this batch. Native execution and rendering are different concerns. | Require measured benefit over the Flutter baseline and any simpler Android alternative. Include buffer uploads, GPU/thermal behavior, accessibility and text parity; do not infer benefit from CPU-only timings. |

## Reproducible evidence

- The existing chart device trace exercises pan, pinch, overlays and crosshair.
  In a separately authorized device profile with
  `TRADELAB_PROFILE_CHART=true`, the chart painter emits
  `TradeLab.Chart.PrimaryPaint.record` for synchronous display-list recording.
  Application scheduler build/raster samples are not display FPS. No phone
  data was collected by adding this event.
- Compare on the same Samsung Android 13 ARM64 device, orientation, theme,
  accessibility settings, refresh rate, thermal/battery state, symbol,
  same immutable candle/indicator inputs and same gesture script. Keep
  diagnostics enabled equally across candidates. Report cold/warm separately
  and label every offline fixture. Use repeated matched runs and include tails,
  dropped frames, input-to-presentation delay, peak memory and thermal behavior.
- The existing Linux visual workflow produces app-widget PNGs, not Android or
  reference-app parity results. New shell captures keep the previous Arabic
  capture names and add English captures. Capture locale/brightness/source
  with any comparison, and do not treat a changed navigation layout as a
  performance gain.
- Keep Replay state/transition witnesses, original backtest checks, secure
  storage, broker boundaries and existing transport/resource limits unchanged.
  The candidate cannot become default unless the same-device evidence and
  numerical/interaction regression gates pass with rollback intact.

The Android profile harness uses the typed `chart-gesture-v2` offline
workload. Compare only captures with matching fixture SHA-256, declared
interval and rows, scenario, logical chart size and pixel ratio. Android
profile mode is required but is not by itself physical-device evidence.
Flutter build, raster and total span tails remain distinct; the legacy
`latency_p95_us` field is Flutter total span, not pointer-to-presentation.

Match the gesture script version, requested cadence, step count and actual
touch-surface rectangle per scenario. A matched main-chart viewport does not
prove a matched indicator pane or resize handle. Requested cadence is not
measured input latency or display refresh.
