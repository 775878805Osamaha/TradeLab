# Confirmed history for chart-derived series in requests

TradingView documents using an [explicit history offset with HTF lookahead](https://www.tradingview.com/pine-script-docs/faq/other-data-and-timeframes/#higher-timeframes)
to obtain already-confirmed higher-timeframe values. The same policy is
[documented for v5](https://www.tradingview.com/pine-script-docs/v5/concepts/repainting/).

TradeLab previously rejected confirmed direct lookbacks of chart-derived
built-ins such as `ta.wad[1]` and mixtures such as
`ta.wad[1] + ta.wvad[2]` even when every leaf was independently lagged.
The existing AST proof now consults the exact registry of supported chart
variables: raw/average bar fields, true range, and approved volume/flow
series. It still rejects unoffset or dynamic history, unknown variables and
unproved calls. Historical, live and durable Replay use the same normalized
lag and verified requested-provider cutoffs. This does not introduce a
new request mode, allow live developing selection, or change feed/context
limits.

Tests compare a rational Williams-flow oracle and exact price-range values on
fixtures, including checksum-pinned public BTCUSDT 5m and ETHUSDT 15m data;
they also compare historical results, each live update, and continuation
from a serialized Replay checkpoint. An intentionally poisoned developing
bar cannot enter the computation. This is local qualification, not a
TradingView export comparison.
