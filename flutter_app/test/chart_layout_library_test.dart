import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_layout_library.dart';
import 'package:tradelab_flutter/chart/chart_panel_settings.dart';
import 'package:tradelab_flutter/chart/chart_scale_settings.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';

void main() {
  final indicators = ChartIndicatorPreferences(sma: true, ema: true,
    smaLength: 50, emaLength: 100, studyFraction: .4,
    active: [ChartStudy.roc, ChartStudy.macd],
    parameters: {
      ChartStudy.roc: (length: 12, slow: 0, signal: 0),
      ChartStudy.macd: (length: 8, slow: 21, signal: 5),
    });
  final template = ChartLayoutPreset(indicators: indicators);
  final full = ChartLayoutPreset(indicators: indicators, kind: ChartKind.line,
    panel: const ChartPanelSettings(), scale: const ChartScaleSettings(inverted: true),
    symbol: const ChartSymbolSettings());

  test('named full layouts and templates roundtrip independently', () {
    final library = ChartLayoutLibrary().put('قالب', template).put('شارت', full);
    final decoded = ChartLayoutLibrary.decode(library.encode());
    expect(decoded.items.length, 2);
    expect(decoded.items['قالب']!.indicatorOnly, isTrue);
    expect(decoded.items['شارت']!.indicatorOnly, isFalse);
    expect(decoded.items['شارت']!.kind, ChartKind.line);
    expect(decoded.items['شارت']!.scale!.inverted, isTrue);
    expect(decoded.items['قالب']!.indicators.active, indicators.active);
    expect(decoded.items['قالب']!.indicators.parameters, indicators.parameters);
    expect(decoded.items['قالب']!.indicators.emaLength, 100);
    expect(decoded.items['قالب']!.indicators.studyFraction, .4);
    expect(decoded.items['قالب']!.panel, isNull);
    expect(decoded.items['قالب']!.symbol, isNull);
  });

  test('independent pane heights roundtrip and legacy presets keep their exact encoding', () {
    final old = ChartLayoutLibrary().put('legacy',template).encode();
    expect(old, isNot(contains('paneHeights')));
    expect(ChartLayoutLibrary.decode(old).encode(),old);
    final p=ChartIndicatorPreferences(active:[ChartStudy.rsi,ChartStudy.macd],
      paneHeights:{ChartStudy.rsi:1.5,ChartStudy.macd:.8,ChartStudy.atr:2});
    final saved=ChartLayoutLibrary().put('new',ChartLayoutPreset(indicators:p));
    final decoded=ChartLayoutLibrary.decode(saved.encode());
    expect(decoded.items['new']!.indicators.paneHeights,
      {ChartStudy.rsi:1.5,ChartStudy.macd:.8});
    final raw=jsonDecode(p.encode()) as Map<String,dynamic>;
    raw['paneHeights']={'rsi':-2,'macd':99,'atr':2};
    expect(ChartIndicatorPreferences.decode(jsonEncode(raw)).paneHeights,isEmpty);
    final unchanged=ChartIndicatorPreferences(active:[ChartStudy.rsi],
      paneHeights:{ChartStudy.rsi:1});
    expect(unchanged.encode(),isNot(contains('paneHeights')));
  });

  test('hidden panes keep their order, parameters and height through saved presets', () {
    final p = ChartIndicatorPreferences(active:[ChartStudy.rsi, ChartStudy.macd],
      hiddenStudies:{ChartStudy.macd, ChartStudy.atr},
      paneHeights:{ChartStudy.macd:1.5},
      parameters:{ChartStudy.macd:(length:8,slow:21,signal:5)});
    final saved=ChartLayoutLibrary().put('hidden',ChartLayoutPreset(indicators:p));
    final decoded=ChartLayoutLibrary.decode(saved.encode()).items['hidden']!.indicators;
    expect(decoded.active,[ChartStudy.rsi,ChartStudy.macd]);
    expect(decoded.hiddenStudies,{ChartStudy.macd});
    expect(decoded.visibleStudies,[ChartStudy.rsi]);
    expect(decoded.paneHeights[ChartStudy.macd],1.5);
    expect(decoded.parameters[ChartStudy.macd],(length:8,slow:21,signal:5));
    expect(decoded.encode(),p.encode());
    expect(ChartIndicatorPreferences.decode('{"version":1,"active":["rsi"],"hiddenStudies":["atr","unknown"]}').hiddenStudies,isEmpty);
    expect(ChartIndicatorPreferences(active:[ChartStudy.rsi]).encode(),isNot(contains('hiddenStudies')));
  });

  test('rename, deletion, overwrite guard and maximum count', () {
    final library = ChartLayoutLibrary().put(' A ', template).put('B', full);
    expect(library.items.keys, ['A', 'B']);
    expect(() => library.put('A', full), throwsFormatException);
    expect(() => library.rename('A', 'B'), throwsFormatException);
    expect(() => library.rename('missing', 'C'), throwsFormatException);
    expect(library.rename('A', 'C').items['C'], same(template));
    expect(library.put('A', full, replace: true).items['A'], same(full));
    expect(library.remove('A').items.keys, ['B']);
    expect(library.items.length, 2);
    expect(() => library.put(' ', full), throwsFormatException);
    var capped = ChartLayoutLibrary();
    for (var i = 0; i < ChartLayoutLibrary.maxItems; i++) {
      capped = capped.put('Preset $i', template);
    }
    expect(() => capped.put('Overflow', template), throwsFormatException);
    expect(capped.put('Preset 0', full, replace: true).items.length, ChartLayoutLibrary.maxItems);
  });

  test('reject malformed versions, unimplemented types, Range and corrupt parameters', () {
    final library = ChartLayoutLibrary().put('A', full);
    void corrupt(void Function(Map<String, dynamic>) f) {
      final raw = jsonDecode(library.encode()) as Map<String, dynamic>;
      f(raw);
      expect(() => ChartLayoutLibrary.decode(jsonEncode(raw)), throwsFormatException);
    }
    corrupt((raw) => raw['version'] = 2);
    corrupt((raw) => raw['items']['A']['kind'] = 'range');
    corrupt((raw) => raw['items']['A']['kind'] = 'unknown');
    corrupt((raw) => raw['items']['A']['indicators'] = '{"version":1}');
    corrupt((raw) => raw['items']['A']['panel'] = 'null');
    expect(() => ChartLayoutLibrary().put('range',
      ChartLayoutPreset(indicators: indicators, kind: ChartKind.range,
        panel: full.panel, scale: full.scale, symbol: full.symbol)), throwsFormatException);
  });
}
