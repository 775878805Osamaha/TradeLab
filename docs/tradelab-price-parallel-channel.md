# Price parallel channel

The **Price parallel channel** is separate from the existing screen-parallel
channel. Two snapped points set the baseline; a third point supplies a signed
market-price displacement. The dashed midpoint, when enabled, is halfway
in **raw market price**, not screen pixels. A logarithmic scale can therefore
display both boundaries and the midpoint as curves while preserving the same
price offset at each bar. The slope uses bar ordinal, matching the x-axis,
rather than assuming equal elapsed UTC time between observed candles.

Place all three points in **Drawing tools → Price parallel channel**. Move
the third handle to edit just the displacement. Select the filled body, either
boundary, or the visible midpoint. A zero-offset third point does not commit.
On selection, the third handle displays the signed raw offset when visible.
The object's **Appearance and note** panel independently toggles Midline,
Extend left, and Extend right, applied as one undoable edit. Existing line
style, fill, lock, visibility, and object manager actions still apply.

There is no extrapolation beyond the first or last **revealed** candle,
including when both extensions are enabled. Unrevealed anchors produce
no geometry, hit target, or selected offset. Visible-price intersections
clip the sampled curves, so a nonpositive continuation on a log axis
does not turn into a fabricated screen boundary. Sampling is bounded;
cached layouts for existing tools are unchanged. Optional settings round
trip in the existing Binance Spot shelf v1 without changing older records.

Linux Flutter evidence compares exact baseline
`8b90d4abd65abeb1483b6582c71e18c28eb2d6f8`. Use
`TRADELAB_PRICE_CHANNEL_RENDER` and `TRADELAB_PRICE_CHANNEL_FONT_DIR` for matched
English/light and Arabic/dark captures. This is not native Android or
TradingView parity evidence.
