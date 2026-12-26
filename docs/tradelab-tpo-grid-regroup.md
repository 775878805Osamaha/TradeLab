# Regroup the admitted ETHUSDT TPO profile locally

The existing ETHUSDT Binance Spot chart remains limited to two completed
five-minute UTC blocks. The chart can regroup price rows directly from
its already admitted immutable trade window. This is a whole-exchange-tick
display setting, not a new network request or reinterpretation as volume.
A result beyond the existing 480-row and other existing caps is rejected
without changing the last complete view.

The selected inspected aggregate stays attached to the same block and
original trade price, timestamp, aggregate ID, and source trade IDs. After
a wider band is built, its first proving trade may differ; this is shown
separately rather than replacing the inspected raw price. Each occupied
cell still requires an actual observed trade within that block.

[TradingView's TPO guide](https://www.tradingview.com/support/solutions/43000713306-time-price-opportunity-tpo-indicator/)
documents ticks per row. The TradeLab pilot is explicitly trade-witnessed
and does not claim TradingView parity, a second qualified venue or symbol,
volume allocation, longer intervals, Pine, order or Replay support.
