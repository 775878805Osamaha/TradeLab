/// Drawing anchors must identify actual bars in the currently revealed prefix.
/// A negative index is not a historical candle, even when off the viewport.
bool isRevealedDrawingAnchor(int index, int revealedCount) =>
    index >= 0 && index < revealedCount;

/// Revalidate a selected list slot without indexing a stale selection.
int? retainedRevealedDrawing<T>(
    int? selected, List<T> drawings, bool Function(T) visible) {
  if (selected == null || selected < 0 || selected >= drawings.length) {
    return null;
  }
  return visible(drawings[selected]) ? selected : null;
}
