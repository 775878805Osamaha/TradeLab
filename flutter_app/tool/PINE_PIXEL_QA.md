# Pine overlay pixel evidence (opt-in)

This is a local visual regression gate, not TradingView visual certification.
There is no production chart or APK change.

## Local overlay witness

From `flutter_app` with the regular Flutter SDK:

```bash
TRADELAB_VISUAL_OUTPUT_DIR=/path/to/private/output \
  flutter test test/pine_visual_evidence_test.dart
```

The test renders the **actual** isolated overlay at 100×80 with pixel ratio 1,
both light and dark. It checks the projected width of a solid 4px line,
dash/gap placement, translucent box composition and an untouched background
point. Set the output variable only when PNG files are desired. These are
synthetic overlay fixtures without candlesticks or platform text;
they do not prove TradingView style, mobile rendering or gesture parity.

## Comparing captured screenshots

Run Pillow in an isolated QA environment (not an app dependency). Capture both
systems at an explicitly matched chart context. Record original PNG hashes and
integer crops before comparison; never resize, auto-align, or attribute a
difference to the engine unless identical data and viewport are demonstrated.
Keep private captures off GitHub.

```bash
python tool/pine_pixel_compare.py capture.json --mask private-diff.png --max-changed 0
```

`capture.json` has two keys `reference` and `candidate`. Each has:

- `origin`: `TradingView` or `TradeLab` for the reference; `TradeLab` for the candidate.
- `file`: input PNG path relative to the manifest; `sha256`: original PNG SHA-256.
- `crop`: `[left, top, right, bottom]` in source image pixels; right/bottom excluded.
- `calibration`: identical objects containing `symbol`, `timeframe`, `theme`, `timezone`,
  `price_min`, `price_max`, `price_scale`, `start_utc`, `end_utc`,
  `pane_width`, `pane_height`, `device_pixel_ratio`, `data_sha256`, and
  `configuration_sha256`.

A difference mask preserves exactly the integer crop geometry. The JSON
receipt retains both hashes, exact changed pixel count, count outside
tolerance, maximum RGBA channel delta, mean absolute channel error,
difference bounds, and SHA-256 of the mask's uncompressed bytes. A declared
native capture is distinguished from local regression, but the comparator
cannot authenticate capture provenance. Keep native style, chart gestures,
device FPS, and live session checks separate.

## Stage 17 chart-size calibration

This isolated Flutter witness uses the app's Hollow Candles renderer,
viewport, source-time grid and shared time ruler with the actual opt-in Pine
overlay. It composes its price ruler and grid outside the production route,
so the evidence does not describe the full production chart screen.

- Actual local Pine broker and indicator execution generate 48 public
  synthetic candles and their plots, drawings, simulated fill markers and
  equity observations. CI recreates the checked fixture and compares it
  byte-for-byte first.
- The test renders 760×480, ratio 1, UTC, 13-pixel candle spacing, 2 bars
  of end padding, linear price scale 100–145. It checks drawing geometry,
  marker candle anchors, visible SMA values, dash and gap colors and correct
  light/dark canvas colors. Two independently mounted frames per theme must
  have identical calibrated raw RGBA output.
- CI publishes both actual PNGs, both capture descriptors, fixture and
  SHA-256 receipts. To reproduce without Android or an APK:

```bash
cd flutter_app
out="$(mktemp -d)"
PYTHONPATH=../quant_lab python -m runtime_probe.stage17_chart_witness > "$out/witness-input.json"
cmp test/fixtures/pine_stage17_chart_witness.json "$out/witness-input.json"
TRADELAB_CHART_WITNESS_DIR="$out" flutter test test/pine_full_chart_witness_test.dart
(cd "$out" && sha256sum *.json *.png > SHA256SUMS)
```

The numeric and visual witness is synthetic. It proves neither cross-provider
pixel parity, production-chart behavior, platform font equivalence nor
physical-device gesture latency. A native screenshot on different candles,
different symbol, or different viewport is not a comparison candidate.

## Stage 18 font and fail-closed inputs

