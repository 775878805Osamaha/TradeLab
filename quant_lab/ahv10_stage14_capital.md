# AHV10 scoped capital held and terminal maximum drawdown

This diagnostic does not change either frozen corpus, alter execution, or
override the Stage 13 chart-vintage blocker. It assumes the pinned report
profile only: full USD collateral, unit point value, one open trade, no
pyramiding, zero fees and slippage. Capital held is the remaining open
entry cost basis, not mark-to-market margin.

The 11,481 native bar evaluations satisfy
`capital_held = abs(position_size) × position_avg_price` when open and
`0` when flat. The independent frozen local reconstruction agrees on
11,454 evaluations. The other 27 are one contiguous position (indices
4045–4071). At the first affected evaluation, the preceding close entry
uses a chart close revised upward by 0.01 and the same 3.1 units, which
accounts for the 0.031 discrepancy. The raw native chart still differs
on 112 bars; this does not prove full-state or intrabar parity.

The locked local OHLC/ledger reconstructs terminal maximum drawdown as
1,835.99630 USD. The append-only native observer gives 1,835.9962999999989
USD and the independent Strategy Tester workbook displays 1,836 USD.
These match within the respective exact and display tolerances. Native
maximum drawdown is checked for nondecrease, but the inaccessible native
intrabar equity path and per-evaluation reconstructed maximum-drawdown
series are not claimed to match. Closed-leg, closing-equity, and terminal
intrabar maximum drawdown remain distinct metrics.

Run with the scoped accepted local extended receipt plus the observer
from the same current runtime and the pinned raw native logs:

```sh
python quant_lab/ahv10_capital_drawdown.py \
  --observer /private/local-observer.json \
  --extended /private/accepted-extended.json \
  --native /private/native-logs.csv \
  --fixtures /private/original --extension /private/extension \
  --private-output /private-receipts/capital-dd.json \
  --ledger-output /private-receipts/execution-ledger.json
```

The optional private ledger is the *local* verified historical execution:
238 closed legs, 461 fills and 15 margin records. The close rows are
anchored to the native workbook by the existing extended acceptance
gate; this export is not a native pending-order book. The files must be
new and outside the checkout and immutable fixture roots.

References: [TradingView strategies and margin](https://www.tradingview.com/pine-script-docs/concepts/strategies/)
and [Strategy Tester intrabar maximum drawdown](https://www.tradingview.com/support/solutions/43000681690/).
