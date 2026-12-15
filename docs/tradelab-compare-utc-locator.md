# UTC candle locator in public Market Compare

After confirming a matched Binance Spot BTCUSDT/ETHUSDT comparison, open the
calendar action in the synchronized chart controls. Enter a verified candle's
**open** in `YYYY-MM-DD HH:mm` UTC, or choose the earliest/latest witnessed
candle. Arabic and Persian numerals are accepted. Both panes select the same
literal open timestamp and the axis pans if necessary, without changing zoom.
Times outside the aligned window, invalid calendar dates, or times between
candles do not choose a nearest row. No extra network or history requests run.

The existing comparison must still pass its confirmed 5m/15m identity checks.
Closing this panel without a choice leaves both panes unchanged. If the
comparison's owner scope retires, the picker no longer presents commands and
no stale choice can change chart state. This feature does not alter the source
chart, access accounts, start a strategy or execute a trade.

Reference: [TradingView's chart date navigation](https://www.tradingview.com/support/solutions/43000482911-how-to-go-to-the-specific-date-on-the-chart/).
TradeLab's Compare locator is deliberately restricted to observed timestamps
across both already-loaded series. This is not an assertion of full Android
or TradingView parity.
