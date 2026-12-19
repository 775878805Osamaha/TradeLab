# Preview construction drawings

The compact Preview Drawing Tools sheet adds:

- **Ray / شعاع**: place A then B. The stroke starts at A and continues through
  B to the plot boundary. Placing B to the left reverses it.
- **Extended line / خط ممتد**: place A then B. It extends to the visible plot
  boundaries on both ends.
- **Cross line / خط متقاطع**: one point fixes both a time and a price. The
  horizontal and vertical arms can each select the shape, but the intersection
  is its only handle.

Painting and hit-testing use the same clipped strokes. The handles remain
bound to the actual placed points; clipping neither relocates them nor exposes
future or otherwise unrevealed anchors. Moving a body uses the existing
bar-aligned translation; the standard lock, style, visibility, delete and
undo machinery applies. No execution, storage-schema or chart-type changes.

Linux Flutter tests cover direction, clipping, inverted logarithmic axes,
unrevealed anchors, all three tool placements, arm/body selection, editing
and undo. In the exact baseline `34d8d2781f8451fdddc7ea2d55d071b10d7a4e4d`
the end-to-end flow stops at the absent Ray menu target. Set
`TRADELAB_CONSTRUCTION_DRAWINGS_RENDER` to an existing absolute directory to
capture the before/after overlays using the actual Flutter painter. The
fixture intentionally shows the drawing overlay on an uncluttered background,
not a full native-device screenshot or TradingView comparison.
