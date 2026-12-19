# Preview chart: Fibonacci time drawings

Fib time zone casts vertical marks from the first timestamp: in chart candle
coordinates, level = first + (second − first) × coefficient. Its editable
defaults are 0, 1, 2, 3, 5, 8 and 13. Trend-based Fib time measures the same
signed first-to-second displacement but projects from an independent third
timestamp, with editable ratio defaults. Anchor prices control only the
optional trend guide and its handles, not vertical time levels.

The shared chart viewport spaces loaded bars by ordinal. The tools store and
resolve original candle timestamps within the drawing's symbol/timeframe;
they do not divide elapsed wall-clock milliseconds by a guessed candle length.
This handles gaps without stuffing fake bars into the series. When an anchor is
not in the currently revealed tape, the entire drawing is inert. Beyond the
loaded/revealed tape, visible marks are dashed and explicitly labeled “Time
projection.” They contain no fabricated timestamp, candle, or market event and
cannot add a Replay bar; shading never extends outside the known tape.
A different timeframe uses its own drawing scope.

Editable coefficients and names, line style, fill, guide and labels, reverse,
locking, visibility and undo use the existing transactional drawing UI.
The existing bounded version-one shelf round-trips both tools; only their
coefficient domain is wider to accommodate Fibonacci counts above 10.

Primary references: [TradingView Fib time zone](https://www.tradingview.com/support/solutions/43000518155-fib-time-zone/),
[TradingView trend-based Fib time](https://www.tradingview.com/support/solutions/43000518136-trend-based-fib-time-drawing-tool/),
and [Advanced Charts trend-time ratios](https://www.tradingview.com/charting-library-docs/latest/api/interfaces/Charting_Library.TrendbasedfibtimeLineToolOverrides/).
Preview implements core chart behavior, not a forecast or a device parity claim.
