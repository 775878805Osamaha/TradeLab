# Synchronized market comparison

The Preview chart's **Chart actions → Market comparison** opens a real,
read-only stacked comparison of Binance Spot BTCUSDT and ETHUSDT at five
minutes. The market currently on the ordinary chart comes first. Both panes
display raw candlesticks with independent price scales and share one UTC
ruler, touch cursor and horizontal viewport. Tap or hold to inspect both
OHLC values for the same closed bar; drag and pinch either pane, or use the
accessible selection and zoom controls.

The ordinary chart supplies an immutable copy of its admitted closed prefix.
The peer uses the existing public Binance closed-candle transport pinned to
that prefix's last close, with its ordinary 128-row page, provider clock,
byte cap, cancellation, and fixed-end contract. Comparison validates both
series as independently contiguous, positive, finite, valid OHLCV on the
exact same five-minute UTC grid; both must reach the same witnessed end.
Only the exact intersection is rendered, and a gap, short window, duplicate,
foreign source, forming candle, or late/out-of-context response never becomes
a plot. No gaps are interpolated or prices transformed. Replacing the source
context or leaving the view retires the peer transport. Closing the view keeps
the ordinary chart and its prior state.

The route does not run Pine, Replay, market orders, or broker/account flows.
Other instruments, layouts, timeframes, live ticking, draw sync, and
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
