# Stage 30: versioned trailing activation pairs

An isolated, historical, fixed-quantity `strategy.exit` can now accept both
`trail_price` and `trail_points` together. Pine v5 uses the absolute
level and ignores the relative one. Pine v6 evaluates the absolute level
and the entry-relative level, using the lower resting trigger for a long
and the higher resting trigger for a short. Equal trigger prices denote
one identical threshold without needing to store an extra order or
altering the authenticated checkpoint schema.

Source: [TradingView Pine v6 migration guide: strategy.exit evaluates
parameter pairs](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/#strategyexit-evaluates-parameter-pairs).
This is documentation-grounded implementation, not a fresh native-platform
differential receipt. The [version-switchable Pine Logs probe](probes/strategy_trailing_activation_pair_stage30.pine)
is prepared but not independently executed on TradingView in this change.
Do not interpret synthetic price-path tests as evidence for live ticks or Bar
Magnifier.

Marketable activation, mixed stop/limit/trail brackets, linked trailing exits
with pending entries or pyramiding, and ambiguous inferred OHLC remain
out of scope. Existing entry/fill rules and source fixtures are unchanged.
Local tests cover long and short partial fills that close on different bars
in v5/v6, v6 absolute precedence when it triggers first and equal thresholds,
the v5 ignored relative input, invalid v6 fractional tick input in this
profile, and a causal authenticated checkpoint round trip.
