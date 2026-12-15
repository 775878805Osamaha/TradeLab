# Event charts from a verified archive window

Settings → Binance history downloads → choose UTC date → Open verified chart
→ Archive chart type. The menu provides the original confirmed candles and
the existing close-only Line Break, Traditional Kagi, and fixed-grid
Point & Figure modes. The one-minute archive identity and exact immutable
receipt are carried into each subordinate chart. Nothing selects an
unrelated market tab, downloads additional history, or feeds a synthetic
price back into the raw chart.

A gap prevents admission to the verified chart in the first place. The
type menu is offered only for a complete, nonempty receipt with at least
two candles. A legitimate close sequence that emits no line/leg/box is
shown as such, not filled. Exiting each event mode returns to the existing
raw candle chart with the same widget state. No orders, Pine, live data
or Replay are exposed inside the separate event route.

The Flutter test runs all three actual modes from Settings' archive flow
at 320dp Arabic, with exactly one worker read and no second fetch. It
checks that each retained event's source UTC comes from the same receipt
and that the raw chart survives navigation. Optional Linux captures
display a controlled ETHUSDT-shaped 64-candle test receipt, not downloaded
ETH market history, Android behavior or TradingView parity.

## Optional independently pinned public market witness

The [official BTCUSDT 1m daily Binance archive for 2026-12-12](https://data.binance.vision/data/spot/daily/klines/BTCUSDT/1m/BTCUSDT-1m-2026-12-12.zip)
is 71,180 bytes. Its official checksum agrees with the pre-existing reviewed
pin `cd8bf314ed54687012306535fe187f8563abe0234873ae2d0994ae10374b052d` in
`quant_lab/history_engine/binance_reviewed_1m.py`. On Linux the actual
`PreviewReplayProtocol` called `AndroidPublicWindows` and
`ArchivePageCache`, substituting an offline handle for the transport
injection point only. The production verifier admitted all 1,440 rows
including ZIP CRC. The route consumed a contiguous 128-row worker reply
for **12:00–14:08 UTC (exclusive end)**; every OHLCV field matched a separate
CSV/Decimal read. Worker JSON SHA-256:
`72ff752cbce994516141cb55607af94878ed0f5285572f8c3e0f6522c094b464`.

Run the compact Arabic widget test with
`TRADELAB_ARCHIVE_1M_VERIFIED_RECEIPT` pointing to that exact local JSON and
`TRADELAB_ARCHIVE_CHART_EVIDENCE` to an existing output directory. It
replays the real worker reply through the ordinary Flutter verifier and
all three chart routes. No raw ZIP/receipt is committed. This is not an
Android TLS, live market, or TradingView comparison.
