# Manual Elliott Double and Triple Combo drawings

- **Elliott double combo / تركيب إليوت المزدوج**: pick four chronological original candle/price points: origin `0`, `W`, `X`, `Y`.
- **Elliott triple combo / تركيب إليوت الثلاثي**: pick six points: `0`, `W`, `X`, `Y`, `X`, `Z`. The two X connectors are independent; Accessibility labels distinguish them as X connector 1 and 2. The optional **Dash X connectors** setting distinguishes the legs entering X from normal correction legs without moving points or rewriting their prices.
- The Appearance panel can correct the form without redrawing: four points switch between Correction and Double Combo; six switch between Impulse, Triangle and Triple Combo. The chart reuses exactly the same timestamps, raw prices, order, color, width, lock, and note. Incompatible point counts are not offered. Apply or cancel before returning to the chart. One undo restores the original form and styling. An optional X-only accent is dropped when switching to a form with no X connectors.
- The candidate uses the same chart coordinate transform, handle/hit geometry, v1 symbol/timeframe shelf, and Replay reveal rules as other manual waves. No data is added outside the chosen pivots. There is no projection, trade signal, or automatic detection/validation of the underlying corrections.

The [TradingView manual drawing reference](https://www.tradingview.com/support/solutions/43000653212-elliott-wave-theory-and-tools/#drawing-tools) defines the W·X·Y and W·X·Y·X·Z families. Origin zero, form conversion and connector styling are TradeLab Preview conventions, not claims of TradingView visual parity.

Tests are `preview34_elliott_combos_route_test.dart` and `pine_wave_combo_test.dart`. Visual captures are Flutter/Linux with synthetic candles, not Android evidence.
