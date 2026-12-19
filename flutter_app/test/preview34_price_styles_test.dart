import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _styles = ['candles','bars','hollowCandles','line','markedLine',
  'steppedLine','area','hlcArea','baseline','columns','highLow','heikinAshi'];
final _raw = [
  for (var n = 0; n < 48; n++)
    PineChartCandle(
      TradeCandle(97.0 + n % 8, 105.0 + n % 8, 92.0 + n % 8,
          98.0 + (n * 3) % 10, sourceVolume: 5.0 + n % 7),
      1700000100000 + n * 300000, 1700000100000 + (n + 1) * 300000),
];

Future<String> capture(WidgetTester t, Finder root, String name) async {
  final render = t.renderObject<RenderRepaintBoundary>(root);
  final bytes = await t.runAsync(() async {
    final img = await render.toImage(pixelRatio: 1);
    try {
      final data = (await img.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      img.dispose();
    }
  });
  final directory = Platform.environment['TRADELAB_PRICE_STYLE_EVIDENCE'];
  if (directory != null) {
    Directory(directory).createSync(recursive: true);
    File('$directory/$name.png').writeAsBytesSync(bytes!);
  }
  return sha256.convert(bytes!).toString();
}

void main() {
  for (final (locale, brightness) in const [
    (Locale('en'), Brightness.light), (Locale('ar'), Brightness.dark),
  ]) {
    testWidgets('working chart displays on retained OHLC / ${locale.languageCode}',
        (t) async {
      t.view.physicalSize = const Size(360, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final name = locale.languageCode;
      final enFont = Platform.environment['TRADELAB_PRICE_STYLE_FONT_en'];
      final arFont = Platform.environment['TRADELAB_PRICE_STYLE_FONT_ar'];
      Future<void> loadFont(String alias, String file) async {
        await (FontLoader(alias)
          ..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())))).load();
      }
      if (enFont != null && arFont != null) {
        await loadFont('PriceWitnessLatin', enFont);
        await loadFont('PriceWitnessArabic', arFont);
        // The real chart's Canvas labels explicitly use this Android-family
        // fallback. In the Linux test raster bind it to a real numeric font.
        await loadFont('sans-serif', enFont);
      }
      const key = Key('style-evidence');
      final requests = <String>[];
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale, supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(brightness: brightness,
            fontFamily: enFont == null ? null :
                (name == 'ar' ? 'PriceWitnessArabic' : 'PriceWitnessLatin'),
            fontFamilyFallback: enFont == null ? null :
                const ['PriceWitnessLatin', 'PriceWitnessArabic']),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.25)),
          child: child!,
        ),
        home: Scaffold(body: Preview34ChartScreen(active: true, symbols: symbols,
          onAccount: () {}, onImmersive: (_) {},
          loadMarket: (symbol, interval) async {
            requests.add('${symbol.code}:$interval');
            return PreviewFixture('Synthetic layout fixture', 'BINANCE:${symbol.code}',
                interval, _raw, const [], null);
          },
        )),
      )));
      await t.pumpAndSettle();
      final root = find.byKey(key);
      final pane = find.byType(PineViewportGesturePane);
      final chart = find.byType(PineWorkspaceChart);
      expect(pane, findsOneWidget);
      final state = t.state(pane);
      final bars = t.widget<PineWorkspaceChart>(chart).historicalCandles;
      final original = jsonEncode(bars.map((c) => [c.openUtcMs, c.candle.close]).toList());
      final hashes = <String,String>{};
      Future<void> open(String row) async {
        await t.tap(find.byKey(const Key('preview34-chart-more')));
        await t.pumpAndSettle();
        final route = find.byKey(Key(row));
        await t.ensureVisible(route);
        await t.tap(route);
        await t.pumpAndSettle();
      }
      hashes['candles'] = await capture(t, root, '$name-candles');
      await open('preview34-chart-type-row');
      await capture(t, root, '$name-menu');
      expect(find.byKey(const Key('preview34-type-baseline')), findsOneWidget);
      Future<void> choose(String kind) async {
        final hit = find.byKey(Key('preview34-type-$kind'));
        await t.ensureVisible(hit);
        expect(t.getSize(hit).shortestSide, greaterThanOrEqualTo(48));
        await t.tap(hit);
        await t.pumpAndSettle();
        expect(t.state(pane), same(state));
        final visible = t.widget<PineWorkspaceChart>(chart).historicalCandles;
        expect(identical(visible.first, bars.first), isTrue);
        expect(jsonEncode(visible.map((c) => [c.openUtcMs,c.candle.close]).toList()), original);
        expect(t.takeException(), isNull);
      }
      await choose('bars');
      hashes['bars'] = await capture(t, root, '$name-bars');
      for (final kind in _styles.skip(2)) {
        await open('preview34-chart-type-row');
        await choose(kind);
        hashes[kind] = await capture(t, root, '$name-$kind');
      }
      final ha = t.widget<PineViewportGesturePane>(pane);
      expect(ha.candles.first, same(bars.first.candle));
      expect(ha.displayScaleCandles, hasLength(bars.length));
      final synthetic = ha.displayScaleCandles!;
      final first = bars.first.candle;
      expect(synthetic.first.open, (first.open + first.close) / 2);
      expect(synthetic.first.close,
          (first.open + first.high + first.low + first.close) / 4);
      expect(synthetic[1].open,
          (synthetic.first.open + synthetic.first.close) / 2);
      expect(synthetic.first.sourceVolume, isNull);
      expect(ha.witnessStyle!.chrome!.title,
          contains(name == 'ar' ? 'OHLC السوق' : 'Market OHLC'));
      expect(hashes.values.toSet(), hasLength(_styles.length),
          reason: 'all choices produce distinct actual rendered price graphics');
      await open('preview34-chart-type-row');
      await choose('baseline');
      final baseline = await capture(t, root, '$name-baseline-default');
      await open('preview34-baseline-settings');
      await t.tap(find.bySemanticsLabel(name == 'ar' ? 'رفع المستوى' : 'Raise level'));
      await t.pumpAndSettle();
      expect(find.text('55%'), findsOneWidget);
      await t.tap(find.byKey(const Key('preview34-baseline-apply')));
      await t.pumpAndSettle();
      final configuredLevel = await capture(t, root, '$name-baseline-55');
      expect(configuredLevel, isNot(baseline));
      await open('preview34-price-input-settings');
      await t.tap(find.byKey(const Key('preview34-price-input-high')));
      await t.pumpAndSettle();
      final configuredSource = await capture(t, root, '$name-baseline-high');
      expect(configuredSource, isNot(configuredLevel));
      expect(t.state(pane), same(state));
      expect(requests, hasLength(1), reason: 'presentation never reloads market data');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
