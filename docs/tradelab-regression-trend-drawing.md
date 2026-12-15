# Regression Trend drawing

The [official TradingView Regression trend drawing description](https://www.tradingview.com/support/solutions/43000518108-regression-trend-drawing-tool/)
describes a two-bar interval, a price source, and independently controlled
standard-deviation bands. This TradeLab Preview tool implements those parts,
not a blanket parity claim.

Place both endpoints on the revealed chart, then drag either handle to edit
the bar range. Placement height does not fit a line: **the source is raw
OHLC from the same confirmed prefix** and never the Heikin-Ashi or other
display transform. Closed-bar ordinal is the x coordinate. TradeLab uses
origin-centered OLS and population residual deviation
`sqrt(sum(residual²) / n)`; TradingView's help page does not specify the
denominator, so no numeric parity is claimed. The default source is Close,
with raw Open, High and Low also available. Each upper/lower multiplier is
independent (0 hides the band; 1–3 σ). All appearance edits apply as one undo.

All original times must be in the revealed prefix and align 1:1 with the
raw candles. Nothing is fitted or displayed beyond the selected interval,
including on rewind. The supported fit is 2–8192 bars without truncation.
Panning and axis changes reuse the fit when the raw tape and interval are
unchanged. The drawing, settings and scope round-trip through the existing
version-one Spot shelf; older drawings keep their prior format and behavior.

Evidence: exact reviewed tree `7173ebe913e34c7c9e461a0a26ace0220c194c63`,
Linux Flutter figures and independently computed numeric oracle only.
Use `TRADELAB_REGRESSION_RENDER` and `TRADELAB_REGRESSION_FONT_DIR` for
matched English/light and Arabic/dark captures. No live market calls or
native Android proof were produced in these tests.
