# Traditional Kagi in Engineering Preview

[TradingView's description](https://www.tradingview.com/support/solutions/43000502272-learn-to-use-kagi-charts/)
defines the Traditional calculation as a user-set absolute reversal and
describes green rising and red falling paths joined by shoulders and waists.

TradeLab implements that close-based Traditional profile on qualified,
confirmed Binance chart windows only. Every selection resolves to its exact
original candle close and UTC timestamp through the scoped market event tape.
Missing time ranges visibly interrupt (rather than fabricate) a Kagi path.
The event axis and zoom operate on directional legs; returning to the main
chart preserves its state. Amounts accept Arabic or ASCII decimal input,
then show the accepted normalized value.

The public synthetic fixtures compare an independent batch oracle across
1,400 closes and four reversal sizes. They cover exact threshold equality,
gaps, warm-up, bounded causal reveal, chart routing, invalid input and
crosshair. Percentage/ATR sizing, projected lines, live market data, Pine,
paper trading, drawing and Replay integration are not in this isolated mode.
Linux widget captures do not establish TradingView or Android parity.
