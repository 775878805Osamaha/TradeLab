# TradingView reference import and first-divergence protocol

## Source files from the owner

Keep the original CSV (UTF-8, optional BOM, original English header Date,Message). Do not translate, change decimal separators, sort, or copy via a translated browser. Send the two Pine Logs exports separately. Keep the original Strategy Tester List of Trades and statistics exports as well; their exact headers, units, timezone and displayed precision will be inspected before canonical conversion.

- AHV10_CAPTURE_V1: time (UTC epoch milliseconds from Pine), haO, haH, haL, haC, trendDir, trendAge, armed, zoneDir, zoneTop, zoneBottom, stopLevel, bullModel, bearModel, setupBull, setupBear, buy, sell, curStop, targetLine, position_size, closedtrades. Exactly 22 fields after prefix. Boolean tokens true/false; numeric NaN/na becomes null only for nullable numeric series. Integer values and times must match exactly.
- TLBROKER1|ORDER: mode, requestBar, time, minTick, requestedEntry, requested.
- TLBROKER1|BAR: bar_index, time, open, high, low, close, position_size, closedtrades.
- TLBROKER1|EXIT: mode, requestBar, entryBar, exitBar, requestedEntry, requested, entryPrice, exitPrice, size.
- Mode 0–2 long stop, 3–5 long limit, 6–8 short stop, 9–11 short limit; each .25/.5/.75 tick. ORDER and EXIT matched by requestBar, not mode alone. Full BAR coverage required, all twelve modes must have EXIT evidence; missing/unclosed modes reported. A gap fill is not necessarily the rounding of the requested price. Do not infer a rule solely from filled prices.
- CSV Date is log metadata, not the authoritative bar timestamp. Use time within the message.

## Import and compare

From repository root (Python standard library only):

    python3 tools/pine/tradingview_reference.py import AHV10.csv /tmp/ahv10.json
    python3 tools/pine/tradingview_reference.py import TLBROKER1.csv /tmp/broker.json
    python3 tools/pine/tradingview_reference.py compare /tmp/ahv10.json /tmp/actual/ahv10_actual.json /tmp/ahv10_report.json

Fixture JSON includes raw CSV SHA-256, schema version, source filename, ordered rows. Decimal strings preserve export precision; no rounding. Reports compare each independent layer until its FIRST divergence (time/index, field, reference/actual) then stop that layer. Layers HA, trend, zone, model, signal, exit, broker. Later-layer errors may be consequences of an earlier error, not independent causes. No aggregate differences after first mismatch. An incomplete actual run gives blocked status; a nonzero compare exit code means not accepted. Absolute numerical tolerance 1e-9 (not relative); booleans, integer counters, dates, and null masks exact. No sorting or deduplication of logs. Synthetic unit tests are tooling verification only.

## Actual runtime export

Explicit owner manifest (not an inferred or provisional configuration): symbol, ticker, symbol_type, timeframe, external_symbol, exchange_timezone, min_tick, point_value, point_size, right_visible_bar_time (UTC ms), initial_capital, quantity_type, quantity, process_on_close, commission, slippage, pyramiding, bar_magnifier, calc_on_every_tick, calc_on_order_fills, backtest_fill_limits_assumption, inputs (map of exact titles to overrides). The current supported historical adapter is the existing 5385-bar TLSEC1 TVC:GOLD 60 dataset with OANDA:XAGUSD coverage. The capture must match EVERY time in that dataset, including first bar; no silent trimming, seed reset, or cTrader substitution. If your capture range differs, additional matching OHLC/external data and warm-up are required. AHV10 log alone does not contain raw OHLC, external series, or Properties.

    cd flutter_app
    AHV10_REFERENCE_MANIFEST=/tmp/properties.json AHV10_REFERENCE_JSON=/tmp/ahv10.json AHV10_ACTUAL_DIR=/tmp/actual flutter test test/pine_ahv10_reference_export_manual.dart
    TLBROKER_REFERENCE_JSON=/tmp/broker.json TLBROKER_ACTUAL_JSON=/tmp/broker_actual.json flutter test test/pine_broker_reference_export_manual.dart

These explicit manual tests are not automatic acceptance tests without real evidence; they fail if required inputs are missing. AHV10 audit copies append only up to three observation plots per run in memory to the original source. No original source or simulator modifications; boolean observations mapped exactly 0/1, integer fields checked. Outputs record only completed candles; if the existing emulator blocks fractional exit prices, the test exports the available prefix and reports failure. Trade and stats output is never published as complete after a blocker. TLBROKER runner independently generates request mode and distance from observed close, then calls unchanged emulator; it never uses captured expected fills to simulate. Requires BAR history starting at bar_index=0. It is expected to stop before rounding policy is verified.

## Trade list and statistics

Canonical CSV (one row per closed trade):
trade_number,entry_time,exit_time,entry_price,exit_price,quantity,profit

Times UTC epoch milliseconds, quantity signed (long positive, short negative), profit in verified strategy currency, no open trades. Match sequentially and stop after first mismatch. Native TradingView paired entry/exit exports must be mapped only after inspecting the actual headers and confirming timezone, units, and precision. No fabricated values. Raw native exports may differ by language/export version.

Canonical stats (one row):
total_trades,wins,losses,breakeven,net_profit,gross_profit,gross_loss,profit_factor,win_rate,max_drawdown

gross_loss positive magnitude, profit_factor NaN only if undefined, win_rate percent. Confirm exact metric definitions against the native panel before mapping. Intrabar TradingView max drawdown is not implemented by the current simulator; report missing rather than replacing it with closed-trade points drawdown. Native UI rounded values are not evidence of 1e-9 precision; no invented decimal digits.

    python3 tools/pine/tradingview_reference.py import trades.csv /tmp/trades.json --kind trades
    python3 tools/pine/tradingview_reference.py import stats.csv /tmp/stats.json --kind stats
    python3 tools/pine/tradingview_reference.py compare /tmp/trades.json /tmp/actual/trades_actual.json /tmp/trades_report.json
    python3 tools/pine/tradingview_reference.py compare /tmp/stats.json /tmp/actual/stats_actual.json /tmp/stats_report.json
    python3 tools/pine/tradingview_reference.py compare /tmp/broker.json /tmp/broker_actual.json /tmp/broker_report.json

Do not approve parity or change rounding until real captures and owner Properties are reviewed. No main merge or production deploy.
