# Remember the mobile watchlist quote layout

Changing the Watchlist between its separate-column table and compact quote
rail now writes the preference to the same device-local store as favorites.
A new controller restores it asynchronously and the header and rows switch
together. Existing settings without the new field still default to Table.
No symbols, broker credentials, or live quote values are stored by this
change. The existing text-size and narrow-screen fallbacks remain in force.

The selected quote sort column and direction are also restored. Listed
order remains the legacy default, and older or unknown preferences cannot
change it. Unavailable quotes still sort below available quotes in either
direction, and no quote values are added to the preference file.
