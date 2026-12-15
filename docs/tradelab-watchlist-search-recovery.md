# Watchlist search recovery

When a typed query is excluded by Favorites or an instrument category, the
empty state now offers **Search all symbols**. It broadens scope without
clearing the typed query or changing saved favorites and quote ordering. The
matching view displays a result count instead of duplicate table headings.
Very short panes keep the rows visible and expose quote refresh inside the
existing Filter and sort panel. The original symbol callback remains the only
navigation path.

Linux Flutter widget evidence: exact baseline
`94e4cb3e70a02164dd618f35a5a03644ac9fd58f`. In a 360×620 viewport, place ETH in
Favorites and search for BTCUSDT. The baseline action clears the query (four
English/Arabic, light/dark cases reproduce it); the candidate keeps BTCUSDT,
exposes one result, and routes the verified symbol on tap. The same four tests
also verify refresh in a 360×208 pane. Capture mode
`TRADELAB_WATCH_SEARCH_RENDER=<absolute-dir>` emits matching PNGs. Supply
`TRADELAB_WATCH_SEARCH_FONT_DIR` with Noto Sans and Noto Sans Arabic to use full
glyph coverage in screenshot mode. This is not a Samsung Android render or
a TradingView comparison; the in-repo chart screenshot depicts another screen.
