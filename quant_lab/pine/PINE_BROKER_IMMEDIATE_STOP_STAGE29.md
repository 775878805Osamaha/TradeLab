# Stage 29: already-triggered standalone stop-market entry

The isolated historical broker now supports a **new** standalone
`strategy.entry(stop=...)` when its stop is strictly better than the confirmed
submission close (below it for a buy, above it for a sell). The trigger becomes
durable at that close; no earlier prices on the submission bar may fill or
retroactively trigger it. Without close processing, the market instruction fills
on the next open even if the market gaps back behind its old trigger. With the
explicit close-processing option, it fills on that confirmed close. Both paths
use the actual fill tick plus configured adverse tick slippage, then the normal
fee ledger. No new Replay field is needed: a standalone stop's existing
`activated_bar` slot is valid only at its own submission bar.

Scope is flat, fixed-quantity, historical, standalone and offline. Equal-price
submission, already-activated amendments, competitive orders, ill-formed
unconfirmed price observations, and unknown intrabar or live semantics are not
promoted by this change. Stage 28's strictly passive stop-limit child keeps its
separate code path. No strategy code, existing data fixtures, or execution
policy defaults are modified.

The TradingView strategy manual describes the immediate activation of
better-priced stops and historical processing ticks
([v6](https://www.tradingview.com/pine-script-docs/concepts/strategies/),
[v5](https://www.tradingview.com/pine-script-docs/v5/concepts/strategies/)).
In an actual TradingView v6 probe on standard BINANCE:BTCUSDT 5m bars (UTC,
2026-12-07), the confirmed 00:00 close was 46,483.24 and the new buy stop was
46,483.23. At 00:05 the next open was 46,484.15; the Pine log recorded order
E29 at 46,484.20 with five ticks of slippage, quantity 1.5 and commission
69.726 at displayed precision. The test reproduces these observations. The
next open was already beyond the stop, so **it does not independently establish
the gap-back, standalone close-processing, short, or v5 behavior**. Those
cases are locally tested against literal separate OHLC scenarios (including
a later bar entirely behind the former stop) and persisted causal Replay
round-trips in both dialects. Fresh v5 execution and new visual captures were
not available after the browser renderer crashed.

The reproducible source is [the Stage 29 probe](probes/strategy_immediate_stop_market_stage29.pine).
