# Strategy Tester execution fee audit

Open **Trades & fills → Fees** in an admitted Strategy Tester result.
The audit shows the UTC boundaries of the confirmed report and the exact
decimal sum of fee amounts charged once per post-fill receipt. The **All,
Buy, Sell** control groups by fill side, not by the direction of a closed
trade. Both an open entry and a position-closing execution can be buy or
sell fills. If side evidence is incomplete, only the all-fill total is shown.

The separate, unfiltered **Fees allocated to all closed trades** block
shows entry and exit allocations from closed-trade receipts, including
partial closing allocations emitted by the engine. It does not add those
allocations to the fill total or subtract them a second time from PnL.
Missing allocation evidence remains unavailable. Neither commission
settings nor slippage are inferred from fill prices, and this is not a
live execution report.

The local real-engine widget witness runs a small controlled Pine strategy
with 1% commission. Five actual simulated fills give 6.45 total, split into
4.28 buy and 2.17 sell. The two closed trades have 4.25 allocated fees.
Rewinding to three candles exposes 3.17 total fill fees and only 2.12 in
closed allocations. The widget proves both Arabic and English and prevents
results from the previous prefix appearing in the rewound view.

Behavioral references: TradingView’s [Strategy Report Overview](https://www.tradingview.com/support/solutions/43000681733-overview-tab/)
shows commission paid and [Strategy properties](https://www.tradingview.com/support/solutions/43000628599-strategy-properties/)
distinguishes commission from configured slippage. This does not claim
TradingView numeric or pixel parity, live quotes, or an Android test.

## Position observations at confirmed closes

**Overview → Positions at observed closes** counts long, short and flat
positions using the native broker's exact signed `post_fill.position.quantity_signed`.
A partial Replay prefix reports only the observations it contains. The
denominator is confirmed closes, not calendar intervals, and a flat close
is known only from an explicit null position. If any confirmed close lacks a valid
quantity, the counts remain unavailable rather than silently dropping that
close. Gaps, intrabar fills, and unequal candle durations do not contribute
to a time-in-market estimate. This is not QuantStats' return-based exposure
metric, trade duration, real brokerage activity, or TradingView parity.
