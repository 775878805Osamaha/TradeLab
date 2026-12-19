# Witnessed Spot volume in Preview

The optional read-only Volume Footprint mode belongs to the same 1,000-trade
Binance Spot window as the observed Range and Traditional Renko modes. Each
price group sums actual base-asset trade quantities as exact decimal integers.
The [Binance maker flag](https://developers.binance.com/en/docs/products/spot/faqs/spot_glossary)
identifies the passive side: buyer-as-maker is sell aggression; otherwise the
buyer initiates. This is not a quote or order-book inference.

A bucket has to be bracketed on both sides by contiguous source trades. The
right-side witness must already be revealed before its volume can enter the
view. Empty buckets and potentially incomplete edges are not drawn. Available
intervals are 250ms, 500ms, 1s, 2s, 5s and 10s with a bounded number of ticks per
price group. If the public snapshot cannot prove a complete interval, do not
fill it from bar volume, synthesize ticks, or pretend to know its bid/ask
spread. This is not a full provider history or a live volume stream.

For a real public BTCUSDT fixture captured with the Dart client, an independent
exact-decimal check verified the selected one-second bucket: 175 consecutive
trades, buy 1.02024 BTC, sell 0.53829 BTC, delta +0.48195 BTC. The next observed
trade supplied the right boundary. Neither chart pixels nor source selection
establish TradingView's classification or Android rendering parity.


## Volume Candles

A sibling read-only chart uses the same exact witnessed interval partition.
It takes open and close from the first and last trade and high/low from
observed prints in that interval. Body width increases linearly from 18% to
86% of a slot based on total base-asset quantity relative to the visible
peak; that scaling is an explicit TradeLab convention. Selecting a candle
shows its exact OHLC, volume, opening UTC, trade bounds and the right-side
witness. A true trade interval is required; empty and incomplete periods
are never replaced by off-screen or synthetic candles.

### Contiguous cumulative volume delta

The selected witnessed interval also reports cumulative base-asset buy
aggression minus sell aggression for the contiguous, populated run ending
there. The readout shows the origin trade ID and interval count; it is not
a full-session or rolling-market total. A gap in time or print ordinals
resets the run and the readout labels the restart, even when the trade IDs
on either side of skipped empty time are consecutive. Nothing after the selected interval, including its closing
witness print, contributes. A hidden right witness or an address from a
different projection returns no result. The sum uses exact admitted decimal
units, independent of price-band grouping. No quote, order book, derivative
liquidation, open interest or other unobserved field is inferred.
