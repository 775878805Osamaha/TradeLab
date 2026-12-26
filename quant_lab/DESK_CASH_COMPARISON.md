# Quant Desk cash-constrained comparison (04D)

This is a new development-only receipt, `tradelab.quant.desk-cash-spot.v2`. It
does not upgrade or overwrite the 04C fixed-quantity comparison. The original
Pine backtest against the owner's selected source also stays independent.
Cash v2 uses the fixed EMA strategy family and the existing Pine runtime for
closed-bar intents. The simulator is only a bounded, single-asset, long-only
Spot accounting model, not the production paper execution path, a generic
Pine broker, or real-trading qualification. No holdout is opened.

## Execution contract

- An intent finalizes on candle close and becomes fillable only at the next
  open. Adverse tick rounding and a pinned one-tick slippage assumption model
  execution. The order is sized from 95% of available cash, incl. 0.1% fee
  charged in quote currency, rounded down to the configured quantity step.
  Shorts, leverage, borrow and spending beyond the quote balance are absent.
- Minimum notional is checked after rounding on both sides. Insufficient
  balance, nonpositive slipped price, too-low notional and a missing next-open
  each get explicit records; no invented fill. There is no partial market
  matching or model of spread, exchange queue priority or fee discounts.
- BTC/ETH quantity steps and minimum notional are explicit research assumptions
  (0.00001/0.0001 and 5 quote units), not a claim about historical
  exchangeInfo. The price tick comes from the admitted archive manifest. The
  open lot is marked to last TradeLab close, not force-liquidated.
- The exact persisted ledgers include fill price, size, both costs and cash
  reconciliation; lot-linked trade results; explicit order rejections; and all
  close-grid equity, cash, units and decline from peak measurements. Metrics
  with insufficient variance, downside observations or losses are unavailable,
  not zero. Sharpe/Sortino assume zero risk-free and explicit 365-day factor.
- The common three-arm comparison, expanding training refits, five-bar
  embargo, one/two-times fee+slippage sensitivity and seeded 8-bar block
  bootstrap are bounded development diagnostics. Monte Carlo resamples the
  same baseline development forward returns; it is not independent
  validation or forecast. A policy with no eligible window abstains, and
  zero fills must not be interpreted as evidence of a better strategy.
- No optional library is invoked to create an immutable cash receipt. The
  independent `verify_quantstats_equity` check reuses the existing pinned
  QuantStats adapter over exactly the persisted cash equity (including the
  initial account point). CI's existing QuantStats profile verifies this path.
  Availability is explicit; no report, result or mobile run is fabricated
  when that package is missing. VectorBT and Freqtrade are not executed: their
  existing profiles differ in sizing or terminal execution rules. No comparison
  with three independent engines is asserted.

The existing Desk bridge exposes an explicit `cash_start`, `cash_read`,
`cash_pause` flow and a capped `cash_ledger` page endpoint (max 32 rows).
Only a validated completed app job may start v2. Interrupted work becomes
paused and may be explicitly restarted; a completed immutable report reopens
without rerun. One research worker lease is shared with older operations,
and the report index/ledgers are bounded and digest-verified. All responses are
research-only; no execution capability is minted. No output is a real order.

Run `python -m unittest -v test_desk_cash_comparison` from `quant_lab`.
Set `TRADELAB_04D_PUBLIC_ARCHIVE` to the exact 04C official January 2025
BTCUSDT hourly archive to also exercise 744 real Spot candles, and optionally
`TRADELAB_04D_CASH_WITNESS` to export its complete report and ledgers. The
fixture test authenticates the archive SHA-256 before reading the CSV. It
never reads another tape or network endpoint.
