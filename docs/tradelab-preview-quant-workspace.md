# Quant research workspace

Start on BTCUSDT or ETHUSDT, choose 5m or 15m, then use Chart actions →
Market comparison → Confirm peer → Window research → **Add to research lab**.
Settings → **Quant research lab** opens the session shelf. Select a single
window, show both, or remove either. A third window is refused until the user
removes one. Re-adding an identical qualified timeframe and UTC span does not
replace or duplicate it. Both cards show their own scope, and their return
statistics must not be compared as if the spans were identical.

The shelf receives a summary only from the admitted public Binance Spot
paired-window route. It holds no raw bars, strategies, broker identities,
account data or secrets and has no background tasks, network requests or
persistence. Statistics are UTC and use the existing paired-window native
Flutter calculations. Closing the app clears the session shelf. It is not an
AI evaluation, trading system, forecast, or live VectorBT/Freqtrade integration.

Flutter/Linux verifies the actual shell journey at 240dp and 1.25 text scale
in Arabic/dark and English/light. Optional screenshot verification uses the
already documented official [Binance historical witnesses](tradelab-preview-market-compare.md)
for 5m and 15m and the actual shelf. This does not establish Android behavior
or any TradingView pixel match.

## Saved historical reports

The two-window research shelf remains session-only. To keep one summary
across app restarts, explicitly choose **Save report on device** from a
qualified window, then use **Saved reports on this device** to browse,
inspect or delete it. A saved report states the exact first and last closed
candle UTC, local pin UTC, sample count, historical log returns and Pearson
correlation. It is immutable, not refreshed or represented as a live quote.

The local secure-storage envelope is versioned and limited to eight reports
and 8,192 serialized characters. It contains only the fixed public Binance
Spot BTCUSDT/ETHUSDT scope and finite scalar window summaries. Unknown schemas,
malformed records and impossible pin chronology fail closed without silent deletion or replacement.
A moved device clock can make saved reports temporarily unavailable; their
timestamps are never silently corrected. No candle payload, private
strategies, broker account, session credentials,
cloud persistence or background task is included.
