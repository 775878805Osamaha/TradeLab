import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_kagi_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_point_figure_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_kagi.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_point_figure.dart';

const _start = 1764547200000;
PineChartCandle _row(int index, double price, {bool confirmed = true}) =>
    PineChartCandle(
      TradeCandle(price, price + 1, price - 1, price, sourceVolume: 1),
      _start + index * 60000,
      _start + (index + 1) * 60000,
      confirmed: confirmed,
    );

void main() {
  final fixture = Platform.environment['TRADELAB_EVENT_GAPS_PUBLIC_RECEIPT'];
  final render = Platform.environment['TRADELAB_EVENT_GAPS_PROOF'];
  final fonts = Platform.environment['TRADELAB_EVENT_GAPS_FONT_DIR'];
  setUpAll(() async {
    if (fonts == null) return;
    for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
      await (FontLoader(name)
            ..addFont(Future.value(ByteData.sublistView(
              File('$fonts/$name.ttf').readAsBytesSync(),
            ))))
          .load();
    }
  });

  test('Kagi and Point & Figure ignore a gap before an unfinished candle', () {
    final tape = [
      _row(0, 100),
      _row(1, 106),
      _row(4, 200),
      _row(5, 212),
      _row(10, 800, confirmed: false),
    ];
    final kagi = PineCloseKagi.fromRevealed(tape, 5, reversal: 1);
    final pf = PineClosePointFigure.fromRevealed(tape, 5,
        boxSize: 1, reversalBoxes: 3);
    final expected = [
      (priorCloseUtcMs: tape[1].closeUtcMs, nextOpenUtcMs: tape[2].openUtcMs)
    ];
    expect(kagi.gapLedger.recent, expected);
    expect(pf.gapLedger.recent, expected);
    expect(kagi.tape.events.map((row) => row.sourceOrdinal), [1, 3]);
    expect(pf.tape.events.map((row) => row.sourceOrdinal), [1, 3]);
    expect(kagi.gapLedger.count, 1);
    expect(pf.gapLedger.count, 1);
  });

  for (final (kind, ar) in [('kagi', true), ('point-figure', false)]) {
    testWidgets('$kind shows exact current gap times and clears after rewind',
        (tester) async {
      tester.view.physicalSize = const Size(390, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final List<PineChartCandle> raw;
      if (fixture == null) {
        raw = [
          _row(0, 100),
          _row(1, 106),
          _row(4, 200),
          _row(5, 214),
          _row(6, 206)
        ];
      } else {
        final receipt = jsonDecode(File(fixture).readAsStringSync()) as Map;
        final rows =
            ((receipt['public_window'] as Map)['rows'] as List).cast<List>();
        expect(rows, hasLength(128));
        raw = [
          for (final (i, row) in rows.indexed)
            if (i != 16 && i != 81 && i != 82)
              PineChartCandle(
                  TradeCandle(double.parse(row[2]), double.parse(row[3]),
                      double.parse(row[4]), double.parse(row[5]),
                      sourceVolume: double.parse(row[6])),
                  row[0],
                  row[1]),
        ];
      }
      const frame = ValueKey('event-gaps-proof');
      final source = ValueNotifier<List<PineChartCandle>>(raw);
      addTearDown(source.dispose);
      final symbol = fixture == null
          ? 'Synthetic gap test'
          : 'BINANCE:BTCUSDT · 1m · Test omissions';
      await tester.pumpWidget(RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light,
              fontFamily: fonts == null ? null : 'NotoSans-Regular',
              fontFamilyFallback:
                  fonts == null ? null : const ['NotoSansArabic-Regular']),
          home: Scaffold(
              body: SingleChildScrollView(
            child: ValueListenableBuilder<List<PineChartCandle>>(
              valueListenable: source,
              builder: (_, bars, __) => kind == 'kagi'
                  ? Preview34KagiPanel(
                      symbol: symbol, source: bars, height: 420)
                  : Preview34PointFigurePanel(
                      symbol: symbol, source: bars, height: 360),
            ),
          )),
        ),
      ));
      await tester.pumpAndSettle();
      final action = find.byKey(ValueKey('preview34-$kind-gaps'));
      await tester.tap(action);
      await tester.pumpAndSettle();
      final priorIndex = fixture == null ? 1 : 15;
      final prior = raw[priorIndex].closeUtcMs;
      final next = raw[priorIndex + 1].openUtcMs;
      final entry = find.byKey(ValueKey('preview34-$kind-gap-$next'));
      String utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
          .toIso8601String();
      expect(tester.widget<Text>(entry).data, '${utc(prior)}  /  ${utc(next)}');
      if (render != null) {
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        final png = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            return bytes.buffer
                .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        Directory(render).createSync(recursive: true);
        File('$render/$kind-gap-${ar ? 'ar' : 'en'}-Linux.png')
            .writeAsBytesSync(png!);
      }
      source.value = raw.take(priorIndex + 1).toList(growable: false);
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      expect(entry, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
