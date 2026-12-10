# Stage 22: clean visual and paired Android evidence

This tooling is offline, uses no production renderer or provider settings, and
creates no APK. A passing fixture test is not native visual or motion parity.

## Clean native charcoal/light captures

In a temporary matching chart layout, open `BINANCE:BTCUSDT` on 5 minutes,
UTC, standard filled candles. Hide all indicators and drawings, order marks,
extra panels, toolbar overlays and the crosshair. Keep closed bars only.
Record symbol, native theme, time/price scale alignment, full native plot and
axis dimensions, measured physical candle spacing, DPR and price precision.
Capture the same time range at each zoom on both renderers; use separate
manifests for light/dark and each zoom. Use TradingView's
[chart snapshot controls](https://www.tradingview.com/support/solutions/43000482537-how-to-share-a-snapshot/)
and retain the exact bytes if the official download is PNG. A JPEG converted to
PNG is ineligible. The image alone does not prove accurate attestation: also
record the native visible range and OHLCV export outside the repo.

`flutter_app/tool/candle_raster_triplet.py` consumes a private JSON manifest
and writes five PNGs and a JSON receipt. Run with Pillow, outside the Flutter app:

```bash
python flutter_app/tool/candle_raster_triplet.py private/comparison.json private/diff
```

The manifest pins a `reference`, `before`, and `after` descriptor. The
descriptor uses the existing `pine_pixel_compare` fields `file`, `sha256`,
`crop`, and `calibration` and adds `method` (`TradingView original PNG` /
`TradeLab isolated PNG`), `overlays_hidden: true`, `crosshair_hidden: true`,
`up`, `down` (sampled exact RGB color cores), and an optional `occlusions`
list. A source hash distinguishes a real upstream file from the two local
renders, but declared provenance is not authentication. Archive the original
full-size source images separately, as output highlights use integer crops.

The remaining keys are explicit integer-edged `regions` (`plot`,
`price_axis`, `time_axis`); `bar_spacing_px`; `price_precision`; a
`time_alignment_sha256` referencing independently recorded time-axis alignment;
`sealed_rows` (private relative JSON path for exact visible normalized OHLCV)
and ordered `slots` as `[left_x, right_x, "up"|"down"]` for each row. The
calibration hash binds exact canonical rows with timestamp boundaries and
directions. Rows are `[open_ms, close_ms, open, high, low, close, volume]`;
normalize prices/volumes as decimal strings. Slot fences use the time ruler
only; image data supplies all measured candle vertical/body/wick geometry.

Analyze coverage and region/metric results separately. Dimensions smaller than
the raster core or occluded footprints are not imputed; a silhouette is not a
body measurement. The report deliberately does not certify anti-aliasing
equivalence, crosshair/font interactions, overlay lifecycle, motion or full
TradingView visual parity.

### Endpoint sensitivity diagnostics

For a separable, one-physical-pixel wick, the v2 receipt tests the adjacent
pixel against an RGB mixture of the exact endpoint color and the locally
uniform background. It omits ambiguous cases and labels non-uniform
backgrounds, declared occlusions and incompatible colors. The mixture is a
color consistency check, not inferred renderer alpha or an alternate geometry
endpoint. All regional and exact-core geometry deltas remain independent of it.
A fully compressed or misclassified image cannot be certified by this check.

## Paired hardware motion

Follow `ANDROID_MOTION_STAGE19.md` for device and scenario controls. Use the
same authorized local device, refresh mode, dimensions, workload, exact
movement path and timings; alternate reference/candidate runs across warm/cold
conditions. Run baseline gestures with no overlays before adding indicators,
AHV10 execution, Replay indexing/seeking and live update workloads. Use
separate runs for symbol/timeframe switches, time and price-axis drags,
vertical/horizontal movement, pinch, long press, double tap, crosshair and
drawing interaction. Reject runs with loss or wrong package/surface.

Use `android_motion_22.pbtxt` in place of the earlier capture config for
scheduler data and process/thread names. Select only the observed chart process
and UI/raster identities, verified against capture track names and engine
roles. Do not assume a Flutter or Chromium thread name denotes the chart.
Choose the same nanosecond bounds used in the pinned FrameTimeline receipt.

```bash
PYTHONPATH=quant_lab python -m runtime_probe.android_motion_threads \
  --trace-processor /path/to/official/trace_processor_shell \
  --trace private/capture.pftrace --settings private/threads.json \
  --new-output private/scheduler-result
```

The JSON settings object has an unchanged `frame_capture` (used by
`android_frame_timeline`) and `roles` containing `ui` and `raster`, each
`{"tid": <exact Linux TID>, "name": "<exact name from trace>"}`. Use a
[Perfetto trace processor with scheduler support](https://perfetto.dev/docs/data-sources/cpu-scheduling).
The tool sums exact scheduling slices intersecting the gesture window,
reporting CPU milliseconds and percent of one core. It rejects duplicate
thread/process instances, ambiguous names, loss and overlapping slices;
missing slices give an unavailable metric rather than zero. It cannot
attribute touch-to-present without verified input-to-compositor linkage.
Keep raw traces and capture identifiers on the authorized device/computer;
export only aggregate measurements under the owner's data rules.