The full chart witness loads the bundled OFL Latin UI test font into the test
isolate. It asserts that narrow and wide glyphs measure differently for both
its test-only family and the ruler alias. The renderer default, app font
manifest and production chart are unchanged. The capture receipts include
the font checksum and projected geometry anchor map.

A screenshot with the wrong viewport, source hash, execution trace timestamp,
time zone, scale, time window, theme, DPR or color metadata must not be ranked
as a matching capture. The impact of image differences is reported separately
from exact labelled geometry. To enable the geometry gate, supply an
`anchors` object in **both** descriptors, keyed by stable anchor ID and with
`{"kind": "wick", "x": 10.0, "y": 5.5}` entries in cropped-image coordinates.
The CLI rejects missing, extra, off-crop or relabelled anchors. For example:

```bash
python tool/pine_pixel_compare.py capture.json --max-changed 0 \
  --max-geometry-error 0.25 --mask overlay-difference.png
```

Geometry is only as authoritative as the source of its points; the tool
doesn't infer positions from different candles or authenticate TradingView
provenance. Pixel data are not recolored, aligned, resized, or silently
treated as equal across mismatched color metadata.

## Private native viewport recorder

TradingView viewport probes can use the official **Pine Logs → Settings →
Download logs** in an authorized temporary tab. Capture an unchanged
historical viewport across the screenshot (same Pine visible left/right
timestamps, symbol, resolution and tick; UTC ruler). Raw vendor data and
screenshots must stay in a private fixture directory **outside this repo**
and must never be uploaded to CI. With the supplied probe, diagnostics
collect timestamps and precision-preserving decimal OHLCV, not broker
data or user configuration.

Run the verifier locally with Pillow and the three original files
`native-capture.json`, `native-viewport-logs.csv`, and
`native-viewport-full.private.jpg` in that directory:

```bash
python tool/native_chart_viewport.py /private/native-capture /private/calibrated
TRADELAB_PRIVATE_CANDLE_WITNESS=/private/calibrated/private-candidate-render-input.json \
TRADELAB_PRIVATE_CANDIDATE_OUTPUT=/private/calibrated/tradelab-local.png \
  flutter test test/pine_native_chart_candidate_test.dart
```

The native receipt fields are `full_jpeg_sha256`, `log_sha256`,
`utc_control`, `before_meta`, `after_meta`, and integer `clip` with
`x/y/width/height`. The before/after fields are literal
`OMXV18META|symbol|minutes|first_visible_open|last_visible_open|tick`
observations. The CSV is the untouched `Date,Message` download for
`OMXV18|sealed|open_ms|close_ms|open|high|low|close|volume`. Reject
incomplete windows, missing or duplicate bars, foreign viewport rows,
unsealed bars, unaligned prices, and out-of-crop images.

The candidate test is skipped by default and consumes precisely the same
sealed OHLCV at the same image size. Its local viewport uses a separate
price-axis fit with the existing chart renderer, **not** approximated
TradingView bounds. A retained JPEG viewport and JSON cannot establish
an exact native price transform or lossless RGB pixels. Do not run the
exact pixel-parity gate on this pair as if those facts were known.

## Stage 19 ruler calibration on the same sealed candles (local only)

The older archived reference can be used to calibrate a **linear geometry
diagnostic**, but is still ineligible for cross-renderer pixel equality. This
reuses the original private PNG re-encoding of the JPEG crop (byte and crop
provenance verified), plus the original sealed OHLCV—not a substitute feed.
Manually identify chart grid rows and columns using the visible price and UTC
ruler labels, independently of the candle endpoints. Prepare
`marks.private.json` with:

- `reference_sha256`: the exact `derived_png_sha256` from the calibrated
  viewport receipt.
- `plot_box`: the integer `[left, top, right, bottom]` plot bounds within the
  derived PNG (excludes axes and secondary chart panes).
- `price_marks`: at least three measured `[price, y_in_crop]` grid rows.
- `time_marks`: at least three measured `[bar_open_utc_ms, x_in_crop]` grid
  columns naming original chronological rows.

