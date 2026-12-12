# Stage 23: privately supplied Binance mobile JPEGs and real Flutter raster

This opt-in offline QA path does not change the production chart, Binance/cTrader
provider selection, APK workflows, user files or indicator defaults. No user
capture or market rows are kept in the repository.

The receipt is deliberately bounded to the owner-provided native light/dark
1073×2048 JPEG exports, **BINANCE:BTCUSDT**, **5m**, **UTC**, 2026-12-10 at
19:11 and 19:12, and an official read-only Spot 5m klines response for
11:00–19:09:59.999 UTC (98 records; no data gap, no synthetic fill). Keep the
original JPEG and raw market response in an owner-only directory. Verify the
TradingView symbol, timezone, price labels, capture time, and native layout
against the selected images before applying this case calibration. The tools do
not infer identity or OHLCV from an image. A later window needs new documented
calibration, not a renamed JPEG.

```sh
umask 077
# Use an existing local Flutter SDK and an isolated allowed Pillow/NumPy env.
python flutter_app/tool/binance_capture_check.py \
  private/native-light.jpg private/native-dark.jpg private/binance-spot.json \
  > private/native-geometry.json
(
  cd flutter_app
  MOBILE_BARS=/absolute/private/binance-spot.json \
  MOBILE_GEOMETRY=/absolute/private/native-geometry.json \
  MOBILE_OUT=/absolute/private/render \
  flutter test --no-pub test/mobile_closed_witness_test.dart
)
python flutter_app/tool/compare_binance_raster.py \
  private/native-light.jpg private/native-dark.jpg private/binance-spot.json \
  private/render private/report
```

The Flutter witness checks the fixture digest, cadence and OHLC bounds before
feeding 95 closed bars to TradeLab's common chart transforms and isolated
existing filled-candle QA painter. It draws independently captured pixels,
not pre-rendered shapes from a screenshot. Width/spacing/Y calibration is
from TradingView time/grid marks; matching a calibrated scale is not
independent confirmation of TradeLab axes. Current live bar 19:10 is excluded.
Current-price-line occlusions, ambiguous traces/silhouettes or too-small bars
are explicitly excluded from endpoint scoring. Heatmaps mark the moving native
price-line band gray. A/B shares only slots measurable in both arms. The native
source excerpts in the owner-only archive omit account headers and live bar;
they are decoded JPEG crops, not original lossless PNG.

The saturated-color endpoint threshold undercounts very thin antialiased
TradeLab wicks; a diagnostic weak-color sweep makes this effect visible,
without changing acceptance metrics or asserting exact native alpha. The
opt-in existing snap-wick witness is a comparison arm, not a production fix.
No parity verdict or claim about axes/grid colors, fonts, interactions, styles,
DPR, full native OHLCV equality, Flutter Android performance, or motion.
