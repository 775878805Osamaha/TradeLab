# Preview: rotated rectangle and circle

Rotated rectangle uses two exact candle/price anchors for its first edge.
The third anchor determines signed width: its displacement along the first
edge's screen-space normal defines the parallel opposite edge. Moving the
third anchor changes the width, not the first edge. The selected drawing shows
a guide from the original width anchor to the rectangle boundary when needed.

Circle uses one center and one radius point, both original candle/price
anchors. The circle stays round in screen space when chart scales change;
what area of the candles it encloses may consequently change. Its selected
radius guide is a drawing aid, not a price/time projection. A zero-sized
drawing or an approximately zero-width rectangle is not committed.

Both tools are created and edited through real chart touch and the existing
object/settings controls (stroke, fill, note, lock, visibility and one-step
undo). Existing scoped version-one shelves preserve raw points. Drawings whose
anchors are missing from the currently revealed chart are inert. Derived geometry
is clipped to the populated candle span and chart bounds, without adding
a fake edge, date, bar or Replay position. Dash sampling is bounded, including
large circles whose center is offscreen.

Primary references: TradingView [Rotated rectangle](https://www.tradingview.com/support/solutions/43000791738-rotated-rectangle-drawing-tool/)
and [Circle](https://www.tradingview.com/support/solutions/43000662172-circle-drawing-tool/).
The synthetic Linux Flutter witness does not establish Android or full platform parity.
