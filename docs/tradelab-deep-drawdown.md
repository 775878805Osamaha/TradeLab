# Deep Backtesting: equity and bar-close drawdown

TradeLab counts drawdown as the running maximum of initial capital and actual
post-fill bar-close broker equity, minus the same bar's post-fill equity. The
worker observes **every** admitted bar, even when only 256 points are emitted.
In the result screen, Equity and Drawdown inspect the same sampled timestamps.
The timestamps identify candles by their opening time (UTC); each value is from
the result after evaluating that candle. Maximum bar-close drawdown is the
worker's exact Decimal metric over the full run, not the maximum sampled point.

This is neither an intrabar worst-case result nor a use of the high/low price to
guess an entry sequence. [TradingView's intrabar methodology](https://www.tradingview.com/support/solutions/43000681690/)
uses different data and rules, and no TradingView or Samsung parity is claimed.

The authenticated history reply carries the optional `drawdown` field on each
of the existing sample records. Flutter rejects mixed schemas, negative or
non-finite samples and values exceeding the full-run maximum. Old receipts can
still display their equity, but cannot manufacture a drawdown chart. Partial,
canceled, invalid and stale runs do not publish charts. Existing row, runtime
and sample bounds and the strategy digests are unchanged.

A 257-bar test keeps every emitted equity figure at 1,000 and puts a mark of
1,050 on the single unsampled candle. At the next emitted candle, the reported
drawdown is still exactly 50, proving it used the complete simulation rather
than recomputing a peak from the samples. Additional tests compare the worker
with an independent per-bar broker walk and render actual Flutter result controls
on Linux using controlled simulation fixtures.
