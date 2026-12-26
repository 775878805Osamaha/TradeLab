# Visual Long and Short position drawings

These are visual annotations, not orders or sizing recommendations. They do
not connect to an account, send orders, use leverage, or calculate quantity or
account P&L. The [official TradingView drawing reference](https://www.tradingview.com/support/solutions/43000475660-how-to-use-long-and-short-position-drawing-tools/)
describes the two zone orientations and the reward/risk distance formula.
TradeLab intentionally implements only the chart-distance subset.

Place entry, then stop, then target on revealed candles. For Long,
`stop < entry < target`; for Short, `target < entry < stop`. These checks use
raw prices, not screen height. Drawing width comes from the three snapped
candle positions, so at least two different candles are required. Risk is
the raw positive distance to stop; reward is the raw positive distance to
target; the on-chart number is **reward ÷ risk**. Logarithmic or inverted
display transforms reposition the zones without changing this calculation;
nonpositive levels never render as valid positions on a logarithmic axis.

Drag any of the three separate handles or use **Drawing style → Entry, stop and
target prices** to change the three raw prices without changing their dates.
The Arabic fields accept Arabic-Indic digits. Applying a valid edit creates
one undo entry. Rejected values leave the last valid shape untouched.
Position lock prevents geometric edits. Style, selection, visibility, object
management and the existing version-one Spot shelf use the same paths as the
other drawings. If any anchored candle is unrevealed, neither zone, labels,
handles nor hit targets are exposed.

The Android-like 320dp and 390dp captures are real Flutter/Linux test renders
using synthetic fixture candles. Exact reviewed baseline tree:
`7ff423546cb76663c649636bc6ef6d3d83956af6`. Use `TRADELAB_POSITION_RENDER`
and `TRADELAB_POSITION_FONT_DIR` to reproduce with English/Arabic screenshots.
No Android or TradingView parity is implied.
