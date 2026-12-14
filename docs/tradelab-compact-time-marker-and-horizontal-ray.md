# Compact drawing tools: vertical marker and horizontal ray

The Drawing tools panel now offers a vertical line and a horizontal ray in
Arabic and English. Each is placed with one tap on the chart. They use the
same revealed-candle and price projection as the other drawings, and the
Preview toolbar draws their icons with its own vector painter.

- The vertical marker follows an existing candle timestamp and can be moved
  horizontally from its handle or body. Its placement does not depend on a
  display price; vertical motion does not change its timestamp.
- A horizontal ray starts at a candle/price anchor and extends to the right
  plot edge. Its projected segment, not an infinite horizontal line, owns
  selection. Movement uses the chart's actual scale, including log/invert.
  The visible ray can remain when its anchor scrolls off left, but it leaves
  no fake handle at that edge.
- A reused drawing projection serves painting, hit testing, and handles.
  Unrevealed timestamps cannot generate geometry; canceled edits restore
  the original anchor, and Undo restores committed edits. The existing
  session-local drawing model and 64-drawing budget are unchanged.

Seven focused suites passed **33/33 on Linux Flutter**, including distinct
live widget placement/selection/drag/undo, offscreen and Replay-prefix
geometry, old and cached projection equivalence, owned glyph rendering,
ruler/gesture regression, and compact RTL/LTR toolbar checks.

This is functional Flutter evidence. It does not qualify physical Android
touch, match TradingView captures, change device performance estimates, or
persist a new app layout format. No APK was built.

## Position lock

Drawing style now has a reversible Lock/Unlock drawing position action in
English and Arabic, guarded by existing view/edit capabilities. A locked
drawing stays selectable and styleable, but hides move handles and lets drag
on its body pan the chart. Both lock transitions participate in the existing
undo/redo history. This is a session-local editing feature, not a security
permission or a persistent layout change. The revised drawing widget
journey and two existing drawing suites passed 22/22 in Linux Flutter.
