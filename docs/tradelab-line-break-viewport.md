# Preview Line Break: visible price scale and exact selection

The [TradingView Line Break reference](https://www.tradingview.com/support/solutions/43000502273-introduction-to-line-break-charts/)
describes building lines from confirmed market closes and comparing prior lines.
This work does not change TradeLab's calculation or claim TradingView parity.
It changes the closed-history-only event view.

- The axis now uses the minimum/maximum of the lines intersecting the viewport.
  Offscreen extremes no longer compress the current plot. Painting iterates
  only over those intersecting events; the retained limit remains 480.
- A tap pins the exact market-source ordinal and UTC. A lookback change that
  retains the event centers it; if that close does not emit a line, the selected
  market price is not replaced with a later one. Returning to an eligible
  lookback restores the exact market close.
- When merely following the default newest event with no explicit inspection,
  a different revealed prefix may choose its latest available visible event.
  Orders, Pine, drawings and Replay remain unavailable inside this view.

Linux deterministic test: latest viewport top 619 and bottom above 590,
oldest retained viewport bottom 139 and top below 160 on the same 519-line
fixture. This is a scale correctness witness, not device throughput evidence.
Test with `flutter test --no-pub test/confirmed_line_break_test.dart
test/causal_market_event_tape_test.dart`. Optional capture path:
`TRADELAB_LINE_BREAK_EVIDENCE`.
