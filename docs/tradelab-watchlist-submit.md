# Watchlist keyboard search

Descriptions, venue names, and partial tickers filter the rows without
opening a chart when the keyboard's Search key is pressed. An explicit
ticker can open the matching visible row, including separator forms such as
`cTrader:XAU/USD`. The venue qualifier, category, and favorites filters
still govern eligibility. Mouse or touch selection of a filtered result
remains available.

The same rendering/search tests exercise Arabic and English, filtered
results, an explicit ticker, and mismatched venues. This is a Flutter
interaction change, not a claim about behavior on a physical device.
