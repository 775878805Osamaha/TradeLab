# Copy a verified Strategy Tester ledger page

The closed-trade and fill ledgers can copy their currently displayed page
as CSV. The button is explicit, unavailable with an empty result, and uses
only the rows in the verified receipt already rendered. Active filters,
tracing, page order, and the selected Replay prefix still apply. The CSV
does not include future or unrevealed receipts, script source, counterparties,
account identifiers, or broker credentials; the clipboard is local and no
upload or link is created.

The export preserves exact prices, quantities, fees and net P&L in decimal
text, including negative amounts. Time fields identify the UTC **source
candle open**, not a guessed intra-candle fill timestamp. Order IDs are
escaped as text and formula-like prefixes are neutralized. Optional absence
is marked by an empty cell rather than an invented price or amount.

Reference for separate report/ledger downloads:
[TradingView strategy export](https://www.tradingview.com/support/solutions/43000613680-how-to-export-strategy-data/).
The Flutter test opens the real local Strategy Tester, applies the buy-side
filter, and asserts the exact CSV write through a local clipboard fixture,
including the reported candle time. The test uses modeled candles and
actual simulated fills, not a live account.
