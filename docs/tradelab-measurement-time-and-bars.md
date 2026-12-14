# Chart measurement: elapsed time is not candle count

The price-and-time drawing shows the signed market-price and percentage
changes separately from elapsed UTC minutes and the count of candle steps.
The count is the difference of the anchors' exact ordinals in the revealed
series, so a weekend or a data gap does not create imaginary bars. A
same-candle vertical measurement reports zero bars, reversed selections keep
their signs, and a zero reference price has no percentage.

One compact two-line label shares the existing chart transform and stays
clipped within the plot. No result is painted for an unrevealed anchor or a
completely offscreen drawing. Linux widget and domain evidence only.
