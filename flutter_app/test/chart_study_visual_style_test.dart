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
  test('zoomed indicator ruler keeps adjacent ticks distinct', () {
    final ticks = [50.0002, 50.0001, 50.0003, 50.0001, double.nan];
    final step = ChartStudyVisualStyle.rulerStep(ticks, 1);
    expect(step, closeTo(.0001, 1e-12));
    final labels = ticks.take(3).map((v) =>
      ChartStudyVisualStyle.axisText(v, step)).toSet();
    expect(labels, hasLength(3));
    expect(labels, contains('50.0001'));
    expect(ChartStudyVisualStyle.rulerStep([1,1], .5), .5);
  });
  test('axis precision supports tiny, large, negative and invalid values', () {
    expect(ChartStudyVisualStyle.axisText(-.0000121, .0000001),
      isNot(ChartStudyVisualStyle.axisText(-.0000122, .0000001)));
    expect(ChartStudyVisualStyle.axisText(1000000, .1),
      isNot(ChartStudyVisualStyle.axisText(1000000.1, .1)));
    expect(ChartStudyVisualStyle.axisText(-0.0, .01), '0.0000');
    expect(ChartStudyVisualStyle.axisText(double.infinity, 1), '—');
    expect(ChartStudyVisualStyle.axisText(1.234, double.nan), '1.23');
  });
  test('axis text preserves small indicator values and bounds large labels', () {
    expect(ChartStudyVisualStyle.valueText(.000012), '1.20e-5');
    expect(ChartStudyVisualStyle.valueText(1.234), '1.23');
    expect(ChartStudyVisualStyle.valueText(double.nan), '—');
  });
}
