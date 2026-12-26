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

## Grid zoom

Pinch adjusts visual cell size from 14 through 39 logical pixels in six
steps, independent of synthetic box price size. The focal point stays on
the same price/column coordinate up to whole-grid rounding and viewport
bounds. A one-finger drag still pans the grid. The two zoom buttons are
available without a touch gesture and recenter the selected box if one
is pinned. Neither operation changes the witness, UTC, projection, or
the maximum 24×24 painted cells.

Flutter/Linux tests drive two separate pointers, compare pre/post grid
coordinates, and verify synthetic level and market identity remain
unchanged. An optional zoomed Linux capture exercises the control using
the checksummed BTCUSDT 15m public archive from 2025-12-01; this is not a
Samsung touch/latency measurement.

## ATR-calibrated fixed grid

The historical mode offers an explicit alternative to the Traditional
manual box size. In **ATR calibration**, 2–100 initial contiguous,
fully confirmed raw OHLC candles give the seed ATR (mean of true range,
rounded up to 1e-8). The final calibration close seeds the grid; none
of the calibration candles emit a box. Later closed candles use
that single immutable box size, and later source gaps break a column
sequence without changing box size. Missing/forming calibration candles,
gaps in the seed, and zero observed range fail closed without replacing
the last admitted board. Draft method/length changes are not applied
until the user selects Apply.

The [TradingView Point & Figure reference](https://www.tradingview.com/support/solutions/43000502276-learn-using-point-and-figure-charts/)
documents ATR box sizing. The frozen, prefix-causal calibration here
is a documented TradeLab policy, not a claim of identical TradingView
ATR history or repainting. Raw market prices remain separate from
synthetic boxes. The held BTCUSDT 15m archive calibrates 598.64357143
over 14 candles; the original selected market close remains exactly
traceable by UTC.
