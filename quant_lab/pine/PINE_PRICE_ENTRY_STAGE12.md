# Price entries: fixed-quantity next-bar historical profile

The Python broker now integrates the existing isolated price matcher into
the same position, fee, equity and fill ledger used for market strategies.
A **single** flat `strategy.entry()` can be priced as limit, stop or pullback
stop-limit. Submit during evaluation, match subsequently against closed
OHLC, and keep activation state across bars. `strategy.cancel()` and
`strategy.cancel_all()` remove the pending entry without filling it. An
activated stop-limit remains cancelable by the original ID. The recorded
fill still has action `entry`; pending order type, submitted price(s) and
activation bar are separately available through broker snapshots.

Based on [TradingView's price order and broker emulator
documentation](https://www.tradingview.com/pine-script-docs/concepts/strategies/#order-types).
Limit fills never add market-order slippage; reversed opening gaps match
at open only when the price has crossed the order threshold. On an
intrabar leg, levels are matched at the requested grid-aligned price.
Stop slippage is applied in the adverse direction using the configured
tick count. When the inferred high/low order can change an outcome and
distances tie, matching fails transactionally rather than guessing.

This is not a general order emulator: the profile rejects pending
replacement, competing orders, price entries with position already open,
prelinked brackets, stops or standalone limits already marketable at submission, same-trigger-tick
marketable stop-limit orders, price-entry reversal or pyramiding,
off-grid prices, margin, diagnostic equity sizing, and
`process_orders_on_close`. No orders are routed or calculated on
unconfirmed ticks. No existing AHV10 profiles or protective brackets were
relaxed. A Python caller must call `mark_close` before submitting from an
evaluation, as the runtime does.

## Independent native receipt probe

`quant_lab/pine_price_entry_stage12_probe.pine` is a separate original
probe for official TradingView evidence, not a modification to any
projected reference indicator. In TradingView Pine Editor use a
standard chart with a known tick and enough history, choose the exact
evaluation bar's UTC opening time and select the order type and direction.
Properties are fixed in the script (including slippage, commission,
zero margin, no Bar Magnifier and no limit verification). Record symbol,
timeframe, initial loaded bar, inputs, and the declared properties from
the actual run. Capture all `P12ORDER` records using the Pine Logs
download. Run limit/stop/stop-limit and cancel cases separately. Choose
cases with independent certified OHLC; log prices verify the chart but do not
establish parity from self-reported input alone. The native receipt logs
entry time, price, size and commission after a fill, not hidden Pine
broker state or intrabar tick timestamps. A terminal marker validates that
a no-fill run is not just a truncated log.

The checked-in broker tests run synthetic fixtures, not this native
program. Scope native parity to separately executed, archived evidence.

The native JSON-facing API is
`pine_price_entry_native_receipt_stage12.compare_native()`. It accepts raw
`Date,Message` CSV bytes, metadata and order inputs supplied independently
by the caller, and independent `ChartBar` objects. It checks the complete
ordered log (including cancellations and terminal marker), then returns
every per-bar discrepancy instead of choosing matching cases after the
fact. The native entry timestamp is compared to its expected candle
interval, reflecting that this local OHLC matcher cannot prove an exact
intrabar epoch. The independently declared source/Inputs/properties
remain part of the evidence bundle. Its local tests use purpose-built
synthetic logs, not claimed captures.
