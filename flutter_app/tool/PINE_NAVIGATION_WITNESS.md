# Opt-in Pine chart navigation witness

The unregistered workspace preview and chart may opt into
`navigationWitness: true`. Existing callers, chart/router/settings and
feeds are untouched. Plot content and Pine drawings share one pair of
viewport and price transforms. Horizontal swipe scrolls confirmed bars,
two-finger pinch preserves the focal candle, and the two rulers zoom
independently about their original drag anchors. Tap selects a visible
confirmed bar for a crosshair; double tap resets the preview. A changed
source/revealed Replay prefix clears the local gesture, not the market data.
The opt-in pane labels the already-revealed bar times in UTC; otherwise it uses bar indices. Exchange timezone/calendar and typographic parity are separate.

## Reproduction

```sh
cd flutter_app
flutter test test/pine_viewport_gesture_pane_test.dart
# To recreate the owner's isolated 95-bar Binance comparison window:
GESTURE_BARS=/owner/binance-klines.json \
GESTURE_GEOMETRY=/owner/stage23-binance-geometry.json \
GESTURE_OUT=/owner/witness-output \
flutter test test/pine_viewport_gesture_pane_test.dart
```

Provide all optional environment variables together and create the output
directory first. The test requires the already-recorded Binance response
SHA-256, unchanged start/cadence, and 95 confirmed bars. The actual Flutter
raster witness produces PNGs in both themes at controlled logical size and
DPR=2; the gesture checks record coordinates independently of image hashes.
TradingView JPEGs from Stage 23 belong to a separate reference source and
were not used to compute gesture anchors or relabel Binance candles as
TradingView OHLC. This measures widget event geometry in Linux, not fingers,
motion FPS/latency on Android, native axes/text/price parity, or editable
drawing-tool parity. No APK or production chart changes.
