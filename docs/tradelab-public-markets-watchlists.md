# Manage local watchlists from Markets

Use the bookmark control on a public Binance Spot pair to add or remove the
literal symbol in Favorites or an existing named local watchlist. The picker
shows the exact admitted symbol and whether each list already contains it.
Closing or pressing Back without an action makes no write.

The operation preserves the active watchlist, Markets search and scroll,
current chart and quote transport. The chosen list is identified by its stable
local ID; a missing or retired list is not replaced by Favorites. The existing
V1 preference format records only literal watchlist membership. Since that
format cannot distinguish source collisions, the operation rejects non-Binance
instruments and any ticker that is not unique in the built-in registry. It is
available only for BTCUSDT and ETHUSDT. It does not save a price, connect an
account, send an order or create a broker watchlist.