The tool verifies visible neutral grid support and constrains the independent
fits before projecting OHLC values into the original image. Blue and magenta
overlay dots show projected highs and lows, respectively. RGB-neighbor
diagnostics are *not* evidence of per-candle raster equality: tight spacing,
JPEG artifacts, hidden/overlapping pixels and native overlays can all affect
the search. This grid detector currently supports a light native reference.
The pure Dart check exercises the exact TradeLab viewport and price
mathematics, not a Flutter image comparison.

```sh
umask 077
python tool/native_chart_geometry.py /private/native-capture /private/calibrated \
  /private/marks.private.json /private/native-fit
dart tool/native_ruler_transform_probe.dart \
  /private/calibrated/private-candidate-render-input.json \
  /private/native-fit/native-ruler-fit.json
```

The opt-in Flutter test can produce separate diagnostic before/after captures
using identical candles and image dimensions: use the earlier command for the
baseline and then set `TRADELAB_PRIVATE_RULER_FIT=/private/native-fit/native-ruler-fit.json`
and a fresh `TRADELAB_PRIVATE_CANDIDATE_OUTPUT` file for the fitted candidate.
Set `TRADELAB_PRIVATE_CANDIDATE_THEME=dark` for a separate dark diagnostic
render; a light native reference does not verify dark parity. The fitted
candidate uses the actual candle renderer and two-decimal price axis for the
pinned 0.01-tick reference. Do not run the strict pixel comparator on this image
pair: the original chart contains native overlays, a different ruler/pane
layout and a lossy screenshot, and the exact scale remains unverified.
Neither the calibration nor the Flutter test enables or replaces the
production chart.

## Stage 20 same-feed Flutter images and independently measured raster geometry

The private Flutter test uses actual Skia output and asserts the presence of
both candle colors. Its isolated **filled** candle painter mirrors the
confirmed-candle body and wick rules; the shared renderer handles only the
non-default types and does not implement filled candles. The production
screen is untouched. Before/after use the same bodies, timestamps, colors,
font, dimensions and OHLCV. The before panel autoscales; after uses a ruler
fit and the symbol's two-decimal QA precision. No exact native calibration
or Flutter on Android is claimed.

Run the Stage 19 command once with no ruler-fit variable, then again with
the fit and a distinct output filename. A separate optional wick pixel
snap is an experimental control, not a suggested default. Original native
and same-feed local PNGs stay outside the repository and CI.

```sh
umask 077
python tool/archived_chart_raster_diagnostic.py /private/calibrated \
  /private/native-fit/native-ruler-fit.json /private/before.png \
  /private/after.png /private/raw-rgb-diagnostic
python tool/archived_candle_geometry_diagnostic.py /private/calibrated \
  /private/native-fit/native-ruler-fit.json /private/occlusions.json \
  /private/after.png /private/raster-geometry
```

The first command creates an RGB-difference image for one unresized integer
plot rectangle (includes overlays and JPEG compression). Never use this
artifact to certify a native reference. The second command measures each
renderer independently in non-overlapping per-candle slots. Supply
`occlusions.json` with `reference_sha256` (exact decoded crop),
`allow_plot` and `exclude`, the latter explicit image-space rectangles
drawn around native labels and crosshair before scoring. Clipped and
ambiguous points and near overlaps from same-color neighbors are excluded
and counted. Candle OHLC defines a bounded region for *identity*; geometry
within that fence is estimated from supported chromatic runs, not taken
from fitted endpoints. Thin candles may not have resolvably different body
and wick widths. Report missing geometry rather than interpolating it.
The native crop and locally rendered image are not equivalent full chart
screen captures, and no dark native or motion comparison is implied.

### Stage 21 paired thin-candle experiment

Run the private calibrated witness with
`TRADELAB_PRIVATE_COMPACT_THIN_CANDLES=1` to test an alternative for chart
slots narrower than three CSS pixels at the witness DPR of 1. It rasterizes
one integer-aligned column but preserves OHLC inputs and time/price
transforms. This is an opt-in QA experiment, **not** enabled in the
production screen. Do not set the snap-wick control simultaneously.

