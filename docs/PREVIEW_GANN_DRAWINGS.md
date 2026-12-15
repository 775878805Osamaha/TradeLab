# Preview chart: Gann box and fan

Two original market-price/UTC candle anchors define the calibration. Time is
measured in revealed chart candles (not guessed wall-clock intervals), and
price is measured in raw quote units. The baseline ratio is
(second price − first price) / (second candle ordinal − first candle ordinal).
Pan, zoom, log and inversion only project those relationships; the 1×1 guide
looks like 45° only when the axes' screen scales are balanced.

- **Gann box:** partition its quoted price range and its candle span at the
  documented 25%, 38.2%, 50%, 61.8% and 75% levels, with independent visibility
  switches, labels, and optional corner rays. The box bounds come from both
  original anchors, not from a fixed pixel square.
- **Gann fan:** nine calibrated raw-price rays from the first anchor in the
  selected time direction (1×8 through 8×1). Disable individual ratios and
  show or hide labels. Extensions stop at the first/last revealed candle
  instead of entering an unobserved Replay region.

Both tools use the existing style, fills, drag handles, selection, undo and
scoped local shelf. Stroke projections are shared with hit-testing. Shaded
areas do not intercept chart navigation. A missing anchor suppresses the
entire object. Bounded raw line sampling precedes log/inverted projection;
nonvisible prices are clipped, not coerced into real plotted levels.

Primary references: TradingView's [Gann box](https://www.tradingview.com/support/solutions/43000518152-gann-box-drawing-tool/),
[Gann fan](https://www.tradingview.com/support/solutions/43000518151-gann-fan-drawing-tool/)
and [official box/fan settings](https://www.tradingview.com/charting-library-docs/latest/api/modules/Charting_Library/).
These are practical drawing annotations, not a claim of prediction or Android
parity. Fixed Square is deliberately not offered without a verified
fixed-square arc/scale geometry. Linux witnesses render synthetic chart candles.
