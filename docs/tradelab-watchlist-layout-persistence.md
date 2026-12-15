# Remember the mobile watchlist quote layout

Changing the Watchlist between its separate-column table and compact quote
rail now writes the preference to the same device-local store as favorites.
A new controller restores it asynchronously and the header and rows switch
together. Existing settings without the new field still default to Table.
No symbols, broker credentials, or live quote values are stored by this
change. The existing text-size and narrow-screen fallbacks remain in force.
