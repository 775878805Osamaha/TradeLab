# Historical loss tail: equal-weight development benchmark

Opt in with `--historical-tail` on the existing `desk_portfolio.py` CLI, or
`--portfolio-historical-tail` plus `--portfolio-benchmark-only` and pinned
portfolio sources on `desk_runtime.py`. The benchmark uses the exact same
synchronized, fee-inclusive sleeve simulator returns and fixed equal weights
as the existing reference. Portfolio rebalance costs remain excluded.
No optimized weights, trading authority, final holdout, model inference,
provider access, annualization or risk gate are changed.

The signed loss is minus the simple return on one closed bar. VaR uses the
95th percentile by inverse empirical CDF (no interpolation); Expected
Shortfall integrates the upper 5% of empirical loss mass, including a
fractional boundary when 5% of the count is not an integer. At least five
whole observations must support the tail; otherwise both values are null.
A negative loss is a gain and is not floored at zero. Exact zero and
insufficient sample are distinct. This describes the observed development
windows and is neither a confidence interval nor a forecast.

Training and evaluation use non-overlapping pinned close windows. Each
tail report appears within the current benchmark record containing the
start/end closes and return-vector hash; no second simulator or data feed
is used. Base receipts are unchanged when the option is omitted.
