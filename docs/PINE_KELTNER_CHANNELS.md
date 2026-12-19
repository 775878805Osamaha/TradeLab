# Local Keltner channel and width

Pine v5/v6 accept `ta.kc(source, length, mult[, useTrueRange])` and
`ta.kcw(...)`, including the documented named parameters. The fixed positive
length profile uses independent exponential averages of source and the chart
span. The usual span uses `ta.tr` on the preceding confirmed chart close,
whether or not the call site executed on that candle. Explicit false uses
high minus low. The first chart candle has no previous close for true range;
an unobserved initial span produces missing bands, not zero-width data.
A zero or missing basis gives missing width.

The indicator catalog binds the controls into real Pine code: Keltner Channels
plots basis/upper/lower on the main chart; Keltner Channel Width exposes an
independent unscaled ratio in its own panel. Minimum and maximum input lengths
match other local studies. This subset does not change resource budgets.
The arithmetic, provisional rollback and signed Replay restore are locally
tested, not a TradingView chart parity assertion. See the official
[Pine function reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.kc).
