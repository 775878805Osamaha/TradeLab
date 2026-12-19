# Traditional close-only Point & Figure in Preview

The chart-type selector opens an isolated, full-screen fixed-box X/O chart on
qualified closed Binance market history. Box size and the reversal count are
editable. The current zero-origin grid and first-close seed are documented
TradeLab policies, not a claim to reproduce TradingView's seed, ATR sizing,
high/low, one-step-back or realtime projected columns.

The exact event tape links a selected synthetic box to its source close and UTC
timestamp. A gap starts a visibly separated sequence. Hidden observations never
resolve selection. The visual board clips to at most 24 columns by 24 price
levels, and stores contiguous runs without materializing individual boxes; the
test for a 900-million-level crossing remains one bounded run. Independent
comparison checks 1,600 closes in nine grid/reversal configurations.

This is a read-only mode. It does not feed synthetic levels to market order
execution, Pine, or Replay; in-app closure preserves the original chart state.
The Linux fixture screenshot is not a matching TradingView or Android capture.
