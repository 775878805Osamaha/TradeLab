/// Move all anchor ordinals together, or reject the entire edit at a boundary.
List<int>? stepDrawingAnchors(
    Iterable<int?> anchors, int revealedCount, int direction) {
  if (revealedCount < 1 || (direction != -1 && direction != 1)) return null;
  final shifted = <int>[];
  for (final anchor in anchors) {
    if (anchor == null || anchor < 0 || anchor >= revealedCount) return null;
    final target = anchor + direction;
    if (target < 0 || target >= revealedCount) return null;
    shifted.add(target);
  }
  return shifted.isEmpty ? null : List.unmodifiable(shifted);
}
