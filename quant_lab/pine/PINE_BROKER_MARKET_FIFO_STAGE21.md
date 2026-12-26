# Stage 21: market-only pyramiding and FIFO

The offline emulator adds a bounded profile for explicit `pyramiding=2..8`.
This implements the scoped behavior described in the [official TradingView
FIFO and market order documentation](https://www.tradingview.com/pine-script-docs/concepts/strategies/#closing-a-market-position).
This is not a claim that TradingView native parity has been verified.

- One same-direction market admission per evaluation, on next open or the
  supported extra close tick. Admission respects the configured cap, including
  repeated and distinct entry IDs. Individual lots carry their prices, fees
  and opening bars. Position size/average, open-trade count and unrealized P&L
  are derived from the lots.
- A close's ID selects the linked size; the actual closed rows consume the
  oldest lots by default. A single market fill can yield several closed rows.
  Commission and realized P&L are allocated per closed lot. Close-all remains
  one simulated market transaction.
- Includes signed Replay state restoration, standalone stdio worker contract
  checks, negative-path rejection, and normal processing after a rejected
  request. The default legacy strategy retains the single-position ledger.
- Explicitly refuses price-based orders/exits in this profile, reversals,
  competing orders in one calculation, margin/equity sizing, non-FIFO ANY,
  intrabar strategy recalculation and Bar Magnifier. No real broker access.
- Native positive and ANY negative/control Pine sources plus a strict
  comparator are provided. They are not counted as successfully executed
  without separately captured original native logs. Comparator inputs are the
  unchanged market archive and a matching timestamped Pine Logs CSV:
  `python quant_lab/pine_pyramiding_stage21_receipt.py MARKET NATIVE_LOGS`.
