# Manual Elliott wave drawings

TradeLab Preview provides three hand-placed, chronological chart annotations:

| Tool | Labels | Required points |
| --- | --- | --- |
| Elliott impulse wave / موجة إليوت الدافعة | 0–1–2–3–4–5 | 6 |
| Elliott correction wave / موجة إليوت التصحيحية | 0–A–B–C | 4 |
| Elliott triangle wave / مثلث موجات إليوت | 0–A–B–C–D–E | 6 |

Select a tool, then touch each original candle/price point in order. The origin label `0` is a TradeLab Preview convention. Each touch must be on a later revealed candle. The chart shows the next label during placement. Undo removes the previous draft point, and the completed shape is one undoable object. Every pivot can be moved separately; an edit cannot cross the neighboring pivot's time. Dragging an edge moves the wave as one object. Drawing Style controls color, stroke, position lock and labels; Objects and the existing symbol/timeframe v1 shelf apply without any new global storage.

The path connects only user-provided prices at their actual candle-open times. Gaps stay gaps; no elapsed-time interpolation, price projections, automatic Elliott classification, strategy, or orders are generated. Cutoff, clipping, paint, hit tests and accessibility use the same projected points. If any required candle has not been revealed, the whole wave is absent from chart and object selection.

Reference: [TradingView Elliott wave theory and drawing tools](https://www.tradingview.com/support/solutions/43000653212-elliott-wave-theory-and-tools/#drawing-tools). This change implements the manual five-, three-, and five-leg tools, not the TradingView indicator, visual match, theory checks, or wave-degree presets. See [manual Double and Triple Combo](PREVIEW_ELLIOTT_COMBOS.md) for the related tools.

Tests: `preview34_elliott_route_test.dart` uses both locales and real tap/handle input on the 390 dp chart; `pine_wave_geometry_test.dart` checks the raw-coordinate model on an inverted logarithmic scale and strict v1 restoration/replay cutoff. Any captured imagery comes from a Linux widget-rendered chart with synthetic candles.
