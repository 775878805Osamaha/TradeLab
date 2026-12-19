# Volume Candles: bounded read-only display controls

The existing Preview picker opens the Binance Spot individual-trade snapshot
on a separate read-only route. Each displayed interval still requires both
time witnesses, contiguous raw trade IDs, and actual O/H/L/C and summed base
quantity. No prices or volumes are allocated to empty intervals. The standard
chart, Pine, and paper fills remain on their existing raw inputs.

- **Color: open / previous close** is a presentation-only option. Following the
  [TradingView Volume Candles reference](https://www.tradingview.com/support/solutions/43000724995-understanding-volume-candle-charts/),
  a previous-close comparison is supported. TradeLab uses the open when there
  is no immediately adjacent witnessed prior interval and treats equality as
  non-falling. These are explicit local semantics, not reference parity.
- **Width: viewport peak / snapshot peak** selects a local normalization:
  18–86% of one interval's slot relative to the chosen peak. Snapshot mode
  uses all fully admitted intervals for the chosen duration, including those
  outside the visible paint budget. This does not alter stored volumes.
- Selecting an interval pins its last actual constituent trade. Changing
  duration follows that exact raw ordinal, not the right witness (which
  belongs to a subsequent partition). When no complete visible-source
  interval contains it, the view clears the crosshair rather than selecting
  a different trade. Returning to a qualifying duration restores it.

Run `flutter test --no-pub test/preview34_volume_candles_test.dart`.
Optional public fixture evidence uses TRADELAB_RANGE_PUBLIC and
TRADELAB_VOLUME_EVIDENCE; the fixture is not included in the repository.
