# Preview chart: Disjoint channel and Flat top/bottom

Both tools use three movable timestamp/raw-price anchors. The first two define
the baseline. Disjoint channel starts the parallel rail at the third anchor's
own candle and price, with the same signed candle-span displacement as the
baseline. The fill and optional midline appear only where both rails overlap.
Flat top/bottom sets the opposite rail at the exact price of the third anchor;
its optional midline is the raw-price average of the two rails. A rail
intersection is split so that fill polygons never cross themselves.

The same bounded projection drives paint and touch selection. Log/inverted
scales transform the raw prices after constructing the channels, rather than
changing their price-space geometry. Extensions clip to the revealed tape and
any missing timestamp suppresses the entire drawing. Appearance supports
left/right extensions, midline, stroke, fill, note, lock and visibility.
Candle coordinates and styles round-trip through the existing scoped local
drawing shelf; edits retain single-step undo. Neither tool creates an order.

References: [TradingView Disjoint channel](https://www.tradingview.com/support/solutions/43000791604-disjoint-channel-drawing-tool/)
and [TradingView Flat top/bottom](https://br.tradingview.com/support/solutions/43000791603/).
Validated geometry and interaction on Linux Flutter against synthetic candles.
This covers the core drawing workflow, not Android or all reference settings.
