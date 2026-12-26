# Batch 04B: Paper Desk portfolio and journal

The Quant Desk's Paper Execution route now opens a local Portfolio panel without
asking for a report or JSON. The panel shows journal cash (not free collateral),
realized P&L, UTC-day realized P&L, unrealized P&L, equity, gross exposure and
drawdown since the observed high-water mark in USD. It shows each open paper
position, its entry and mark, and the UTC time of the valuation. If a required
mark is unavailable, a partial snapshot names the affected symbols and omits
equity, aggregate unrealized P&L, exposure and drawdown; retained accounting
facts are still visible. Refresh replaces the old snapshot instead of implying
it is fresh. Valuation does not depend on an AI provider.

The Paper Execution Desk advertises the shared local stop for new app paper
positions and keeps exits available when halted. The existing stop/target
checks are still on demand; the UI does not imply a persistent background job.
A partial close is separately confirmed by the user and restricted to the
remaining simulated position, using the engine's qualified bid and available
size. Within the same visit an ambiguous failure retains the operation ID and
quantity; refreshing the journal is required before attempting to resolve it.
On route/app restart, inspect the durable journal before starting another
reduction; the UI does not automatically resubmit an operation.

The ticket list uses a chronological cursor with the ticket ID as a tiebreaker.
The Desk holds one 50-ticket page at a time and can return to the latest page.
Paging does not delete any persisted records.

The Arabic and English evidence tests use the app's Flutter widgets and
SQLite engine with explicitly injected BTCUSDT quotes to reproduce accepted,
rejected, marked, missing-mark, halted, partially closed and restored states.
These tests do not demonstrate Binance availability, autonomous execution or
physical Samsung Android performance.
