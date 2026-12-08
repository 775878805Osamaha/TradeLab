# TradingView observation: BTCUSDT daily closing bars

On 2026-12-08, the TradingView full chart was set to **BINANCE:BTCUSDT spot**, candles, **1D**, **UTC**. The chart crosshair showed the following three fully closed UTC dates. The same candles were fetched independently from the public Binance Spot kline endpoint. Values match at **0.01 USDT** for all four OHLC fields on all three dates.

| UTC day | Open | High | Low | Close |
| --- | ---: | ---: | ---: | ---: |
| 2026-12-05 | 45500.00 | 45937.50 | 40832.87 | 43078.71 |
| 2026-12-06 | 43077.93 | 47314.31 | 42938.99 | 46428.74 |
| 2026-12-07 | 46428.48 | 48766.96 | 45867.57 | 47428.06 |

The captured sources and values are in [the public-market fixture](../flutter_app/test/fixtures/tradingview_binance_daily_parity.json). The regression drives the TradeLab market parser and the Data Window CSV export with the captured Binance rows and compares them with the separately observed TradingView values. It makes no network calls.

This is evidence for **three closed days on one feed**, not real-time parity: TradingView labelled the open market data indicative, and its forming December 8 candle was excluded. It does not cover XAUUSD from a private cTrader account, exact Android gestures, or all historical candles. Two visible comparison gaps are TradingView's quick date presets and its default volume display: the Flutter OHLC candle model does not contain authentic exchange volume.