After extracting real raster traces for baseline and experiment under
an identical mask, bind them to the frozen prior measurement, original
native bytes and unchanged OHLCV:

```sh
python tool/archived_candle_geometry_ab.py /private/stage20-frozen.json \
  /private/revised-baseline.json /private/trial.json
```

This reports the common sample, all eligibility changes, widths and
endpoint errors separately. Review original pixels before changing an
exclusion; keep the prior report and explicitly retain exclusions and
the reason. Never use a better diagnostic width as native parity or as
justification to replace the production renderer. For a new true visual
gate use a verified lossless native reference, exact viewport/OHLCV-
matching runner, independently observable bodies and wicks, and a
separate dark native capture.

## Stage 31 lossless native grid and independent data gate

`native_visual_gate_stage31.py` checks the original PNG hash, dimensions,
integer plot bounds, and native grid-pixel support for each independently
labelled time/price mark. It fits the time positions relative to the first
five-minute candle and refuses labels shifted outside the declared viewport.
It currently accepts the captured TradingView standard BINANCE:BTCUSDT 5m UTC
light/dark palettes only. No resampling, screenshot blending, matching to
candle endpoints, DPI inference, or automatic score based on a candle feed.

A capture descriptor supplies `file`, `reference_sha256`, `image_size`,
`plot_box`, `symbol`, `timeframe` (string `"5"`), `timezone`, `theme`,
inclusive `start_open_ms` and `end_open_ms`, plus `price_marks` as pairs
of decimal price strings and image y and `time_marks` as pairs of integer
UTC candle-open ms and image x. In the Stage 30 native PNGs (977 × 942),
the two historical windows are:

- 2026-12-10 18:20–21:00 UTC inclusive, `1796926800000–1796936400000`, 33 slots.
- 2026-12-10 17:15–22:15 UTC inclusive, `1796922900000–1796940900000`, 61 slots.

An account permitted to run unsaved scripts on the original TradingView
can add a private log probe on the same symbol, timezone and chart type.
For example, this covers the larger window; select the narrower inclusive
bounds for its separate receipt:

```pine
//@version=6
indicator("TradeLab native visual witness", overlay=true)
int startOpen = 1796922900000
int lastOpen = 1796940900000
if barstate.isconfirmed and startOpen <= time and time <= lastOpen
    log.info("TL31|" + str.tostring(time) + "|" + str.tostring(open, format.mintick) + "|" + str.tostring(high, format.mintick) + "|" + str.tostring(low, format.mintick) + "|" + str.tostring(close, format.mintick) + "|" + str.tostring(volume, "#.########"))
plot(close, display=display.none)
```

Use Pine Editor → Add to chart → script menu → Pine Logs on that visible
chart. Export the unedited bounded run from Pine Logs if the UI allows
it; do not save/publish the script or enter a paid plan for the witness.
Record native bytes, chart descriptors and PNG digests. The public Data
Window can corroborate selected values manually but a rounded volume,
last-market tooltip or unstamped row cannot qualify exact source OHLCV.
Official Download Chart Data may be plan-gated, and guest Add to chart
may require sign-in. Neither case permits substituting an exchange
response as the original TradingView log.

```sh
python tool/native_visual_gate_stage31.py /private/native-capture-spec.json
python tool/native_visual_gate_stage31.py /private/native-capture-spec.json \
  --native-logs /private/unchanged-tradingview.log --native-sha256 PINNED_NATIVE_SHA \
  --candidate-data /private/actual-renderer-candles.json --candidate-sha256 PINNED_RENDER_INPUT_SHA
```

Candidate data are the exact sealed Binance-format input rows used by
the isolated renderer, with integer open and closing ms and raw decimal
strings. All candle timestamps and all five values must match the
independent TradingView logs, with explicit mismatch timestamps and
fields and no float tolerance. Reordered, duplicate, partial and
unclosed windows fail. Do not treat `exact_source_ohlcv = null` as a
match. A matching source receipt is necessary but not sufficient:
`tradelab_pixel_parity` remains `not_tested` until separate candidate
PNGs and corresponding fixed viewport/occlusion/layer comparisons exist.
No fixtures or original PNGs are installed into the production chart.

