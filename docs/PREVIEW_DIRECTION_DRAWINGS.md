# Preview chart: Arrow and Trend angle

The Drawing tools sheet offers two annotations with two independently editable
handles. Arrow places its head at the second handle (also when drawn right to
left). Trend angle shows an arc and the signed angle relative to the chart
viewport's rightward horizontal axis. It recalculates after changes to visible
time/price scaling, logarithmic mode, or axis inversion. The displayed angle
is not a price slope or a locked order level.

Both use the original timestamp and price anchors and the shared Preview chart
projection, styling, object selection, position lock, visibility, and undo.
An unrevealed endpoint prevents rendering and hit-testing the entire drawing.
Arrow tip strokes share the same geometry for paint and hit-testing. Chart
clipping applies to the line, arrowhead, arc and label.

The Drawing objects sheet can also duplicate any revealed drawing, with its exact
coordinates, style, note, lock and visibility. The new row is independently
editable, subject to the existing 64-object limit, and reversible with one undo.
No extra candles are loaded to offset a copy. Existing version-one scoped local
shelves persist these objects; earlier supported drawing names are unchanged.

Behavioral references: [TradingView Arrow](https://www.tradingview.com/support/solutions/43000518134-arrow-drawing-tool/)
and [TradingView Trend angle](https://www.tradingview.com/support/solutions/43000791602-trend-angle-drawing-tool/).
This is the core two-anchor workflow, not equivalence of all settings or Android
visual parity. The optional screenshot witness uses a synthetic candle fixture
and Linux Flutter only; it performs no order, account authorization or live data
flow.
