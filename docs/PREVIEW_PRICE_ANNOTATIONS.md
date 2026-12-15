# Preview chart: Price Note and Callout

Both annotations have two original candle/price anchors. The first is the
location pointed to by a leader; the second positions the text box. They
can be adjusted independently. A Price Note always shows the original selected
price plus optional text, never the price under its floating text box. The
Callout displays only user text; cancelling text entry discards the provisional
placement, and a blank callout is not saved.

The Drawing style panel gives explicit text editing and the existing palette,
stroke width, leader pattern, fill, locking, visibility and undo controls.
The same bounded text card determines paint, semantics and hit testing. Both
anchors must still be in the revealed candles to render, select or restore the
drawing. The textbox is constrained to the chart and the revealed candle span.
The number is stored as the original anchor price; resizing, log and inverted
views do not change it. Existing scoped local shelves retain their version-one
format and bounded single-line text validation.

Primary references: TradingView [Price Note](https://www.tradingview.com/support/solutions/43000791741-price-note-drawing-tool/),
[Price Note anchors](https://www.tradingview.com/blog/en/new-customizable-price-labels-on-chart-22956/),
and [Callout](https://www.tradingview.com/support/solutions/43000516978-callout/).
These are core annotation behaviors. Linux Flutter screenshots use synthetic
candles, not actual Samsung/Android parity evidence.

The visible Price Note card uses the Preview price ruler's configured decimal
places (a presentation preference, not market tick metadata). If that precision
is unavailable, would hide a nonzero value, or lies outside fixed-point
formatting range, a short significant-digit representation is used instead.
The editor exposes the selectable exact original price and accessibility reads
that same round-trip text. Card formatting does not alter storage or anchors.
