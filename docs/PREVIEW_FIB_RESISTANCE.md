# Fibonacci speed resistance drawings in Preview

The active Preview chart now supports two manual two-anchor drawings (separate from the older standalone chart):

- **Fib speed resistance fan / مروحة مقاومة فيبوناتشي**: a guide plus two independently configurable ray families. A price ray goes through a fraction of the raw price difference at the second bar. A time ray goes through a fraction of the original revealed candle-index distance at the second price. Candle gaps are not interpolated into timestamps. Reverse changes the throwing anchor without changing either original point.
- **Fib speed resistance arcs / أقواس مقاومة فيبوناتشي**: arcs face the first anchor from a center at the second, with radii equal to the chosen fractions of the projected trend-line chord. This is display-space geometry, so perceived circles remain circular and their radii adjust with scale. The editor selects semicircles/full circles, length ratios, guide and reversal. Each curve crosses the original chord at its specified radius. Preview bounds the approximation to at most 96 edges per selected level.

The AR/EN editor supports independently chosen positive ratios (at most 11 distinct levels per family), original two-point edit/drag, ordinary styling/locking, and one Undo per accepted change. The symbol/timeframe v1 shelf uses the app's verified scope and persists exact original candle-open UTCs and raw market prices. Both anchors must be revealed: no projection is drawn into unrevealed data space. Lines and arcs are guide geometry only; they do not forecast future prices or execute orders.

Official behavior references: [TradingView Fib speed resistance fan](https://www.tradingview.com/support/solutions/43000518156-fib-speed-resistance-fan/) and [TradingView Fib speed resistance arcs](https://www.tradingview.com/support/solutions/43000518157-fib-speed-resistance-arcs/). Exact screen geometry, styles and controls are TradeLab Preview implementations, not claims of proprietary or Android parity.

Tests: `preview34_fib_resistance_route_test.dart` (bilingual chart placement, settings, real handle edits and Undo); `pine_fib_resistance_geometry_test.dart` (inverted/log raw price mapping, ordinal time, chord intersections, hit clipping, v1 rejection and causal reveal). Optional screenshots use synthetic candles in Flutter/Linux.
