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

## Interactive closed-candle range

The range inspector reads the same admitted candle as the detail rows. Its
left and right endpoints are exactly the raw low and high. The interior
stroke spans open to close, with direction indicated by color, and the four
labeled touch controls move the marker to the exact selected value. Flat
candles show a single point; malformed or unconfirmed candles are not plotted.
Missing volume stays unavailable even when all OHLC prices are present.
There is no aggregate, forecast, market-status inference or daily return.

The behavioral references are TradingView's official [bar chart range
description](https://www.tradingview.com/support/solutions/43000672403-understanding-bar-charts/)
and [mobile OHLC
inspection](https://www.tradingview.com/support/solutions/43000502564-i-can-t-see-ohlc-indicator-values-and-the-crosshair-cursor/).
TradeLab uses its own horizontal inspector in the Symbol Details route.
This is not a TradingView pixel comparison or installed Android evidence.

Optional Linux captures load the documented five-minute Binance public
history receipt used by Market Comparison, exercise the real Chart →
Symbol Details route, and select its last raw high. The selector makes no
additional provider request.
