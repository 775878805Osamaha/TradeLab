# Stage 23: per-entry observability for FIFO/ANY

For Pine v5 and v6, TradeLab's bounded, offline strategy profile now exposes
per-lot `strategy.opentrades` entry ID, execution price/index, signed size
and allocated commission, and closed-trade exit IDs. The index is zero-based
and names the current lot, not an aggregate position. Invalid/out-of-bounds
integer indices and a missing series index return `na`. A closed getter now
looks up one immutable ledger row rather than materializing the entire
closed ledger on every call.

Local evidence covers partial disjoint FIFO vs. ANY closes, long/short, fractional
quantity, entry/exit cost allocation, no pre-fill observation, read-only
snapshots and binary checkpoint resume. Existing order admission, fill timing
and ledger semantics are unmodified. This change does not support all trade
observation functions (time, comment, run-up/drawdown and open profit are not
introduced here) or certify advanced orders.

The relevant native API is documented in
[TradingView v6 strategies](https://www.tradingview.com/pine-script-docs/concepts/strategies/#individual-trade-information)
and
[TradingView v5 strategies](https://www.tradingview.com/pine-script-docs/v5/concepts/strategies/).
Generate a calibration script separately for each dialect, cap and close rule:
`python -m pine_trade_ledger_stage23_probe 6 2 ANY > ledger.pine`, from
`quant_lab`. Capture timestamped Pine Logs on BINANCE:BTCUSDT/5m, keeping the
same pinned Stage 22 candles and options. The independent `O` rows expose the
current open lots; `X` rows expose each new closed lot's exit ID. The generator
does not manufacture or claim any native receipt. Native outputs are still
required to qualify fill attribution and fees on TradingView.
