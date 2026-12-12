# Stage 31: percentage exit quantities

The isolated, single-entry, historical broker accepts named `qty_percent`
on the existing `strategy.exit` shapes, including trailing exits where
their existing shape gates permit them. Explicit `qty` takes precedence;
otherwise a finite positive percentage no greater than 100 is applied to the
initial entry quantity, not the remainder. The existing reservation and
available-quantity caps then apply. A pending fixed-quantity market entry
can provide the not-yet-filled amount for an ordinary bracket.

After a partial fill, the broker derives the initial quantity from the
authenticated closed ledger and current entry. No durable schema or entry
identity change is needed. Margin, diagnostic equity sizing, pyramiding,
and unresolved same-bar entry identity remain excluded for percentage sizing;
existing supported absolute-quantity exits are unaffected. Unnamed
percentage arguments and market `strategy.close` percentage sizing are not
part of this change.

Official references: [TradingView v5 release notes, June 2022](https://www.tradingview.com/pine-script-docs/v5/release-notes/#june-2022)
for initial-quantity semantics and [TradingView strategy manual, partial
and multi-level exits](https://www.tradingview.com/pine-script-docs/concepts/strategies/#partial-and-multi-level-exits)
for explicit quantity precedence and reservation caps. Local differential
tests compare v5 and v6 against explicit quantities after successive partial
fills, and test durable restore, competing reservations and fractional
trailing quantities. The [Pine Logs probe](probes/strategy_percent_exit_stage31.pine)
is prepared for native capture; it does not constitute native evidence.
