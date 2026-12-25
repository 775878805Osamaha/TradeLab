/// Layer mutations use object identity, not the current filtered row index.
/// Unrevealed slot positions remain intact if Replay moves backwards.
abstract final class PineDrawingLayerOrder {
  static bool canMoveOne<T extends Object>(
    List<T> drawings,
    T target, {
    required bool toFront,
  }) {
    final index = drawings.indexWhere((drawing) => identical(drawing, target));
    return index >= 0 && (toFront ? index < drawings.length - 1 : index > 0);
  }

  /// [revealed] is the exact admitted subset in existing back-to-front order.
  /// Reject stale, foreign or reordered snapshots and leave all other slots
  /// where they are. [targets] is the selected identity set.
  static List<T>? move<T extends Object>(
    List<T> drawings,
    List<T> revealed,
    Set<T> targets, {
    required bool toFront,
    bool oneStep = false,
  }) {
    if (revealed.isEmpty || targets.isEmpty) return null;
    final slots = Set<T>.identity()..addAll(revealed);
    if (slots.length != revealed.length ||
        targets.any((drawing) => !slots.contains(drawing))) {
      return null;
    }
    var matched = 0;
    for (final drawing in drawings) {
      if (!slots.contains(drawing)) continue;
      if (matched >= revealed.length ||
          !identical(revealed[matched++], drawing)) {
        return null;
      }
    }
    if (matched != revealed.length) return null;

    final selected = Set<T>.identity()..addAll(targets);
    final ordered = oneStep ? List<T>.of(revealed) : [
      for (final drawing in revealed)
        if (selected.contains(drawing) != toFront) drawing,
      for (final drawing in revealed)
        if (selected.contains(drawing) == toFront) drawing,
    ];
    if (oneStep) {
      // Traverse from the destination edge. Each selected block crosses
      // exactly one unselected neighbor, unless already at that edge.
      final step = toFront ? 1 : -1;
      for (var i = toFront ? ordered.length - 2 : 1;
          i >= 0 && i < ordered.length;
          i -= step) {
        final neighbor = i + step;
        if (selected.contains(ordered[i]) &&
            !selected.contains(ordered[neighbor])) {
          final moving = ordered[i];
          ordered[i] = ordered[neighbor];
          ordered[neighbor] = moving;
        }
      }
    }
    if (!ordered.indexed.any(
      (entry) => !identical(entry.$2, revealed[entry.$1]),
    )) {
      return null;
    }
    var next = 0;
    return [
      for (final drawing in drawings)
        if (slots.contains(drawing)) ordered[next++] else drawing,
    ];
  }
}
