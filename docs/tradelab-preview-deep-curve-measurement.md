# Measure a verified Deep Backtesting curve

In a completed Deep Backtesting run, select a witnessed curve point and tap
**Measure from this sample**, then select another point by touch, drag or the
previous/next controls. The highlighted range and endpoint summary use actual
sample timestamps. Equity and close-drawdown views share the same anchor.
Clear it explicitly or change the run; a new result never inherits an old
measurement.

The card shows the exact first/last sample bar-open timestamps in UTC and the number of
observed points between them. Equity change and optional close-drawdown amount
change are endpoint differences; they do not represent realized trade PnL,
unsampled bars, or an intrabar/max drawdown estimate. No value is interpolated.
This workflow does not export or persist any report, market records, or script.

Tests exercise touch, accessible navigation, clear and replacement on
240dp Arabic and English at 1.25 text scale, with the standard fallback font.
The existing Run/Cancel footer is also constrained so its localized labels
remain reachable at this width. Optional Linux evidence uses the
already-qualified worker witness generated from controlled synthetic candles,
through the actual public-history worker result adapter. Its January 31 to
March 1 range has 30 samples, equity change −100 and close drawdown amount
change +100. Results do not establish installed Android or TradingView parity.
