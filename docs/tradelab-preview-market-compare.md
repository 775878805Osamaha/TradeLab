# Synchronized market comparison

The Preview chart's **Chart actions → Market comparison** opens a real,
read-only stacked comparison of Binance Spot BTCUSDT and ETHUSDT at 5m or
15m. Select that timeframe on the ordinary chart before opening comparison;
no silent timeframe substitution or aggregation occurs. The confirmation
view states the active market, public Binance Spot timeframe and pinned UTC
close before offering the only eligible counterpart. Canceling makes no peer
request. A retired context or invalid current closed window cannot start one. The market currently on the ordinary chart comes first. Both panes
display raw candlesticks with independent price scales and share one UTC
ruler, touch cursor and horizontal viewport. Tap or hold to inspect both
OHLC values for the same closed bar; drag and pinch either pane, or use the
accessible selection and zoom controls.

The ordinary chart supplies an immutable copy of its admitted closed prefix.
The peer uses the existing public Binance closed-candle transport pinned to
that prefix's last close, with its ordinary 128-row page, provider clock,
byte cap, cancellation, and fixed-end contract. Comparison validates both
series as independently contiguous, positive, finite, valid OHLCV on the
exact same selected UTC grid (5m or 15m); both must reach the same witnessed end.
Only the exact intersection is rendered, and a gap, short window, duplicate,
foreign source, forming candle, or late/out-of-context response never becomes
a plot. No gaps are interpolated or prices transformed. Replacing the source
context or leaving the view retires the peer transport. Closing the view keeps
the ordinary chart and its prior state.

The route does not run Pine, Replay, market orders, or broker/account flows.
Other instruments, layouts, unsupported timeframes, live ticking, draw sync, and
matching any specific Android interface are outside this increment.

[TradingView's synchronization documentation](https://www.tradingview.com/support/solutions/43000629992-how-to-sync-the-charts-of-my-layout/)
is the behavioral comparison source. The Linux Flutter route tests use
controlled synthetic OHLCV and verify two locales at 320dp, matched timestamp
selection, independent quote values, shared scrolling and pinch/zoom,
cancellation and fail-closed transport handling. Screenshots are not Android
or TradingView pixel-match claims.


A separate Linux rendering check used 80 exact, paired closed rows per
instrument directly from Binance Spot `GET /api/v3/klines`, five-minute UTC
windows 2025-12-01 10:00–16:40 (exclusive). It validates matching timestamp
addresses and unrounded decimal OHLCV prior to loading a screenshot fixture.
At the selected 16:35 opening the readout closes are 85393.10 (BTCUSDT) and
2752.17 (ETHUSDT). The raw response SHA-256 fingerprints are
`caadac17ea1ef4735a1762923271a99162a56f5b22518fd219a8d8eaa6fc0385`
and `c93da026fb10e49e05d98b0f44b94027956f3f7c74172292fbc61eac8b4d0d77`.
Raw provider data is not included in the repository. This is a historical
snapshot, not a live quote or a test of an installed Android app.

The 15m route was separately exercised using official Binance Vision daily
Spot archives, after verifying both adjacent vendor checksums:
[BTCUSDT archive](https://data.binance.vision/data/spot/daily/klines/BTCUSDT/15m/BTCUSDT-15m-2025-12-01.zip)
([checksum](https://data.binance.vision/data/spot/daily/klines/BTCUSDT/15m/BTCUSDT-15m-2025-12-01.zip.CHECKSUM))
and [ETHUSDT archive](https://data.binance.vision/data/spot/daily/klines/ETHUSDT/15m/ETHUSDT-15m-2025-12-01.zip)
([checksum](https://data.binance.vision/data/spot/daily/klines/ETHUSDT/15m/ETHUSDT-15m-2025-12-01.zip.CHECKSUM)).
The ZIP SHA-256 values are
`11ef52950c01f4a137b0f1f318180d985d385114d75e3ec80970a7800d98c6a2`
and `f4bcbd01a6c28f1b8d172f157e03bd1bf7b1c650d15821e3a41f75d7e64d835f`
respectively. The archived opens and inclusive closes were verified as 2025
microseconds before conversion to an exact half-open millisecond interval.
Both panes displayed the same 80 closed opens within 2025-12-01 00:00–20:00 UTC
(end exclusive); at 19:45 UTC the displayed closes were 85024.50 and 2740.80.
The optional `TRADELAB_COMPARE_PUBLIC_15M_RECEIPT` widget fixture feeds those
same data through the actual chart selector and comparison route on Linux.
It does not exercise live HTTP transport, timing, or Android presentation.

## Paired-window research

From an admitted comparison, **Window research** computes historical
statistics from the entire matched, closed window already held on-device.
It does not fetch, place an order, change the accounts, or change the chart
cursor. It reports aligned sample count (N closes produce N−1 return pairs),
first and last close UTC, signed cumulative and final-period log returns,
and Pearson correlation calculated on matched one-period log returns rather
than price levels. Log returns are displayed on a percentage scale (100 ×
ln(close / previous close)); these are not arithmetic returns. Correlation is
undefined when either sample stream has zero variance. Retiring the market
context discards the results. This is an on-device historical research
slice, not a forecast, sizing tool, or integration with VectorBT.

For the fixed verified 15m archive above, an independent Python
`statistics.correlation` calculation gave 79 return pairs, log returns
−4.479763884% and −6.230584230%, and Pearson r = 0.9072622766. The Arabic
Flutter/Linux research panel verifies the same values to its displayed
precision at 320 logical pixels.
