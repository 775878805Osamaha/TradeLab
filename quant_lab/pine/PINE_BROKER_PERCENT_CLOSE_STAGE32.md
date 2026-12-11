# Stage 32: percentage sizing for linked market closes

The historical offline broker now accepts named
`strategy.close(id, qty_percent=...)` in its existing single-entry and
market-only pyramid profiles. When `qty` is not set, the broker sizes the
market order using the current quantity of open lots with the specified
entry ID; then the established FIFO/ANY fill attribution remains independent
of sizing. FIFO can allocate that order first to an older differently named
lot. ANY only allocates it to the named ID. Explicit `qty` still takes
precedence and the existing linked-quantity cap is unchanged.

This is intentionally distinct from Stage 31's `strategy.exit` price orders,
whose percentage is applied to the initial position. A market close's
resolved quantity is stored in its existing market-order state, so it survives
durable Replay restore without any new field or writer/reader schema change.
The existing partial-ANY guard remains in force when several open lots share
one ID, since lot ordering in that case is not independently evidenced.
Market sizing is bounded to positive percentages no greater than 100 in this
profile; quantity increments and ambiguous compound fills remain unchanged.

Primary references: [v5 strategy market closes and FIFO/ANY](https://www.tradingview.com/pine-script-docs/v5/concepts/strategies/#closing-a-market-position),
[v6 strategy market closes and FIFO/ANY](https://www.tradingview.com/pine-script-docs/concepts/strategies/#closing-a-market-position),
and the [Pine language reference for strategy.close](https://www.tradingview.com/pine-script-reference/v6/#fun_strategy.close).
The local differential oracle runs matched explicit quantities in both
dialects and distinguishes current linked size, entire position size,
initial linked size, and fill attribution. The [version/rule-switchable
public-market Pine Logs probe](probes/strategy_percent_close_stage32.pine) is
prepared for native validation; no fresh TradingView receipt is claimed.
