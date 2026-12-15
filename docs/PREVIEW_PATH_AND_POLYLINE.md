# Preview: Path and Polyline

Path connects manual points in placement order and ends in an arrow by
default. Its start and end arrowheads can be configured independently.
Polyline is an open chain by default; returning to the first point or
choosing Close shape closes it. Finish or double-tap ends either tool as
an open chain. Shape fill is available only for closed polylines. The toolbar
shows the drafted point count and provides explicit mobile Finish and Cancel,
and the existing Undo button removes the most recent draft point first.

Placement is bounded to 24 points. Each stored point is an original chart
timestamp and price, and the chart uses the same projection for drawing,
selection, arrow hit and all editable handles. Dragging the whole drawing
moves every point only if each destination remains in the revealed tape.
Missing any point suppresses the entire drawing, including its controls and
shelf restore. The tools do not forecast, load missing candles, or move Replay.

The existing scoped version-one shelf has additive fields for extra vertices,
closed state and endpoint arrows. It validates count and shape before restoring
the bounded sequence. Appearance, locking, visibility, note and undo use
the existing drawing UI.

Primary references: TradingView [Path](https://www.tradingview.com/support/solutions/43000791739-path-drawing-tool/),
[Path arrows](https://www.tradingview.com/blog/en/drawing-tool-path-20807/) and
[Polyline](https://www.tradingview.com/support/solutions/43000516986-polyline-drawing-tool/).
Linux synthetic-candle evidence is not Android parity.
