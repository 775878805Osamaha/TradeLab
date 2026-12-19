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

  /// Prefer the provider's precision; for an unknown tiny price retain
  /// significant display digits rather than misreporting a nonzero price.
  static const _units = [1.0, .1, .01, .001, .0001, .00001, .000001,
    .0000001, .00000001, .000000001, .0000000001, .00000000001, .000000000001];

  static int displayDigits(double value, {int? verified, int fallback = 2}) {
    final preferred = (verified ?? fallback).clamp(0, 12);
    if (verified != null || !value.isFinite || value == 0) return preferred;
    var digits = preferred;
    final magnitude = value.abs();
    while (digits < 12 && magnitude < _units[digits]) {
      digits++;
    }
    return digits;
  }

  static String quantity(double value, int? verified) {
    if (!value.isFinite || value < 0) return '—';
    final digits = displayDigits(value, verified: verified, fallback: 3);
    final text = price(value, digits);
    if (digits == 0) return text;
    final dot = text.indexOf('.');
    if (dot < 0) return text;
    var end = text.length;
    while (end > dot + 1 && text.codeUnitAt(end - 1) == 48) {
      end--;
    }
    return text.substring(0, end == dot + 1 ? dot : end);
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
