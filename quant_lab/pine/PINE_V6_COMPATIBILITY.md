# TradeLab Quant Lab Pine v6 compatibility

This is a **generic experimental source runtime**, isolated from the Flutter
chart and all execution/risk services. Do not use it to approve a strategy.
The existing Dart `ChartStudyEngine.calculate(List<TradeCandle>, ChartStudy, …)`
and Android calculators select known studies; they are not a source compiler.
Existing AHV10 fixtures, tests, reference Pine sources, and policies are unchanged.

| Feature | Status in the new runtime | Test coverage / boundary |
| --- | --- | --- |
| Lexer, parser, AST | Partial | Source spans, version directive, comments and strings, precedence, resource limits. Top-level single-line statements only. |
| Scalar types and series | Partial | int, float, bool, string; scalar type checks and explicit numeric missing values. Typed constant scalar expressions; no full Pine qualifier or overload inference. |
| History | Partial | Literal offsets 0–5,000 on named series, final confirmed values, v6 boolean defaults; not on arbitrary call results or scoped series. |
| var, varip | Partial | Global scalar retention and failed-tick atomicity tested; no local scope, object or field persistence. |
| Rollback/commit | Partial | Scalars: repeated updates share the committed history, only varip escapes rollback, close commits once. |
| Historical and Bar Replay input | Partial | Closed bars only, ordered and non-overlapping. The Replay mode consumes supplied closed bars, not TradingView's Replay feed or pick-point behavior. |
| Realtime | Partial | Caller-supplied cumulative OHLCV updates; no TradingView tick feed, object rollback, or intrabar fill simulator. |
| barstate | Partial | isfirst, isnew, ishistory, isrealtime, isconfirmed in the modes above. Other flags rejected. |
| Indicator declaration / plot / Pine Logs | Partial | Positional and supported named indicator metadata; numeric plot result, single-string log per evaluation. No rendering, formatter overload, alert, or log transport. Log output is returned per invocation. |
| Indicator functions | Partial | Numeric math.abs/min/max and na/nz. No ta.* implementations in this frontend. |
| Built-in and user-defined functions / methods | Partial / unsupported | Allowlisted built-ins; user-defined functions, methods, imports and closures unsupported. |
| Maps, arrays, matrices, UDTs, object references | Unsupported | Parser rejection tests include an array construct. No stubs returning artificial values. |
| Loops, local scopes | Unsupported | Parser rejects nested/wrapped input and control flow. |
| request.security, MTF, gaps, lookahead | Unsupported | Compile-time explicit rejection. No implicit alternate feed or future data. |
| Line, Box, Label | Unsupported | No drawing integration or side effects. |
| Strategy declaration and functions | Unsupported | No strategy order/fill logic or broker hooks. |

Tests: `python -m unittest discover -s quant_lab -p test_pine_runtime.py -v`.
The pinned Forever capture fails explicitly at the UDT `type OmxForeverEvent`
(line 29); Fractal fails at the typed `array.new<int>` constructor (line 38).
Both indicator headers are accepted. These are frontend boundaries, not
event-level mismatches; no events from either script were simulated.

Real-input smoke (not empirical Pine/TradingView parity): ran a small generic
`close - close[1]` and persistent bar-count script in both modes on the 4,608
private BTCUSDT 5m bars. Zero mismatches across modes and maximum difference
1.40e-11 versus independent Decimal subtraction. Verified the time grid.
Input SHA-256:
`cf1536f5437a8f839049884da2552af2cf6e5b48f8bdedce5964e963d8852515`.
The data and per-bar output are not distributed by this repository.

## Forever alternate native snapshots

All 14 semantic differences were bearish sweeps missing from the repeat.
Both exports had 17 FVG and 57 bullish sweeps; bearish counts were 97 vs 83.
The archived 5m series shows no earlier strict breach of the first divergent
selected pivot between its anchor and the trigger, if both runs saw the
supplied bars. This does not establish why the active pivot or its parent
state differed. The peer's lookahead-on request can affect upstream state;
the direct sweep predicate is a high/top-level (or low/bottom-level) breach.

Do not drop either run. Before interpreting a new discrepancy, produce two
native captures with the same script digest, inputs, confirmed bar sequence,
replay start/end, and logged **first loaded bar**; the older baseline does
not record the last property. In the observers, log the stable FVG parent
identifier, lifecycle mutations, pivot-tier transitions and chosen winner,
raw chart and peer HTF tuples, and historical/realtime flags. Compare the first
divergence in that order before changing either implementation or reference.

References: [target execution semantics](https://www.tradingview.com/pine-script-docs/language/execution-model/),
[v6 migration rules](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/),
[language operators](https://www.tradingview.com/pine-script-docs/language/operators/).
