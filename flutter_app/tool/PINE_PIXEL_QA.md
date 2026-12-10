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
