/// Formats price-axis and chart drawing numbers without altering broker
/// values or the legacy visible punctuation/decimal precision.
///
/// The original candle painter instantiated a new RegExp for EVERY axis
/// price label and order pill during EVERY pan/pinch frame. Keep exactly
/// the same thousands-separator pattern but compile it once for all paints.
abstract final class ChartPriceTextFormatter {
  static final RegExp _thousands =
      RegExp(r'\B(?=(\d{3})+(?!\d))');

  static String price(double value, int digits) {
    final parts = value.toStringAsFixed(digits).split('.');
    final integer = parts.first.replaceAllMapped(
      _thousands, (_) => ',');
    return digits == 0 ? integer : '$integer.${parts.last}';
  }

  /// HA values are calculated doubles, not exchange quotes. Round only this
  /// readout to normal double significant precision, never to quote ticks.
  /// Using significant (not fixed decimal) precision keeps tiny nonzero prices.
  static String syntheticPrice(double value) {
    if (!value.isFinite) return '—';
    if (value == 0) return '0.0';
    final rounded = double.tryParse(value.toStringAsPrecision(15));
    return rounded != null && rounded.isFinite && rounded != 0
        ? rounded.toString()
        : value.toString();
  }

}
