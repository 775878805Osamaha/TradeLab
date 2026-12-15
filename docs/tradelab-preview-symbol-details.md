# Engineering Preview: Chart → Symbol details

Open **Chart actions → Symbol details** without replacing the symbol picker or chart.
The read-only route shows the selected venue and interval. Its raw OHLC, UTC open/close,
and source-specific volume come from the last confirmed chart candle (the same bounded
preview prefix), never the forming quote, the tail beyond the plotted prefix, or any
calculated Heikin Ashi price. Missing volume is unknown, not zero. Binance Spot volume
means source base-asset quantity; cTrader volume means broker ticks.

On Replay the route pauses playback and takes the raw candle at the earlier of the
currently revealed and requested positions (or the chart's confirmed price prefix
while a result is pending). Returning preserves the chart and Replay mode. It does
not subscribe to quotes, issue cTrader grants, infer daily statistics or load news.
cTrader candle data is hidden on capability retirement or generation change. Local
strategy imports and the standalone synthetic Replay do not supply market candle facts.

Test: `flutter test --no-pub test/preview34_symbol_details_test.dart`. Optional PNG
output: point `TRADELAB_SYMBOL_DETAILS_EVIDENCE` at an existing directory. Uses a
deterministic candle fixture through the actual chart menu and route, with Arabic
240/320 and English 320 logical pixels at 1.25 text scaling. Linux widget rendering
only; no Samsung/TradingView parity or real quote qualification.
