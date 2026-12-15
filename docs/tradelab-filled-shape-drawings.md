# Filled geometry tools

- **Ellipse / شكل بيضاوي** uses two opposite corners, a curved outline and a
  translucent interior. The surrounding rectangle corners are not hit targets.
- **Triangle / مثلث** uses three independent vertices. A collinear third
  location leaves the placement active without committing a bogus polygon.
  After the second placement, the draft displays the A–B edge; undo can
  step back to the first point. Each committed vertex has its own handle.

Both use the existing sampled candle-time grid and actual price transforms
(linear, logarithmic, inverted). All anchors must be revealed. Moving,
locking, styling, hiding, undoing or deleting follows the existing drawing
workspace, with no persisted schema changes. The ellipse's patterned outline
uses bounded samples instead of tessellating arbitrary off-screen spans.

Compare exact baseline `8e29802530cbf16e6cd793ce7013a6158192aa85`. The same
touch flow fails there at the absent Ellipse menu row. Candidate witnesses
include separate ellipse/rectangle hit geometry, rejected collinear Triangle,
third-anchor edit and undo, and unrevealed-vertex rejection on standard and
inverted-log scales. Optional Linux overlay PNGs use
`TRADELAB_CONSTRUCTION_DRAWINGS_RENDER`. No Android/TradingView parity claim.
