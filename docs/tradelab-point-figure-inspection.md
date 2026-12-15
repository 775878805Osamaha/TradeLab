# Point & Figure: exact source inspection

Traditional fixed box size and reversal count follow the
[TradingView Point & Figure scope](https://www.tradingview.com/support/solutions/43000502276-learn-using-point-and-figure-charts/);
our zero-origin fixed grid and closed-price-only behavior are TradeLab
conventions, not a parity claim.

A user-selected grid box pins an exact source ordinal and close UTC. Changing
the size or reversal keeps that source. If the original grid price is still
exact and produced by the same source run, it is selected again. Otherwise
the readout shows the final box produced by that same source close. When no
box qualifies, the raw selection is explicitly unavailable instead of
substituting a newer bar; restoring settings restores the original selection.
The selected-box button returns a panned board to that selected box.
A wholly new source clears the pin.

The fixed square grid still clips each viewport to at most 24×24 visible
cells and keeps the existing compressed-run and source caps. No synthetic
price enters Pine, orders, live quotes, or Replay.

Local connected fixture: a synthetic box at 104 witnessed by a real fixture
close 105.4; a 2.5 box setting selects box 105 with the same close and UTC.
Size 10 omits the witness while other boxes remain; size 1 restores box 104.
The optional Linux sample uses 80 closed BTCUSDT 15m candles from the
checksummed Binance Spot 2025-12-01 public archive; no live quote or Android
qualification.