### Displayed-OHLC diagnostic (not the exact OHLCV gate)

If the public Data Window is the only accessible official source, retain the
visible, timestamped `utc_time,open,high,low,close,displayed_volume` table and
its SHA-256. The Stage 31 standalone `pine_native_displayed_ohlc_stage31.dart`
entry uses those same displayed prices with the original grid calibration to
rasterize the actual isolated candle painter via the development Linux
Flutter test engine, both with and without the existing native-raster opt-in.
It is scoped to the 61-row viewport above; it does not render volume, ruler
labels, grid, interaction tools, or the full app. Save the private owner
manifest as `render-input.json` in the engine working directory, supplying
`source`, `source_sha256` and `captures` with `name` and `calibration`.
Compile the entry with Flutter's frontend server, Flutter patched SDK and
the application package config, and run the resulting kernel in
`flutter_tester --run-forever --enable-software-rendering
--skia-deterministic-rendering`; no APK or device is involved. If the engine exposes no
arguments to Dart, the manifest is read only from its working directory.

Then run `python tool/native_displayed_candle_stage31.py <private-folder>`
to measure each candle once per native/candidate raster using independently
marked rulers, explicit ownership windows, and color-supported edges. The
tool reports missing/ambiguous candles instead of silently dropping them,
and overlays mismatched edges only when a candidate PNG exists. Native
displayed volume is rounded and is not an input to this test. Even successful
candle geometry is not full TradingView pixel parity.

The optional isolated `nativeLowerWickFloor` comparison keeps the native
horizontal/body snap and uses the preceding physical-pixel row for the lower
wick when it would otherwise round upward. The body still covers its own
range. It is disabled by default and has no effect without `nativeRaster`.
In the four Stage 31 host captures, compared with native snap, six Zoom B
positions per theme fell from 2 to at most 1 pixel of lower-wick error;
43 observations per theme improved across both zooms and no measured
wicks worsened. The former default and snapped PNGs reproduced byte-for-byte.
The B default path still had lower median lower-wick error. This witness
does not generalize to another viewport/DPR or enable the option in the app.

## Stage 32 full isolated chart viewport and host gesture witness

Compile `pine_full_viewport_stage32.dart` with the same Flutter Linux/test
engine method as Stage 31. It reads the private `render-input.json` and
timestamped Data Window rows (same exact displayed OHLC hash). It captures
a 977×942 raster for each original zoom/theme and the actual isolated Flutter
chart pane with its price and UTC rulers. Both modes have the same calibrated
display scale, timestamps and opt-in candle renderer. The calendar mode
adds dotted gridlines behind the transparent plot and selects time ticks on
UTC boundaries and 1/2/2.5/5/10 absolute price spacing. No optional mode is
wired into the production chart. Theme transitions are disabled in this
private harness to avoid capturing interpolation frames across cases.

Run `python tool/viewport_native_diff_stage32.py <private-folder>` against
the originals and generated PNGs. This produces exact unresized RGB
difference masks by original image dimension and region-separated receipt.
Native charts retain the original latest-market legend, volume, labels and
branding; the host uses its own axes text and does not imitate or replace
those layers. Absolute RGB comparison is diagnostic, not whole-chart pixel
parity. Independently scan the neutral grid pixels for tick positioning and
bound the comparison to the central visible field. There is no raw native
volume/Native Logs evidence here, only displayed OHLC.

The harness uses actual Flutter pointer event dispatch and its
GestureDetector/Listener chain. It verifies an x-only pan, anchored pinch,
near-vertical touch, and a crosshair whose capture is compared with an
immediately preceding same-transform frame (no changed ruler pixels).
Inputs are deterministic logical host coordinates; this is not a Flutter
on Android, human touch, TradingView gesture or FPS measurement.
