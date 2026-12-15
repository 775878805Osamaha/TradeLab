# Heikin-Ashi workspace source fence

The Preview's Heikin-Ashi mode smooths only the currently revealed candle
prefix. TradeLab's first candle is seeded from (raw open + raw close)/2;
following opens use the previous synthetic open/close and the new synthetic
close is the mean of raw OHLC. See the
[TradingView method description](https://www.tradingview.com/support/solutions/43000619436-understanding-heikin-ashi-charts/).
This document records a TradeLab behavior, not exact TradingView/Android
parity.

- The top strip separately shows the latest revealed **market close** (or
  **market last** when still forming) and the **calculated HA close**. It does
  not change the existing raw crosshair OHLC/volume or price ruler.
- Market candles/timestamps, Pine run payload, and authenticated broker fill
  receipts remain raw. The display scale and candles can change; the native
  indicator values and raw execution prices do not. The existing gesture-pane
  state remains mounted when chart style changes.
- The memo checks the exact retained candle identities. A test with 2,000
  bars recalculates **one** HA candle on validated append, **zero** on rewind
  to an already computed prefix, and **one** when replacing a single terminal
  candle after a rewind. The previous painter views remain unchanged.
  Prepending or correcting a prior candle recalculates the affected suffix.
  Older computed bars are retained only up to **4,096**; larger admitted inputs
  still display in full via an ephemeral transform. These are counted
  computations, not device frame time or measured Android latency.

## Linux verification

The native CPython/C-backed Pine fixture applies a configured raw close
offset of 3, then fills a long order on the next observed raw open at **109**.
Switching chart style leaves that fill and projected indicator bar unchanged:
last raw close **118**, HA close **114**, configured Pine plot **121** (not
117). Historical input for this witness is explicitly synthetic and not a
private strategy, a live deal or a claim about a market fill. The live-forming
replacement and Replay rewind widget tests also independently validate
separate labels and causal fill filtering at the revealed boundary.
