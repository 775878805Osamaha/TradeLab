# Preview drawing shelf

On the verified Binance Spot chart, open **Drawing tools → Save drawings
locally**. After reopening the app and selecting the same symbol and interval,
use **Restore local drawings**. Replacing a previous save or replacing drawings
currently on screen asks for confirmation. Restoring can be undone in the
same session. The local copy is separate from in-memory drafts: a canceled
handle drag never reaches it.

The shelf is scoped to the canonical Binance symbol and UI interval, using a
distinct versioned secure-storage key. A bounded record retains up to 64
committed drawings and their type, exact candle-open anchors, price, stroke,
color, line pattern, Fibonacci values/labels, and position lock. No existing
ChartScreen drawing keys or formats are read or overwritten. Missing timestamps
fail the entire operation: load the original candles before retrying. Prices are
never snapped to substitute bars. TradeLab does not ingest saved drawings in
Replay, synthetic or private fixtures, or account-unbound cTrader views.

Linux evidence uses the secure-storage plugin mock and real pane remount,
not a physical Android keychain or durability claim. The original revision
`3deaf5c9c81e53a78829fc0f64ee3b2ed3f0f144` fails both independent Arabic and
English touch paths at the missing Save row. Candidate paths verify canceled
drag rollback, save and restore after app widget recreation, provider-scope
controls disabled when not supplied, unrevealed timestamp rejection and symbol
isolation; a separate codec test round-trips every current drawing tool.
Optional screenshot capture uses `TRADELAB_PINE_SHELF_RENDER` and complete
Noto fonts via `TRADELAB_PINE_SHELF_FONT_DIR`.
