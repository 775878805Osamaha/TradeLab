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
