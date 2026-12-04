# AHV10 indexed capture (V2, historical only)

The previous owner export `pine-logs-AHV10 (3).csv` contains 221 rows, all signal rows (139 BUY, 82 SELL), and no one-hour adjacent pair. It is not a continuous reference. Do not reconstruct missing candles. Pine Logs retains at most 10,000 historical messages: https://www.tradingview.com/pine-script-docs/writing/debugging/

## Export

1. Open `docs/references/ahv10_capture_indexed.pine` in Pine Editor. Use the same standard TVC:GOLD 60 chart, exact strategy Inputs and Properties as the intended reference. Preserve the visible right-hand closed candle; do not pan or change settings between exports.
2. Start with `const int ahv10AuditBatch = 0`. This emits at most 8,000 historical candle rows plus one final metadata row. Clear previous logs, clear search or search only the shared prefix `AHV10_CAPTURE_V2` (disable Whole word and Regex), enable Info, and remove any start-date filter.
3. Export original CSV (English Date,Message header). Each data row has bar_index and all 27 original fields. The metadata row records the first and last historical times, last historical bar index, symbol, timeframe, timezone, type, tick, point value, currency, chart type, visible right time and batch number.
4. If the final metadata last_index is 8000 or greater, increment ONLY ahv10AuditBatch to 1, 2, etc. until every historical bar is captured. Export each batch separately, without changing other settings or chart history. If the market advances or the history/view changes, use a stable closed historical snapshot and re-export all batches. Live-bar parity is not covered.
5. Run `python3 tools/pine/ahv10_indexed_capture.py /tmp/ahv10.json batch0.csv batch1.csv ...` (only supply batches that exist). It requires the first bar index 0, consecutive indices across all batches, exact common metadata, final historical coverage, strictly increasing times, OHLCV validity and original CSV hashes. It converts to the existing 27-field canonical importer shape without using expected strategy fields as runtime inputs.

A complete indexed historical snapshot is NOT a proof of AHV10 parity or of matching Inputs/Properties across exports. Still verify the owner manifest, complete HTF and external-symbol/session context, run the actual audit exporter, compare each layer to its first difference, and compare native trades/statistics/visual outputs separately. Do not infer missing external data, trim warm-up, change production budgets, or merge main.

Pine compilation on TradingView and a real V2 export are required; CI syntax/prefix/validator tests are not TradingView execution.
