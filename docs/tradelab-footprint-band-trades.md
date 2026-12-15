# Inspect actual trades behind a Volume Footprint band

An occupied price band now opens a read-only list of the individual admitted
Binance Spot source trades that contributed to that exact band and closed
interval. The chart resolves the original projection address before reading
the immutable source, checks the same integer price bounds, and rechecks
buy/sell quantity and print-count conservation before presenting the list.
Rows preserve the exchange trade ID, UTC (including milliseconds), original
price and base quantity, and maker-derived aggressor side. Multiple prints
at one timestamp remain separate, in source-ID order.

The earliest/latest interval bounds still apply, and neither external
boundary witness is counted as a constituent trade. A pre-closure/retired
projection cannot be inspected. No network call, live quote, new provider,
extra records, trading action, or fabricated price level is introduced.
The snapshot limit is still 1,000 trades and the drilldown list is lazy.
Returning preserves the same Footprint cell mode and selected interval.
