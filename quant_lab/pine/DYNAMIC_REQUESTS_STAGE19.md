# Pine v5/v6 dynamic scopes and closed nested requests

This extends the closed fixed-feed profile in [Stage 18](NESTED_REQUESTS_STAGE18.md).
The local interpreter now runs a chart-level function or method declaring a
dynamic request, including calls from loops or conditionals. Arguments can
choose both symbol and timeframe. Request expressions execute against the
selected feed, not against chart-local parameters. Plain, non-string route
arguments fail rather than inheriting the chart accidentally. Pine v5 requires
an explicit dynamic declaration; v6 enables it by default.

The runtime supports a direct scalar chain of at most four
\`request.security()\` legs. Each leg uses its immediate caller's closing time,
not the chart's farthest known future time, and resolves inherited identity
against that caller. The existing fixed-feed, no-lookahead profile remains:
nested calls must use \`lookahead_off\`, are not accepted under external routing
or realtime observation, and do not support transformed/session-aware feeds.
Local function requests during realtime or inside a requested expression
are explicitly rejected; this avoids claiming the platform's historically
visited-context and intrabar behavior. Durable Replay still refuses a runtime
whose computed remote contexts have children. The four-leg cap is a TradeLab
limit, not a Pine language rule.

Native semantics to verify are described in TradingView's [v5 manual](https://www.tradingview.com/pine-script-docs/v5/concepts/other-timeframes-and-data/)
and [v6 manual, Dynamic requests](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/#dynamic-requests).
The direct nested form is not the same as a chart variable or function
indirectly depending on another request; those dependency graphs remain
unsupported. Likewise this does not implement non-dynamic extraction of
function-local requests, realtime dynamic context activation, arbitrary
nesting, calendar/session expansion, or all Pine request overloads.

Local fixtures check four dimensions of state isolation: v5/v6 dialect,
historical/causal mode, switching symbol **and** frame with a calculated
series, and one fixed context interleaved with a changing caller. An explicit
prefix test exercises four different feeds/cursors and hostile unclosed
samples. Separate failures cover fifth-leg compilation, indirect dependencies,
captured locals (including a shadowed price name), realtime local calls and
invalid route types.

Reproduce local tests:

    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python -m unittest \
      quant_lab.test_pine_dynamic_requests_stage19 \
      quant_lab.test_pine_nested_requests_stage18

Native acceptance probes: [v5](probes/dynamic_stage19_v5.pine),
[v6](probes/dynamic_stage19_v6.pine). Run on a regular BINANCE:BTCUSDT 5m chart
(UTC display) with the 2026-12-07 22:00 UTC through 2026-12-08 01:55 UTC
range loaded and confirmed historical output. Keep the browser's Pine Logs
as a private raw transcript. Each row records separate, gaps-on source
time/close observations for each fixed input context, then the selected
route, its value, and the deepest leg's identity and value. The comparator
checks all 48 candle keys, source SHA-256, finalized source timing and
matching missing values; the first six chart rows are declared warm-up.
Source vectors use only native time and close; this is not an OHLC audit.

    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python \
      quant_lab/pine_stage19_native_requests.py --version 6 /path/to/native-log.txt

The prior independent native Stage 18 replay of 84 historical fields and
the separate weighted TA 528-field receipt are preserved by local rechecks.
The Stage 19 native probes are not accepted merely because the scripts
compile and pass local assertions; they require newly observed native logs.
