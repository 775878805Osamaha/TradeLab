# Strategy Tester monthly risk statistics

Strategy Tester offers a separate, keyboard-accessible monthly-risk panel
under the verified overview. It uses equity after the simulation evaluates
each confirmed candle. Monthly returns are the change in equity divided by
equity at the prior UTC month boundary. A sample requires two actual confirmed
boundary closes and contiguous reported candles between them. When historical
or Replay inputs have a gap or nonpositive equity, the sample run restarts;
no incomplete month, synthetic candle or future observation is substituted.
A missing bar in an unfinished tail does not erase the last qualified
completed window.

The panel requires two consecutive complete months. It displays the number
and UTC range of the samples. The local benchmark is 2% annually divided by
12, not a change to the script's broker configuration. Sharpe is average
excess return divided by population deviation of the monthly returns, and
Sortino divides by the root mean squared negative excess across all samples.
A zero or non-finite denominator stays unavailable. Ratios are monthly, not
scaled to an annual value.

These are close-equity simulation statistics, not estimates for an open
month, predictors of returns, or native TradingView/Android agreement.
The calculation is documented separately from the [TradingView Sharpe](https://www.tradingview.com/support/solutions/43000681694/)
and [TradingView Sortino](https://www.tradingview.com/support/solutions/43000681697/)
references because different source coverage, initial capital and settings
can produce different samples. Tests cover an independent +10%/-10% oracle,
flat equity, missing data, a large future-incomplete value, and actual
Linux C/CPython strategy equity at a confirmed Replay cutoff.


## Authenticated Deep Backtesting

The worker's second path computes the same monthly convention in constant
memory while its pinned archive lease is read. It sees all admitted closes,
not the up-to-256 sampled points used by the chart. It emits the optional
`monthly_risk` receipt only after the archive, continuity and cancellation
checks. The Flutter deep-result route rejects malformed or out-of-window
metrics and keeps older receipts usable without inventing these values.

A fixture runs the real Pine broker over daily bars; its next two equity
closures produce +10% and -10%. The strategy and market fingerprints match
a run without the metrics collector. The Android job's resource ceilings
are not changed and this does not qualify an installed device.
