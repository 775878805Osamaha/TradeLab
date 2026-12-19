# Price Range and Time Range drawings

Open **Drawing tools → Price range / Time range**, then place two points.
A directional arrow identifies the measurement from first touch to second.
Dragging a handle edits that anchor; moving the range uses existing drawing
translation. Scope, position lock, visibility, appearance, notes, and undo
use the same object manager and verified Spot shelf as other drawings.
The original combined Measure remains available.

- **Price range** shows raw signed price change and percentage relative to the
  first price, independent of the displayed linear, logarithmic or inverted
  scale. It can use two points on one candle but not at one price. A zero
  reference price omits the percentage.
- **Time range** shows signed ordinal bar distance and actual elapsed UTC
  time rather than multiplying by the timeframe. It can use points with the
  same price but not the same candle. Gaps change elapsed time, not bar count.
- The minimum cross-axis width/height is a drawing-only gutter; it never
  invents timestamps, prices, or editing handles. The two tools will not
  paint or announce measurements if an anchor is unrevealed.
- New type names use the existing version-one Preview shelf shape schema.
  Earlier records retain their original behavior.

Linux Flutter evidence uses synthetic prices and known irregular timestamps
on exact baseline `e057be4e11d68507f6bc3fc98cbbeb2efc48fef9`. Optional capture
environment: `TRADELAB_RANGE_RENDER` and `TRADELAB_RANGE_FONT_DIR` (Noto Sans
and Noto Sans Arabic). The captures are not a native Android or TradingView
comparison.
