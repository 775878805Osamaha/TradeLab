import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_visual_style.dart';

void main() {
  test('MACD histogram distinguishes direction above and below zero', () {
    final line = ChartStudyLine('Histogram', [null, 1, 2, 1, -1, -2, -1],
      0xFF26A69A, histogram: true);
    final colors = [
      for (var i = 1; i < line.values.length; i++)
        ChartStudyVisualStyle.lineColor(ChartStudy.macd, line, i),
    ];
    expect(colors, [0xFF26A69A, 0xFF26A69A, 0xFFB2DFDB,
      0xFFFF5252, 0xFFFF5252, 0xFFFFCDD2]);
  });
  test('ordinary plot colors and AO direction are preserved', () {
    final plain = ChartStudyLine('RSI', [10, 20], 0xFF7E57C2);
    expect(ChartStudyVisualStyle.lineColor(ChartStudy.rsi, plain, 1), plain.argb);
    final ao = ChartStudyLine('AO', [-3, -2, -4], 0xFF26A69A, histogram: true);
    expect(ChartStudyVisualStyle.lineColor(ChartStudy.awesomeOscillator, ao, 1), ao.argb);
    expect(ChartStudyVisualStyle.lineColor(ChartStudy.awesomeOscillator, ao, 2), 0xFFF23645);
  });
  test('axis text preserves small indicator values and bounds large labels', () {
    expect(ChartStudyVisualStyle.valueText(.000012), '1.20e-5');
    expect(ChartStudyVisualStyle.valueText(1.234), '1.23');
    expect(ChartStudyVisualStyle.valueText(double.nan), '—');
  });
}
