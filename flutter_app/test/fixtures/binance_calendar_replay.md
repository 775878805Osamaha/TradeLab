# Binance calendar Replay regression samples

Source: Binance Spot REST GET /api/v3/klines, default UTC, ms timestamps.
Each case contains one closed parent (limit 1) and its matching daily candles.
Both requests use the last millisecond of the parent interval as endTime.
Rows retain the first seven provider fields (open time, OHLC, volume, close time).

- BTCUSDT February 2024: 29 days, including leap day.
- ETHUSDT 2024-12-30 week: 7 days across the year boundary.
- ETHUSDT December 2024: 31 days across the year boundary.

The app test reads these recorded responses without network access.
