# Stage 25: verified take-profit limit in an isolated historical bracket

The offline broker now applies `backtest_fill_limits_assumption` to the limit
leg of a single resting absolute bracket on an already filled entry. The trigger
requires the configured number of additional favorable ticks; the recorded
fill remains at the requested limit. The stop uses its existing barrier,
path, and slippage. On the documented OHLC path, touching the limit without
penetration does not suppress a later protective-stop fill in the same bar.
A fractional exit quantity remains bounded by the open position. There is no
new checkpoint schema; verified brackets reuse authenticated persisted strategy
configuration and normalized bracket levels.

This change inherits the existing verification guard (no margin, pyramiding,
or process-on-close). It explicitly rejects competing/pending orders,
nonresting submission, an already penetrated opening print and divergent
equal-distance OHLC paths. A rejected historical open does not consume the
prior broker state. Relative exits, a stop-limit combination and liquidation
priority with nonzero verification remain outside scope. Zero-verification
paths are unchanged.

[TradingView's Verify price for limit orders documentation](https://www.tradingview.com/pine-script-docs/concepts/strategies/#slippage-and-unfilled-limits)
specifies the eligibility/fill distinction. It is a semantic source, **not
a native execution receipt**. Version 5 and 6 were exercised only in local
tests. The companion `probes/strategy_exit_verification_stage25.pine`
is for future TradingView capture in an authorized session.

For an original receipt, select an explicit closed chart window and record
instrument, timeframe, tick/point values, exact OHLC, timezone, execution
properties and selected inputs. Run the probe as written and with
`backtest_fill_limits_assumption=0`, and repeat each with `//@version=5`;
preserve the exact source per case. Choose distinct long and short
windows where the first eligible candle reaches the base limit but not the
verified trigger. For an interaction case, choose evidence of a base
limit touch followed by the opposite stop along the documented OHLC path.
Keep opening-gap and ambiguous paths separate from supported scoped cases.
The `S25|SUB`, `BRACKET`, `BAR` and `FILL` logs must all be retained,
including no-fill variants; compare requested limit, fill bar, price,
quantity, remaining quantity and order attribution. Do not infer native
results from the probe or equivalent local tests.

Focused verification:

```sh
PYTHONPATH=quant_lab python -m unittest test_pine_verified_bracket_stage25 test_pine_limit_verification_stage13 test_pine_relative_exits_stage24 test_pine_exit_reservations_stage18 test_pine_price_orders test_pine_strategy test_pine_close_rule_stage22 test_pine_oca_stage19 test_pine_stop_limit_stage17 test_pine_margin
```
