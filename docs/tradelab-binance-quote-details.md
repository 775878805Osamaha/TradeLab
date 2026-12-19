# Public Markets quote details

Use the information control for an admitted BTCUSDT or ETHUSDT pair in Markets.
The detail sheet freezes the exact available snapshot at tap time; it never
opens a chart or independently refreshes a quote. The sheet labels the source
and UTC close time and does not present an open sheet as a live price. If the
cache expires while open, the user can continue inspecting the pinned snapshot,
but reopening without a fresh verified ticker shows the unavailable state.

The [Binance Spot rolling 24-hour ticker specification](https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market#24hr-ticker-price-change-statistics)
documents the FULL response's open/high/low/last, base and quote volumes,
window boundaries and count. TradeLab retains those strings exactly only
after checking the matched ticker, 24-hour bounds, nonnegative volumes,
coherent trade count, and price bounds using bounded integer decimal units.
Malformed or missing additional fields suppress the whole detailed group
without suppressing independently admitted basic data. Trade IDs, bid/ask
and order/execution fields are neither decoded for this view nor exposed.

The held provider fixture is rendered at its original observation clock in
Linux widget tests, not presented as a current price or Android validation.
