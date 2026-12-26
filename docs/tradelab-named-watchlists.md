# Named local watchlists (TradeLab Preview)

Tap the watchlist title to open the list switcher. On very short screens the
same control is under Filter and sort, so it does not crowd the symbol search.
Create or rename a list, browse all eligible symbols to star one, and use the
list's empty state to return to browsing. Deleting a named list explicitly
confirms; it does not delete the original favorites or any other list.

Eight named lists are available in this Preview. Lists contain only recognized
market codes and labels stored on the device. Selecting a list scopes search
and membership, not the chart's authenticated market-data capabilities.
Existing favorites, table settings and ordering survive the extension to the
device-local version-1 preferences; malformed collections cannot replace the
original saved favorites. No market history, account details, or secrets get
stored by this feature, and it does not use a cloud service.

[TradingView's Watchlists documentation](https://www.tradingview.com/support/solutions/43000745825-mastering-the-tradingview-watchlists/)
is the reference for opening the switcher from the title and managing named
lists. Verified Flutter/Linux interactions at 320dp Arabic and English do
not establish Android visual parity, TradingView sync, import/export, or
shared lists. Prices are not needed for the switcher to function.
