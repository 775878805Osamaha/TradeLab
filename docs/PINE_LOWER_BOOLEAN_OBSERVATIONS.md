# Boolean lower-timeframe observations

In the supported fixed-feed Pine v5 and v6 path,
`request.security_lower_tf()` returns typed arrays of lower observations in
a caller bar. A gap in the feed doesn't change the type:
`timeframe.change("2")` and `na(close[1])` retain boolean element types
even when there are no samples. This also applies to each returned array
of a tuple. The fix does not substitute prices, create false observations,
evaluate a future bar, or treat an invalid higher timeframe as an empty
array. Existing opt-in handling of unavailable feeds is unchanged except
for retaining the expression's correct type.

Regression evidence uses an independently specified five-bar synthetic
oracle, four Pine version/mode combinations, an unrevealed future-row
sentinel at each prefix, and in-memory rewind and disk Replay recovery.
This is Linux engine evidence, not a TradingView or device run.

References: TradingView's
[other timeframes and data](https://www.tradingview.com/pine-script-docs/concepts/other-timeframes-and-data/#requestsecurity_lower_tf)
and [timeframe-change examples](https://www.tradingview.com/pine-script-docs/faq/techniques/).
