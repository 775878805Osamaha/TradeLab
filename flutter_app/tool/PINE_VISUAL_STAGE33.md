# Stage 33 isolated chart chrome, volume, and navigation

This is a separately enabled witness. Existing route, quote sources, drawing
policy, scaling limits, and production chart defaults are untouched. The
same price/time transforms serve candles, displayed-volume bars, rulers,
price marker, crosshair labels and trend anchors. The supplied volume vector
is copied once, must be finite and nonnegative, and must exactly match the
revealed prefix; missing/malformed values hide the layer. Volume is a
visible-range-normalized overlay; it neither supplies nor estimates raw-size
trade data.

## Reproduce with the owner-provided evidence

Use `pine_full_viewport_stage33.dart` with the Stage 32 Linux Flutter engine
procedure in `PINE_PIXEL_QA.md`. Run it once at 1× and again in a fresh
output directory with `TL_VIEWPORT_DPR=2`. To exercise a different local screen,
repeat with `TL_VIEWPORT_SIZE=compact TL_VIEWPORT_DPR=2` at 393×760 logical
pixels. Provide the original calibrated
manifest and exact displayed-Data-Window CSV in both runs; supply the four
original PNGs and unmodified calibration manifests for diffing. The original
data manifest is private, not a repo fixture. Then run:

```sh
python tool/viewport_native_diff_stage33.py "$VIEWPORT_DPR1" "$VIEWPORT_DPR2" \
  --compact "$VIEWPORT_COMPACT"
flutter test test/pine_viewport_chrome_stage33_test.dart \
  test/pine_viewport_gesture_pane_test.dart \
  test/pine_calendar_grid_stage32_test.dart
```

The comparison includes all original pixels; the reported regions overlap
intentionally and must not be added to produce a purported accuracy rate.
The native PNG legend shows the latest quote when the capture was taken.
The witness shows only the last candle in the verified historical prefix;
it does not impersonate the later quote, publish a live price, or replicate
native attribution. Displayed volume has decimal rounding. The two chart
panes in the 1× paired capture use the same source, viewport, series, price
scale and original candle renderer. Higher density output is a **local
layout/raster witness only**, not a resized comparison with the native image.
The trend proof selects a segment, drags a timestamp/price endpoint without
changing the viewport, and deletes via the actual isolated toolbar. The
horizontal-friction witness is opt-in and starts only for a genuine
horizontal one-finger release, never after multi-touch, ruler drag, cancelled
contact or endpoint edit. A new touch cancels inertia.

## Android acceptance, not run

A separately approved Flutter profile test build with a different app ID,
owner-local fixtures, isolated chart, Replay/strategy worker enabled, no APK
installed alongside production without approval, and no real trading is
needed. On the same Samsung device, hold display rate/DPR, theme, viewport,
instrument/timeframe and data window constant and use frames from original
TradingView on that device. Measure pan, pinch with moving centroid, nearly
vertical two-finger motion, price/time ruler scale, long-press/crosshair,
fling/interruption, drawing selection/endpoint/deletion, and symbol/timeframe
switch while a large study or Replay is running; repeat on small and large
histories with comparable overlays. Record Flutter UI/raster frame durations
and FrameTimeline/physical touch-to-present separately; no 60FPS or latency
claim from Linux input injection. Report vsync rate and p50/p95/p99,
dropped/janky frames, RSS, and thermal/load conditions for every run.
