import 'dart:math' as math;

import 'chart_study_engine.dart';

/// Presentation only. Never modifies indicator calculations or reads beyond
/// the supplied causal series (including Replay).
abstract final class ChartStudyVisualStyle {
  static int lineColor(ChartStudy study, ChartStudyLine line, int index) {
    if (!line.histogram || index < 0 || index >= line.values.length) {
      return line.argb;
    }
    final value = line.values[index];
    if (value == null || !value.isFinite) return line.argb;
    final previous = index > 0 ? line.values[index - 1] : null;
    final rising = previous == null || !previous.isFinite || value >= previous;
    if (study == ChartStudy.macd) {
      return value >= 0
        ? (rising ? 0xFF26A69A : 0xFFB2DFDB)
        : (rising ? 0xFFFFCDD2 : 0xFFFF5252);
    }
    if (study == ChartStudy.awesomeOscillator) {
      return rising ? line.argb : 0xFFF23645;
    }
    return value >= 0 ? line.argb : 0xFFF23645;
  }

  /// Use the actual visible ruler spacing, not the magnitude of a value,
  /// to preserve distinct labels when an indicator axis is zoomed.
  static double rulerStep(Iterable<double> ticks, double fallback) {
    final sorted = ticks.where((v) => v.isFinite).toSet().toList()..sort();
    var step = double.infinity;
    for (var i = 1; i < sorted.length; i++) {
      final gap = sorted[i] - sorted[i - 1];
      if (gap > 0 && gap.isFinite) step = math.min(step, gap);
    }
    return step.isFinite ? step : fallback;
  }

  static String axisText(double value, double step) {
    if (!value.isFinite) return '—';
    if (!step.isFinite || step <= 0) return valueText(value);
    final magnitude = value.abs();
    final stepExponent = (math.log(step) / math.ln10 + 1e-10).floor();
    final decimals = math.max(
      magnitude >= 100 ? 1 : magnitude >= 1 ? 2 : 4,
      -stepExponent);
    if (value == 0) return 0.0.toStringAsFixed(decimals.clamp(0, 8).toInt());
    if (magnitude >= 1000000 || magnitude < .0001 || decimals > 8) {
      final exponent = (math.log(magnitude) / math.ln10 + 1e-10).floor();
      final digits = (exponent - stepExponent).clamp(2, 12).toInt();
      return value.toStringAsExponential(digits);
    }
    return value.toStringAsFixed(decimals);
  }

  static String valueText(double value) {
    if (!value.isFinite) return '—';
    final magnitude = value.abs();
    if (magnitude >= 1000000 || (magnitude > 0 && magnitude < .0001)) {
      return value.toStringAsExponential(2);
    }
    return value.toStringAsFixed(magnitude >= 100 ? 1 : magnitude >= 1 ? 2 : 4);
  }
}
