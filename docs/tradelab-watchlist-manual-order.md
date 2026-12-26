# Manually order a named Watchlist

From Watchlists, open the active named list's management menu and choose
**Reorder symbols**. Move an existing row up or down, then save or cancel.
Manual order applies to this collection's Listed view; alphabetical,
price and change sorting still override it. Newly added symbols go at the
end of an already manually ordered list. An unnamed Favorites list and all
other named collections are untouched.

A draft is a bounded permutation of the existing codes, not a watchlist
membership change. It saves through the existing device-local preferences
schema only if the active collection and its preference revision are still
the ones originally witnessed. A concurrently changed/deleted collection,
invalid permutation, or a repeated old draft cannot write. Cancelling or
saving an unchanged order does not write. No prices, provider credentials,
chart data or account actions enter the workflow.
