# Anchored VWAP

In a qualifying Binance Spot chart or its Bar Replay, open **Drawing tools →
Anchored VWAP** and select a revealed candle. Move the single handle to change
the anchor; the touched height does not enter the calculation. The original
weighted price source can be HLC3 (default), Close, Open, High, Low, HL2 or
OHLC4. Stroke, source, note, selection, visibility and undo use the existing
drawing controls; only the anchor and settings are saved, never results.

The [official TradingView drawing guide](https://www.tradingview.com/support/solutions/43000669764-anchored-vwap-drawing-tool/)
describes the single selected anchor. Its
[official drawing configuration](https://www.tradingview.com/charting-library-docs/latest/api/interfaces/Charting_Library.AnchoredvwapLineToolOverrides/)
documents HLC3 as the default. TradeLab computes cumulative
`Σ(raw_price × traded_volume) / Σ(traded_volume)` from that candle to the
revealed cutoff. The renderer applies the active linear/log/inverted transform
after the raw calculation. No optional bands or platform parity is claimed.

Only the actual Binance Spot chart binding provides traded base-volume
provenance. cTrader tick volume, local/imported or synthetic samples, injected
loaders and unconfirmed bars do not enable the tool in the app. An actual zero
volume contributes no weight; no AVWAP exists before the first positive weight.
Unknown, invalid, or missing volume halts the qualified curve without bridging
the gap. A visible cutoff and object status identify the issue. More than
8,192 revealed bars after the anchor fails closed rather than silently
re-anchoring or truncating an oversized interval. Rewind removes unread data
from the model; a future anchor is not rendered or selectable.

The independent oracle uses HLC3 11 and 18 with weights 2 and 3, yielding 15.2,
then checks hold on real zero, termination at absent volume, and no future
contribution. Reproducible Flutter/Linux captures use
`TRADELAB_AVWAP_RENDER` and `TRADELAB_AVWAP_FONT_DIR`. The tests are not native
Android acceptance and make no live-market performance claim.
