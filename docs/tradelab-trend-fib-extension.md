# Trend-based Fib Extension

The [official TradingView feature description](https://www.tradingview.com/support/solutions/43000518137-trend-based-fib-extension-drawing-tool/)
uses three points: the start and end of a move, then the end of its correction.
TradeLab adds this as a separate drawing alongside the existing Fib
Retracement; it does not claim full TradingView parity.

Place **A** at the start, **B** at the end, and **C** at the projection basis.
TradeLab computes each level in raw price as `C + (B−A) × ratio`.
**Reverse** changes the signed wave direction. Changing log/inverted chart
scales changes only the screen transform; geometric log-derived levels are
not implemented. Each of the three handles is independently editable.
Drag the painted levels, fill (if enabled) or visible wave guide to move the
whole drawing. The first/second points must differ in time and price.

Extension defaults: 0%, 61.8%, 100%, 161.8%, 200%, 261.8%, and 423.6%.
Each of seven slots supports a custom ratio/name and independent visibility,
with ascending distinct values. Arabic-Indic numerals work in Percent input.
The Appearance sheet can independently reverse the wave, toggle the two-part
guide, or hide the raw price part of labels. Visible non-overlapping level
labels are available to assistive technology when the drawing is selected.

All anchors must be in the revealed tape. Rays end at the last revealed candle;
if the basis itself is on that candle, labels/handles remain available
without inventing future price bars. Undo, style, visibility and the
version-one Spot shelf use the same boundaries as existing drawings.
No legacy retracement defaults or existing records change.

Linux Flutter before/after evidence is against reviewed tree
`fecd70e251bf77a82e4e01e96c721ed07f1b79b5` (local `fc8fcc0`).
Use `TRADELAB_FIB_EXTENSION_RENDER` and `TRADELAB_FIB_EXTENSION_FONT_DIR`
for matching synthetic English/light and Arabic/dark test captures. No
Android or live-market claim.
