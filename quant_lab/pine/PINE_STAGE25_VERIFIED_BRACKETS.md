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

## Original native Stage 25 receipt obtained

A separate private TradingView layout rendered the BINANCE:BTCUSDT 5-minute
standard chart (UTC) and executed four original probes, two per language
version. The two-tick verified bracket and its zero-tick control used the same
entry at 18:50 UTC on 2026-12-10 (47,435.24), and both closed 1.5 at 18:55 UTC
with 2.5 remaining. With two verification ticks, the first high touched
47,453.71 without penetration and the stop filled at 47,354.91. With zero
ticks the target filled at 47,453.71. Entry/exit IDs, prices/times, closed and
remaining quantity, status and displayed PnL matched the native Strategy
Report for all four comparisons (40 fields). No risk/production change.

The pinned local calculation uses official Binance Spot bars and the same
entry and exit statements, with the read-only Pine logging removed and the
explicit zero margin declaration represented by offline no-margin mode.
`strategy.closedtrades.exit_time()` in the native logging wrapper is not yet
supported by the local language; the local comparison derives time directly
from the closed ledger's bar index. This is broker behavior for a long partial
exit in a single absolute bracket, not exact acceptance of the full logging
source, other margin or order interactions, or native intrabar ticks.
