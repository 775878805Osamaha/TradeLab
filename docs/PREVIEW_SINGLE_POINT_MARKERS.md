# Preview: Price Label and Pin

Price Label places a single marker at an original candle UTC/price. The
automatic box is attached to that point, cannot shift it, and has no second
saved anchor. It uses the chart's display precision just like Price Note.
The exact anchor price remains selectable in the drawing's details and
readable through accessibility; placement and the local shelf store the
original double, not the display string.

Pin places a single movable marker at a candle/price. Its optional note is
hidden visually and from the chart's accessibility surface until a tap or
the accessible Open action. Tapping the marker again hides it. Double-tap
or Drawing style opens the text editor. The open state is transient and is
not written to the shelf. Point positions and bounded note text still
round-trip through the existing scoped version-one drawing shelf.

Both tools have real tap placement and movable points, as well as the
existing stroke, fill, color, lock/hide and undo controls. The card is
bounded to the visible revealed-tape area, and a missing or offscreen
original marker is not clamped into a fabricated candle or time. No feature
adds data, changes Replay position, or submits a trade.

Primary references: TradingView [Price Label](https://www.tradingview.com/support/solutions/43000518083-price-label-drawing-tool/)
and [Pin](https://www.tradingview.com/support/solutions/43000791743-pin-drawing-tool/).
Linux Flutter witnesses use synthetic candles and are not Android parity evidence.
