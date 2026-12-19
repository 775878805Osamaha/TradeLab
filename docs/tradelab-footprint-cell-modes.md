# Witnessed Volume Footprint: cell modes and Point of Control

The existing read-only Binance Spot individual-trade view now displays
buy/sell side profiles, total base-asset quantity, or signed buy-minus-sell
delta. Every mode reads the same admitted interval and price-band quantities.
The Point of Control is the band with the largest combined base quantity;
the lower price wins an exact tie. The bar magnitude is display-only and
is scaled to the maximum magnitude for the selected mode, never used in
the exact decimal labels or recomputed from candle volume.

[TradingView's reference](https://www.tradingview.com/support/solutions/43000726164-volume-footprint-charts-a-complete-guide/)
describes Total/Delta and Point of Control. TradeLab uses Binance's witness
of the aggressor side, not a rising/falling intrabar estimate. No new data
source, future interval, estimated tick, value area, imbalance or trading
behavior is introduced. The venue and right-boundary raw trade witness do
not change when toggling these modes.

Diagonal volume markers are optional and are based only on two neighboring
observed bands in the admitted interval. Compare the upper band's buy volume
with the lower band's sell volume. Mark the larger side only when its exact
base-asset units exceed the other side times the selected threshold
(200%, 300% or 500%). Equality does not qualify; do not construct levels across
gaps or make an infinite ratio from a zero side. This is deliberately a
positive-witness subset, not a claim of TradingView chart parity. See
[TradingView's imbalance definition](https://www.tradingview.com/support/solutions/43000726164-volume-footprint-charts-a-complete-guide/#imbalance-detection).
