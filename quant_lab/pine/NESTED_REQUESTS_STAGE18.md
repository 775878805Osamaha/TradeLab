# Closed fixed-feed nested request profile

The Pine v6 [Other timeframes and data: Nested requests](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/#nested-requests) guide describes the dynamic inner execution context. TradeLab implements a bounded local subset, not general Pine or a native TradingView receipt:

- One direct scalar `request.security(..., request.security(...))` in the expression of an outer `request.security`. Dynamic context is required; this is the default in v6 and requires an explicit `dynamic_requests=true` declaration in v5.
- The inner symbol and timeframe can be fixed string literals, including empty strings, or the active requested `syminfo.tickerid` / `timeframe.period`. They are resolved in the outer requested context, not the chart context.
- The inner expression is a pure scalar (supported literals, remote fields/metadata, static named history, unary/binary operators and ternary expressions). Both legs use the existing `gaps` semantics and only `lookahead_off`. Each leg can see no more than has closed at its own cursor.
- Chart and both legs must use closed fixed UTC bars; the causal Replay subset additionally requires no external routing/availability overlay. Excluded: realtime, observed/exchange-session and transformed feeds, nested tuples, `lower_tf` APIs, global alias rewrites, function/method-local requests, deeper nesting and nested lookahead. Unbound feeds fail closed unless the caller requests missing values explicitly.
- Feed registries and immutable raw field projections are shared rather than copied into nested evaluators. Each computed remote-series prefix still has its own state, existing 40-context limit and originating AST site key.
- Fixtures compare distinct chart/outer/inner identities, v5/v6 declarations, cross-frame closure, poisoned future prefixes, sparse gaps, deliberate context switch and explicit rejection. The official guide's indirect example through a variable is **not** claimed as implemented. The tests are synthetic; no TradingView session was used.

Run: `PYTHONPATH=quant_lab python -m unittest quant_lab.test_pine_nested_requests_stage18`

### Fixed-interval duration expressions

The pure scalar nested leaf also admits the stateless conversion
`timeframe.in_seconds()`, or one explicit literal timeframe string,
`timeframe.period`, or (v6) `timeframe.main_period`. This uses the existing
fixed-interval converter. The [duration FAQ](https://www.tradingview.com/pine-script-docs/faq/other-data-and-timeframes/#how-can-i-convert-the-charts-timeframe-into-a-numeric-format)
and [chart timeframe documentation](https://www.tradingview.com/pine-script-docs/concepts/chart-information/#chart-timeframe)
distinguish the default active period from the main period. Other calls, series
arguments and calendar-month conversion remain outside this nested subset.
The lower-timeframe API keeps an empty `array<int>` for this conversion if no
intrabar was qualified. Local tests compare with closed UTC prefixes and
verify nested memory seek; durable disk checkpoints still only support
non-nested requested expressions. No native TradingView parity is claimed.

Run: `PYTHONPATH=quant_lab python -m unittest quant_lab.test_pine_nested_timeframe_seconds`
