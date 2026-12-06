import 'chart_axis_ticks.dart';
import 'chart_study_engine.dart';

/// Conventional oscillator reference thresholds are presentation only.
abstract final class ChartStudyGuides {
  static (double, double)? band(ChartStudy study) => switch(study) {
    ChartStudy.rsi => (30,70),
    ChartStudy.stochastic => (20,80),
    ChartStudy.williamsR => (-80,-20),
    ChartStudy.cci => (-100,100),
    ChartStudy.choppiness => (38.2,61.8),
    _ => null,
  };

  static bool zeroLine(ChartStudy study) => switch(study) {
    ChartStudy.macd || ChartStudy.roc || ChartStudy.cci ||
    ChartStudy.momentum || ChartStudy.awesomeOscillator => true,
    _ => false,
  };

  static List<double> ticks(ChartStudy study, double low, double high,
      double height, double font, {bool includeGuides=true}) {
    if (!low.isFinite || !high.isFinite || low >= high) return [];
    final limits = includeGuides ? band(study) : null;
    final reference = <double>{
      if (limits != null) ...[limits.$1, limits.$2],
      if (includeGuides && zeroLine(study)) 0,
    }.where((v) => v >= low && v <= high).toList()..sort();
    final ordinary = ChartAxisTicks.ticks(low, high,
      desiredIntervals: ChartAxisTicks.intervalsForHeight(height,font));
    final epsilon = (high-low)*1e-9;
    return [...reference, ...ordinary.where((v) =>
      !reference.any((r) => (r-v).abs() <= epsilon))];
  }
}
