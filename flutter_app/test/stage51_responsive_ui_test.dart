import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_picker.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

PreviewFixture _fixture(TradeSymbol symbol, String interval) => PreviewFixture(
      'Synthetic layout fixture',
      'BINANCE:${symbol.code}',
      interval,
      [
        for (var i = 0; i < 36; i++)
          PineChartCandle(
            TradeCandle(
              101.0 + i % 9,
              104.0 + i % 9,
              100.0 + i % 9,
              101.5 + i % 9 + (i.isEven ? 1.0 : -1.0),
              sourceVolume: 15.0 + i % 5,
            ),
            1700000000000 + i * 300000,
            1700000000000 + (i + 1) * 300000,
          ),
      ],
      const [],
      null,
    );

Future<void> _capture(WidgetTester tester, Finder boundary, String name) async {
  final output = Platform.environment['TRADELAB_STAGE51_RESPONSIVE_RENDER'];
  if (output == null) return;
  final render = tester.renderObject<RenderRepaintBoundary>(boundary);
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(output).createSync(recursive: true);
  File('$output/$name.png').writeAsBytesSync(bytes!);
}

void main() {
  final baseline = Platform.environment['TRADELAB_STAGE51_BASELINE'] == '1';
  final fontPath = Platform.environment['TRADELAB_STAGE51_VISUAL_FONT'];
  if (fontPath != null) {
    setUpAll(() async {
      final font = FontLoader('Stage51Witness')
        ..addFont(Future.value(
            ByteData.sublistView(File(fontPath).readAsBytesSync())));
      await font.load();
    });
  }
  for (final locale in const [Locale('en'), Locale('ar')]) {
    final suffix = locale.languageCode;
    for (final mode in ['chart', 'picker', 'watchlist']) {
      testWidgets('Stage51 $mode stays usable on compact Preview ($suffix)',
          (tester) async {
        final chart = mode == 'chart';
        final picker = mode == 'picker';
        final width = chart
            ? 298.0
            : picker
                ? 282.0
                : 340.0;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 620);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final symbols = ValueNotifier<TradeSymbol?>(null);
        final watch = WatchlistController();
        addTearDown(symbols.dispose);
        addTearDown(watch.dispose);
        final now = DateTime.now().millisecondsSinceEpoch;
        const boundary = Key('stage51-responsive-witness');
        Finder by(String value) => find.byKey(ValueKey(value));
        final dark = suffix == 'ar';
        await tester.pumpWidget(RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
              dark ? Brightness.dark : Brightness.light,
              fontFamily: fontPath == null ? null : 'Stage51Witness',
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(chart ? 1 : 1.7),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: chart
                  ? Preview34ChartScreen(
                      active: true,
                      symbols: symbols,
                      onAccount: () {},
                      onImmersive: (_) {},
                      loadMarket: (symbol, interval) async =>
                          _fixture(symbol, interval),
                    )
                  : picker
                      ? const Preview34SymbolPicker()
                      : Preview34Markets(
                          watch: watch,
                          quotes: {
                            'BTCUSDT': PreviewMarketStat(
                                'BTCUSDT', 65432.15, 1.23, now),
                            'ETHUSDT': PreviewMarketStat(
                                'ETHUSDT', 2201.09, -2.1, now),
                          },
                          refreshing: false,
                          onRefresh: () {},
                          onSelected: (_) {},
                        ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await _capture(tester, find.byKey(boundary), '$mode-$suffix');
        if (chart) {
          final tool = by('preview34-chart-more');
          final symbol = by('preview34-symbol');
          final plot = tester.getSize(by('preview34-canvas-area'));
          final oneRow = tester.getRect(tool).top == tester.getRect(symbol).top;
          debugPrint(
              'Stage51 $mode $suffix: one row=$oneRow, plot=${plot.height}dp');
          if (baseline || fontPath != null) expect(oneRow, !baseline);
          expect(tester.getSize(symbol).width, greaterThanOrEqualTo(44));
          expect(tool.hitTestable(), findsOneWidget);
        } else if (picker) {
          final result = find.descendant(
            of: by('preview34-pick-BTCUSDT'),
            matching: find.text('BTCUSDT'),
          );
          if (!baseline && fontPath == null && result.evaluate().isEmpty) {
            // In a plain Flutter test, Ahem can give the earlier rows
            // wider glyphs. Exercise discovery through the actual search
            // field without weakening the pinned-font viewport witness.
            await tester.enterText(find.byType(TextField), 'BTCUSDT');
            await tester.pumpAndSettle();
          }
          final selector = by('preview34-symbol-stacked-BTCUSDT');
          expect(selector, baseline ? findsNothing : findsOneWidget);
          if (baseline && result.evaluate().isEmpty) {
            // The unmodified picker can put this row outside the realized
            // initial list at elevated text sizes. Preserve that viewport.
            expect(find.text('XAUUSD').hitTestable(), findsOneWidget);
            debugPrint('Stage51 $mode $suffix: BTCUSDT outside initial list');
          } else {
            expect(result, findsOneWidget);
            debugPrint(
                'Stage51 $mode $suffix: BTCUSDT title width=${tester.getSize(result).width}dp');
            if (!baseline) {
              expect(
                  tester
                      .renderObject<RenderParagraph>(result)
                      .didExceedMaxLines,
                  isFalse);
            }
          }
        } else {
          final selector = by('preview34-stacked-BTCUSDT');
          expect(selector, baseline ? findsNothing : findsOneWidget);
          expect(by('preview34-market-row-BTCUSDT'), findsOneWidget);
          final result = find.text('BTCUSDT');
          debugPrint(
              'Stage51 $mode $suffix: BTCUSDT title width=${tester.getSize(result).width}dp');
          if (!baseline)
            expect(
                tester.renderObject<RenderParagraph>(result).didExceedMaxLines,
                isFalse);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
