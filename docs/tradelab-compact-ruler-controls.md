# Compact Preview chart: independent ruler controls

The Preview chart keeps its existing touch recognizer. The price and time
rulers also expose separate Arabic and English accessibility actions and
keyboard focus. The price ruler uses Up/Down, the time ruler uses Right/Left,
and Home resets the focused scale. Touching the lower-right gutter twice does
not change either scale. Double-tapping the time ruler resets the horizontal
viewport without discarding a manual price scale. Double-tapping the price
ruler restores automatic pricing without changing horizontal zoom or scroll.
The plot's full-reset gesture is unchanged.

Accessibility and keyboard operations use the existing center-anchored
viewport transforms and cannot compete with an in-progress touch sequence,
running drawing placement, hidden tab or inactive app. Accessibility nodes
are confined to the two non-overlapping ruler regions.

## Functional evidence

- Baseline `b9b5fd89`: the same two new widget tests fail. The lower-right
  gutter resets the chart, and separate Compact Preview ruler semantics
  cannot be found.
- Candidate (Linux Flutter 3.50.3): two new tests pass, covering both axes,
  the gutter, full plot reset, localized semantics, and key traversal.
  Seven chart and gesture suites passed 26 tests (2 opt-in native chart
  journey tests were not enabled in that run).
- The range verification workflow now runs the ruler tests separately.

This is Flutter widget and input evidence, not matched Samsung/TradingView
pixel, display FPS, physical TalkBack or touch-to-present evidence. No APK
was built.

Resetting just the time ruler restores its default candle spacing without
jumping from a historical window to the initial position. A historical
view retains the candle under the plot center when the loaded bounds allow
it; a chart at the latest edge still follows its newest available candle.
Custom price scaling is unaffected. The separate full-chart reset still
returns to the initial position.
