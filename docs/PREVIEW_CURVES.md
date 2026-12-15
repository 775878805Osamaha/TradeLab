# Preview: Curve and Double Curve

Both are manually drawn, editable chart annotations. Place an original
candle/price start, end, and first bend handle. Double Curve has an independent
fourth point for the second bend. Each handle is selectable and undoable. A
whole-curve drag updates all raw UTC and price anchors together, and
cannot move a control into unrevealed candles. Its normal stroke, optional chord fill, endpoint
arrows, appearance note, position lock and object visibility use the chart's
existing style and persistence controls.

TradingView's official [Curve and Double Curve reference](https://in.tradingview.com/support/solutions/43000791740-curve-and-double-curve-drawing-tools/)
documents the distinct anchor/handle behavior. Preview draws a quadratic
or cubic Bézier through the same endpoint pair, using the separate control
anchors after chart projection. This is Preview's explicitly tested
interpolation, not a claim about undocumented implementation details from
another platform. Bézier subdivision is bounded (129 sampled vertices);
the same sampled stroke and fill geometry are used for rendering and hit
testing. Scale transformations act on the original anchors. No trajectory is
automatically extended or treated as a prediction.

The existing scoped version-one shelf saves the extra bend and arrow settings
without changing previous drawings. All anchors must be revealed before
anything is drawn or selectable. Synthetic Linux Flutter captures demonstrate
the actual chart route and are not Android parity evidence.
