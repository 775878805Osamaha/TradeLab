# Flutter chart, Replay and Range validation

This document applies to `flutter_app/`, not the legacy Kotlin app.

## Verified-source rules

- cTrader/forex and gold: only broker-authenticated OHLC and BID tick data.
- Binance/crypto: only the supported public crypto instruments.
- Intraday cTrader bars are bounded by the current UTC period opening.
- For daily, weekly and monthly broker bars, use conservative request cutoffs
  that account for nominal bar openings shortly before UTC day/week/month
  boundaries (e.g. forex sessions aligned to 17:00 New York). This may withhold
  just-closed bars briefly; exact broker closure still needs live verification.
- Calendar-frame cTrader cache keys have a separate `broker-closed-v2` namespace.
  Previous potentially unclosed D1/W1/MN1 records remain on disk but are not
  trusted for Replay; intraday cached candles are unaffected.
- Never populate chart gaps with synthetic price history.
- Do not compare Range bar shapes with a screenshot alone. Its broker BID tick
  sequence, price distance, decimal precision, session start and timezone must
  match the reference. The current `RangeBarBuilder` is a reference
  price-distance algorithm and does **not** claim TradingView parity.

## Isolated Replay training

- Tap Replay on a chart with verified source candles. The chart stays in place.
- Practice tickets are local-only and cannot open broker or paper-journal orders.
- A ticket enters at the latest **revealed raw close**; Heikin-Ashi display
  cannot turn its synthetic average into an execution price.
- SL/TP is evaluated only when **subsequent** candles become visible.
- If SL and TP both lie inside one bar, SL wins (conservative ambiguity).
- Seeking backward removes any practice trade that was entered later and
  reopens trades that exited later. Archives are updated accordingly.
- For Range, the latest, still-forming BID bar stays visible on the live
  chart but is excluded from Replay's executable bar count, including after
  loading older ticks. A single verified tick is not a completed Range bar.
- For Range, seeking back through already loaded history is supported; while a
  practice session has trade records, loading an older BID origin is disabled
  to avoid silently reassigning a trade to different recomputed Range bars.
- Practice P&L is **price difference times quantity**, not dollars or a broker
  contract-size estimate. It is not live account equity.
- Archive is stored in a separate `tradelab_replay_training.db`. No broker
  access token is saved there. Exiting Replay preserves the queued final
  snapshot; closing the screen later does not replace it with an empty session.
  Pause and end-of-playback also flush the current cursor.

## Automated tests

```bash
cd flutter_app
flutter pub get
flutter analyze
flutter test test/ctrader_closed_bar_cutoff_test.dart \
  test/replay_training_session_test.dart \
  test/replay_training_archive_test.dart \
  test/replay_training_widget_test.dart \
  test/replay_training_order_dialog_test.dart \
  test/chart_frame_profiler_test.dart \
  test/range_bar_timeline_test.dart \
  test/chart_viewport_test.dart
```

Android device/emulator smoke:

```bash
flutter test integration_test/replay_device_smoke_test.dart -d <device-id>
```

This smoke confirms the unlinked state and that Replay does not reveal
unverified data. A live authenticated cTrader scenario must be verified on a
device with the user's account. Never use private tokens in CI fixtures.

## Frame performance measurements (physical Android)

```bash
cd flutter_app
flutter run --profile --dart-define=TRADELAB_PROFILE_CHART=true
adb logcat | grep TRADELAB_CHART_FRAME_METRICS
```

The opt-in profiler reports rolling samples of 120 frames: build p50/p95,
raster p95, frame p95/p99, and counts exceeding 8.33/16.67ms. Samples have
no prices, broker IDs or access credentials. They include Flutter frames while
ChartScreen is mounted, so measure **one interaction per session**.

Recommended comparable runs:

1. 10k, 50k and 100k cached verified time candles;
2. one-finger drag + deceleration and two-finger focal-point pinch;
3. 5-minute/12-hour BID Range paging and chart load;
4. Replay at 1× and 8×, forward and backward seeks;
5. the same scenarios on a midrange physical phone and emulator.

Record the commit, Android version, hardware refresh rate, Flutter version,
frame metrics and memory before/after any optimization. Do not claim a fix is
faster without before/after measurements.

## Not yet verified

- exact proprietary TradingView Range parity with broker reference ticks;
- authenticated cTrader OAuth and runtime market feed on a real device;
- workload-specific performance budgets and device frame-timing results;
- full migrated Kotlin trading ledger parity and production-ready APK.

### Calendar timeframe switching with Replay active

