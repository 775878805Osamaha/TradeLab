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

  static String valueText(double value) {
    if (!value.isFinite) return '—';
    final magnitude = value.abs();
    if (magnitude >= 1000000 || (magnitude > 0 && magnitude < .0001)) {
      return value.toStringAsExponential(2);
    }
    return value.toStringAsFixed(magnitude >= 100 ? 1 : magnitude >= 1 ? 2 : 4);
  }
}
