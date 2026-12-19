# Configurable momentum studies on the native Pine panel

Commodity Channel Index uses the actual candle HLC3 and an editable length.
Williams %R uses the admitted candle high/low/close and an editable lookback.
True Strength Index binds its short and long settings to the runtime's existing
weighted change kernel. TSI here is the engine's raw ratio in [-1, 1], not a
percentage-scaled display. Results are transmitted and rendered by the same
confirmed plot receipt path as the other separate indicator panels.
All settings are bounded, and no study is enabled solely by opening the catalog.

This profile uses the documented [Pine v6 TA namespace](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.cci)
and locally compares against deterministic independent arithmetic; it does not
claim a TradingView or Android screenshot match.
