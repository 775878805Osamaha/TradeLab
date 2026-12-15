# Fixed entry direction in the offline Pine strategy simulator

A single global standalone `strategy.risk.allow_entry_in` declaration with
a literal `strategy.direction.all`, `.long`, or `.short` limits
`strategy.entry`. Its behavior is independent of its line order. When no
opposite position needs to close, a disallowed market entry produces no
order. When a disallowed market entry is in the opposite direction of an
open position, a market close is scheduled by the existing emulator, for
all position lots without reversal. Generic `strategy.order` is unaffected.
No configuration preserves the prior entry behavior.

This is a bounded offline profile, not full broker parity. Dynamic/multiple
risk declarations and disallowed entries with limit/stop parameters fail
explicitly. The emulator's existing order/reservation restrictions still
apply. No market provider order or account credential is used.

Reference: [TradingView strategies and risk management](https://www.tradingview.com/pine-script-docs/concepts/strategies/#risk-management).
