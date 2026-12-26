# Array assembly and dispersion in Preview Pine

Pine v5 and v6 now admit namespace and method calls for `array.concat`, `array.variance`, and `array.stdev`. Dispersion supports its named `id` (namespace only) and `biased` options; concatenation accepts `id1` and `id2` by name. Concatenation mutates and returns the first array ID. It preserves the second array and shares its reference elements rather than cloning them. When the arrays use different opaque-reference validators, all new references must also pass the receiver’s validator before any are appended. It checks same element type and total capacity before appending; self-concatenation is outside this admitted profile. The mutating operation participates in the existing object journal and provisional rollback.

Dispersion accepts an integer or float array and an optional boolean bias (default true). It ignores missing samples, uses N with bias or N−1 otherwise, and returns `na` for insufficient usable samples. It keeps nearby large integer differences and rescales opposite-sign finite floats before calculating. An unrepresentable result is rejected, not rounded into an infinite output. Calculations re-scan the existing array without building filtered and normalized copies, keeping scratch memory bounded independently of the array length.

[TradingView arrays, v5](https://www.tradingview.com/pine-script-docs/v5/language/arrays/#concatenation) · [TradingView array calculations](https://www.tradingview.com/pine-script-docs/language/arrays/#calculations-on-arrays). This is a runtime profile tested against rational witnesses, not a TradingView-native parity claim for self-aliases, degenerate samples or extreme numbers. Existing capacity and graph budgets do not change.

In one Linux host check, population variance of an already-built 100,000-entry alternating integer array above 2^53 stayed exactly `0.25`. Python's allocation tracer, started after building the array, recorded 4,801,048 peak scratch bytes in the initial copy-based profile and 1,668 in the streaming profile. This is a local allocation observation, not an Android resource or frame-time claim.

## Numeric array search and absolute values

The numeric profile includes `array.abs` (a new array with the same
positions, including missing values), and `array.binary_search`,
`array.binary_search_leftmost`, and `array.binary_search_rightmost`.
Search verifies ascending, non-missing numeric input before bisecting; it
does not re-sort or coerce integer samples to doubles. On a missing target,
exact search returns -1, leftmost returns the lower neighbor (clamped at
the first item), and rightmost returns the upper neighbor (or the count
past the end). This profile uses -1 on empty input. Numeric arguments
can be passed by name (`id` and `val`); object-field `sort_field` is not
admitted. Invalid inputs fail without changing either array.

[TradingView v6 array reference](https://www.tradingview.com/pine-script-reference/v6/#fun_array.binary_search).

## Paired distributions and selected order statistics

The bounded numeric v5/v6 profile additionally admits
`array.covariance(id1, id2, biased)`, `array.mode(id)`, and
`array.percentile_nearest_rank(id, percentage)`, including method syntax.
Covariance pairs values by index, omits a pair if either value is missing,
rejects unequal lengths, and uses the population denominator unless
`biased=false`. Nearest-rank returns the original member value without
modifying the source, excludes missing samples, and checks the percentage
interval `[0, 100]`. Numeric mode returns the smallest repeated value in a
frequency tie and returns `na` when no value repeats. These policies are
covered by local tests, including confirmed/unconfirmed updates and exact
Replay restore, but are not a recorded TradingView chart comparison.
Linear-interpolation percentile and mixed-type diagnostic parity remain open.

References: [Pine v5 calculations on arrays](https://www.tradingview.com/pine-script-docs/v5/language/arrays/#calculations-on-arrays)
and [Pine v6 covariance reference](https://www.tradingview.com/pine-script-reference/v6/#fun_array.covariance).
