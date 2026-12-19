/// Subtraction only: no statistical inference across two historical windows.
typedef PreviewQuantObservation = ({
  String interval,
  int samples,
  double btc,
  double eth,
  double? correlation,
});

typedef PreviewQuantReportDelta = ({
  double? btcPercentagePoints,
  double? ethPercentagePoints,
  double? correlation,
});

PreviewQuantReportDelta? previewQuantReportDelta(
  PreviewQuantObservation a,
  PreviewQuantObservation b,
) {
  if (a.interval != b.interval ||
      a.samples != b.samples ||
      (a.interval != '5m' && a.interval != '15m') ||
      a.samples < 7 ||
      a.samples > 255)
    return null;
  double? delta(double? x, double? y, double factor, {bool pearson = false}) {
    if (x == null ||
        y == null ||
        !x.isFinite ||
        !y.isFinite ||
        (pearson && (x.abs() > 1 || y.abs() > 1)))
      return null;
    final difference = (y - x) * factor;
    return difference.isFinite ? difference : null;
  }

  return (
    btcPercentagePoints: delta(a.btc, b.btc, 100),
    ethPercentagePoints: delta(a.eth, b.eth, 100),
    correlation: delta(a.correlation, b.correlation, 1, pearson: true),
  );
}