- From a Binance time-candle Replay session, select a daily, weekly or
  monthly frame. Keep the historical cursor and reveal only complete candles
  whose real UTC boundary is at or before that cursor. February uses its
  actual number of days; Binance weeks start on Monday.
- Switch back without stepping: keep the original confirmed instant and
  restore the correct candle prefix. Do not expose the next target candle.
- If target history is missing, the data belongs to an unsupported session
  calendar, or a partial intrabar update/training trade prevents a safe
  transfer, keep the current frame and session rather than resuming live.
- cTrader calendar switching is intentionally not enabled without verified
  broker session boundaries. Binance calendar boundaries do not apply to gold.
- Reference: [TradingView's availability and timeframe-switch behavior](https://www.tradingview.com/support/solutions/43000692816-how-much-data-is-available-for-bar-replay/).

### Mobile chart focus and time labels

- Scroll to the end of the lower chart tools to enable `وضع تركيز الشارت`.
  On a narrow phone this removes the application's bottom navigation without
  replacing the chart, changing the visible candles, or requesting history
  again. The chart toolbar and Replay controls stay usable; use the fixed
  exit button or Android Back to restore normal navigation.
- In Scales and lines → Time scale, select 12 or 24 hours. Confirm both the
  time ruler and crosshair use the selected format, preserve the configured
  timezone and retain milliseconds for Range crosshair labels.
- References: [TradingView chart feature sets](https://www.tradingview.com/charting-library-docs/latest/customization/Featuresets/)
  and [Supercharts settings](https://www.tradingview.com/support/solutions/43000748166-how-to-configure-your-supercharts/).
- Place classic, Schiff, and modified-Schiff pitchforks right to left.
  With `Extend right` only, rays must extend toward later bars, not toward
  the earlier bars in the click direction. Repeat with `Extend left` and both.
  For a small price rectangle with overlapping touch targets, drag the nearest
  visible corner; do not select an earlier-enumerated or off-canvas handle.
  Reference: [TradingView Pitchfork](https://www.tradingview.com/support/solutions/43000518141-pitchfork-drawing-tool/).
- Under Drawings → Tools → Price magnet, choose Strong and return to the
  chart after restarting. The selected mode should still be marked. Place
  a horizontal line and drag it to another visible candle price. Resize a
  rectangle by a handle: both placement and drag use the same OHLC snapping
  on the revealed candle only. A quick drag starts from the first contact,
  not the point where the gesture passed touch slop. Whole-object translation
  still preserves geometry.
  Reference: [TradingView drawing tools and magnet modes](https://www.tradingview.com/support/solutions/43000703396-drawing-tools-available-on-tradingview/).

### Drawing rail and visual regression

- At 320 and 390 logical pixels, check the narrow left rail uses circular
  icons with readable Arabic labels, and stays clear of the time ruler.
  The magnet shortcut stays visible as the favorite tools scroll, and opens
  the same persisted setting. The existing rail toggle still hides it.
- Use the supplied `docs/chart-reference/reference.png` for qualitative comparison
  of the rail layout only; the evidence harness uses a different symbol and
  deterministic market fixtures. For exact TradeLab regression testing, use
  the separate baseline snapshots and provenance in `test/goldens/README.md`.
- On the 320/390 wide chart with source candles, Replay and focus controls
  are directly reachable in the chart header, with at least a 44×44 dp
  touch target. On a narrower chart or without source candles, the original
  toolbar controls remain available. Check that header actions do not
  refetch history or change the data cut-off except when starting/ending
  Replay explicitly. Collapsing the drawings rail is a local preference
  that survives restart; the chart readout stays outside the expanded rail.
- The "countdown to bar close" scale setting shows a second line in the
  price tag for current contiguous Binance time candles only. It counts
  to the genuine UTC interval boundary, leaving the last-close price
  unchanged, and does not request data each second. It disappears for
  Replay, Range/non-time candles, unsupported broker schedules, panned
  historical views or when a timely source receipt cannot prove the window.
  At expiry it never rolls forward until later closed history is verified.
  [TradingView countdown availability](https://www.tradingview.com/support/solutions/43000476233-the-countdown-is-not-displayed-on-the-chart/).

### Hide individual drawing objects

In the chart toolbar or Analysis → Object Tree, hide a trend drawing, price rectangle or
long/short annotation. It disappears from the chart and cannot intercept
touches, but remains listed and can be shown at the exact same time/price
anchors. Hiding is undoable and persists when you save the local drawing
workspace. Horizontal lines still have the existing global visibility
control. Hidden drawings are not orders and do not change data or training.
[TradingView object tree reference](https://www.tradingview.com/support/solutions/43000484389-how-to-restore-hidden-drawings-indicators-charts/).
