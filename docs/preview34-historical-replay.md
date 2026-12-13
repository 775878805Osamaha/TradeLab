# Preview chart: online historical Replay

In the isolated Preview 34 chart, select a verified Binance BTCUSDT/ETHUSDT
series, open **Chart actions**, and choose **Historical Replay**. Pick an old
UTC date in the same fixed interval. Back and Next navigate one confirmed
candle at a time using a bounded public Spot history request. This is **not**
the authenticated, persisted native strategy Replay; it does not restore
Pine, broker state, or strategy results from partial warm-up candles.

At entry the driver freezes an upper UTC close boundary. Every fetch, even
the newest allowed candle, pins `endTime = selectedClose - 1` and caps its
response at 128 rows; response time and OHLCV still go through the pinned
public Binance transport's existing verification. The viewer validates the
exact boundary and contiguous confirmed rows independently and blanks the
current drawing surface while any new seek is unverified. A previous frame
is not shown if a seek is rejected or cancelled. Switching away or exiting
retires the driver. The chart's series identity and mounted drawing-owning
subtree stay stable between seeks within this mode.

The HTTP-driver proof runs **offline** with mock response bytes via
`dart --packages=.dart_tool/package_config.json tool/preview34_deep_replay_contract.dart`
from the Flutter directory. It verifies newest, past and revisited cutoff
requests, plus fail-closed future target and future response. A focused
Flutter widget test covers chart entry, date selection, cancellation and
position fencing; physical device behavior, live Binance connectivity,
native offline state restoration, and TradingView parity are not inferred.
