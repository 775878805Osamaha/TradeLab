# Closed-feed immutable request dependencies

This is the narrow, indirect form of [nested dynamic requests in the official
Pine manual](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/#nested-requests).
A direct scalar request assigned to a non-reassigned global declaration, or a
read-only name alias of that declaration, can now be used as the entirety of
another request's expression. The compiler lowers the bound expression from
source: the outer requested context re-evaluates the inner request, rather
than consuming an already-computed chart value. The original chart declaration
still executes on its own feed. The Pine source and the original feed are
unchanged. V5 requires explicit dynamic requests and v6 defaults to them.

This does not implement arbitrary global variable capture. The supported
binding is an unshadowed chart-global request, with literal or inherited
symbol/timeframe when subsequently evaluated as an inner leg. Chart-local
state, mutability, arithmetic across aliased series, transformed/observed
nested feeds, realtime nested execution, and nondynamic request extraction
are not claimed. The existing four-leg cap, lookahead-off requirement, and
closed-cursor merge fences apply after expansion. In-memory causal Replay
works for the test profile; durable persistence still fails closed for a
computed request with remote child state.

The local tests exercise separation of chart/peer identities and computed
prices, a transitive four-leg dependency with nested closing boundaries,
poisoned unclosed prefixes, two language versions, both closed execution
modes, and unsupported forms. Execute:

    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=quant_lab python -m unittest \
      quant_lab.test_pine_request_aliases_stage20

For a fresh native witness use [v5](probes/request_alias_stage20_v5.pine) or
[v6](probes/request_alias_stage20_v6.pine) on BINANCE:BTCUSDT standard 5m,
UTC, capturing the six closed chart bars from 2026-12-08 00:30 to 00:55 UTC.
The alias destination is BINANCE:ETHUSDT 60m. The independently pinned
market feeds and Pine Logs must be kept private. The TradingView manual
documents the indirect alias semantics but is not an observed platform
execution of these exact probes.
