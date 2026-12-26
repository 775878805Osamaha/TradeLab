# Strategy Tester: confirmed trade outcomes by direction

The overview opens an Arabic/English All / Long / Short breakdown of the
already admitted closed-trade receipt prefix. It does not recompute fills,
place orders, read account holdings, or infer the closed trade direction
from buy/sell order sides. Rewinding replaces the report with the shorter
verified prefix, including empty directional groups when appropriate.

The panel shows exact-decimal realized net P&L, closed trade count, wins,
losses and flats, positive closed-trade net total, loss magnitude, and the
ratio of those **net** totals. A no-loss ratio is unavailable. A receipt
missing any closed-trade direction keeps its existing report but cannot
produce a directional breakdown. These are candle-close simulation outputs
and are not TradingView's gross-factor or intrabar drawdown metrics.

Reference for the direction-separated presentation:
[TradingView Performance Summary](https://www.tradingview.com/support/solutions/43000681683-performance-summary-tab/).
A Linux Flutter test runs a controlled mixed-direction Pine strategy through
the native gateway and verifies All/Long/Short values before and after
rewinding. It can save an Arabic PNG with `TRADELAB_DIRECTION_REPORT_RENDER`.
This fixture is synthetic price data and is not an Android or reference
equivalence test.
