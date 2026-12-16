# Williams flow variables in the bounded Pine evaluator

The public [Pine v6 manual](https://www.tradingview.com/pine-script-reference/v6/#var_ta.wad)
defines Williams Accumulation/Distribution (`ta.wad`) and
[Williams Variable Accumulation/Distribution](https://www.tradingview.com/pine-script-reference/v6/#var_ta.wvad)
(`ta.wvad`). The [v5 migration table](https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-5/#all-variable-function-and-parameter-name-changes)
lists both names.

The preview computes WAD from the current close, the prior committed close,
and the true high/low. It starts at zero and has no volume dependency.
WVAD uses the current candle body as a fraction of its range, multiplied by
that row's own volume. A zero-width range is unavailable, not zero-volume
or a carried value. Existing invalid/nonfinite input rules are unchanged.

Both are chart-context series, so reaching a conditional read late does not
restart their history. The normal committed TA bank rolls back provisional
updates and serializes WAD with the existing cumulative scalar state. A
confirmed remote request uses the same confirmed offset guard as other
calculated series. This adds no new request mode, account access, or caps.

The Python tests independently calculate the formulas as rational numbers
on synthetic edge cases and a held checksum-pinned Binance Spot BTCUSDT /
ETHUSDT 5m pair (80 closed rows per market). They test v5/v6, both flows,
several provisional/confirmed states, a poisoned developing remote candle,
and byte-coded Replay restoration followed by exact continuation. This is
formula conformance, not a TradingView native export parity claim.
