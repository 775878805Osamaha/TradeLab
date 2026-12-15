# Markets browse

The separate **Markets** tab lists the two approved public Binance Spot pairs,
independent of Watchlist favorites, collection, and saved sorting. Browse or
search the source and ticker. An exact qualified ticker opens its chart from
the Search action, or use a row's **Open chart** button. Returning keeps the
Markets query. The Watchlist, Chart and Settings navigation IDs are unchanged.

Refresh is manual in Markets. It reuses the existing public quote cache,
request cap and expiry. Each admitted row shows the provider last price,
rolling 24h change and source UTC timestamp; expired or inconsistent quotes
do not display a numeric stand-in or imply that the market is closed. In-flight
refresh does not change the active chart. This tab does not enumerate an
unavailable broker catalog or access cTrader accounts.

Source: Binance [Spot rolling 24h ticker](https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market#24hr-ticker-price-change-statistics)
and TradingView's [source-qualified symbol search](https://www.tradingview.com/support/solutions/43000746682-symbol-search-find-any-symbol-on-tradingview/)
as a behavioral reference, not visual parity.

The Linux public render uses the anonymous Spot payloads whose last-print
values are 45112.74 and 1394.54, sampled at 2026-12-15 17:52:21 UTC with both
source windows closing at 17:51:19 UTC. It preserves the original receipt
clock and quote timestamps. The public response SHA-256 fingerprints are
`9e4af6f4d5463520ee1a7ab316864f6540b53fa2f9780b3e74f8d6c2f6ca61a0`
(BTCUSDT) and
`1f94e8b81f1c90de612834f3cfeb895f9cbee39f8aa30322b70bf6da1b8f6442`
(ETHUSDT). The raw payloads are not checked in. A screenshot from that
receipt is not a current trade quote or an installed Android test.
