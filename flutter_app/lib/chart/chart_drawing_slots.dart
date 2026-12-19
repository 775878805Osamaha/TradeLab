/// Preserve the original key for the primary slot. Recovery records are
/// independently encoded against their own slot key, not interchangeable.
enum ChartDrawingSlot {
  primary,
  recovery;

  String key(String sourceScope) =>
      this == primary ? sourceScope : '$sourceScope.recovery';
}
