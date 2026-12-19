import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_details.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const _root = Key('symbol-details-capture');
const _route = Key('preview34-symbol-details-route');
const _close = Key('preview34-symbol-details-raw-close');
const _volume = Key('preview34-symbol-details-volume');

final _raw = [
  for (var i = 0; i < 65; i++)
    PineChartCandle(
      TradeCandle(70000.0 + i, 70020.0 + i, 69990.0 + i, 70010.25 + i,
          sourceVolume: 2.125),
      1764583200000 + i * 300000,
      1764583200000 + (i + 1) * 300000,
    ),
];

Future<void> _capture(WidgetTester t, String name) async {
  final directory = Platform.environment['TRADELAB_SYMBOL_DETAILS_EVIDENCE'];
  if (directory == null) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
  await t.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('$directory/$name.png').writeAsBytesSync(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

Future<void> _menu(WidgetTester t, String item) async {
  await t.tap(find.byKey(const Key('preview34-chart-more')));
  await t.pumpAndSettle();
  final row = find.byKey(Key(item));
  await t.ensureVisible(row);
  await t.tap(row);
  await t.pumpAndSettle();
}

void main() {
  const fonts = {
    'DetailsLatin': '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    'DetailsArabic':
        '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
  };
  final withFonts =
      Platform.environment['TRADELAB_SYMBOL_DETAILS_EVIDENCE'] != null &&
          fonts.values.every((path) => File(path).existsSync());
  if (withFonts) {
    setUpAll(() async {
      for (final entry in fonts.entries) {
        final loader = FontLoader(entry.key)
          ..addFont(Future.value(
            ByteData.sublistView(File(entry.value).readAsBytesSync()),
          ));
        await loader.load();
      }
    });
  }
  final receipt = Platform.environment['TRADELAB_SYMBOL_PUBLIC_RECEIPT'];
  final realSource = receipt == null
      ? null
      : jsonDecode(File(receipt).readAsStringSync()) as Map<String, dynamic>;
  final actual = realSource == null
      ? null
      : [
          for (final row in realSource['series']['BTCUSDT'] as List)
            PineChartCandle(
                TradeCandle(
                  double.parse(row[2] as String),
                  double.parse(row[3] as String),
                  double.parse(row[4] as String),
                  double.parse(row[5] as String),
                  sourceVolume: double.parse(row[6] as String),
                ),
                row[0] as int,
                row[1] as int),
        ];
  for (final (locale, width) in [('en', 320.0), ('ar', 240.0), ('ar', 320.0)]) {
    testWidgets('chart opens real $locale details, ${width.toInt()}dp',
        (t) async {
      t.view.physicalSize = Size(width, 660);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final brightness = locale == 'ar' ? Brightness.dark : Brightness.light;
      final theme = preview34Theme(brightness,
          fontFamily: withFonts
              ? (locale == 'ar' ? 'DetailsArabic' : 'DetailsLatin')
              : null,
          fontFamilyFallback:
              withFonts ? const ['DetailsLatin', 'DetailsArabic'] : null);
      var requests = 0;
      await t.pumpWidget(RepaintBoundary(
          key: _root,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: Locale(locale),
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.25)),
              child: child!,
            ),
            home: Scaffold(
                body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onAccount: () => fail('details must not request an account'),
              onImmersive: (_) {},
              loadMarket: (symbol, interval) async {
                requests++;
                return PreviewFixture('Synthetic Flutter fixture',
                    'BINANCE:${symbol.code}', '5', _raw, const [], null);
              },
            )),
          )));
      await t.pumpAndSettle();
      await _menu(t, 'preview34-chart-type-row');
      final ha = find.byKey(const Key('preview34-type-heikinAshi'));
      await t.ensureVisible(ha);
      await t.tap(ha);
      await t.pumpAndSettle();
      await _menu(t, 'preview34-symbol-details-option');
      expect(find.byKey(_route), findsOneWidget);
      expect(find.text('BTCUSDT'), findsOneWidget);
      expect(find.text('Binance Spot'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(_close)).data, '70074.25');
      expect(find.textContaining('Heikin Ashi'), findsOneWidget);
      expect(find.byKey(const Key('preview34-symbol-details-locate')), findsNothing,
          reason: 'raw candle focus must not imply a calculated-price match');
      expect(
          t.widget<Text>(find.byKey(_close)).textDirection, TextDirection.ltr);
      final display = find.byKey(const Key('preview34-symbol-range-value'));
      expect(t.widget<Text>(display).data, '70074.25');
      for (final (point, expected) in [
        ('low', '70054'),
        ('high', '70084'),
        ('open', '70064')
      ]) {
        final action = find.byKey(Key('preview34-symbol-range-$point'));
        if (width <= 240) {
          expect(action.hitTestable(), findsOneWidget,
              reason:
                  'Primary OHLC controls must fit the initial compact viewport');
        } else {
          await t.ensureVisible(action);
        }
        await t.tap(action);
        await t.pumpAndSettle();
        expect(t.widget<Text>(display).data, expected);
        expect(t.widget<PreviewTapRegion>(action).selected, isTrue);
      }
      expect(t.takeException(), isNull);
      await _capture(
          t, 'TradeLab-Symbol-Details-$locale-${width.toInt()}-Linux');
      await t.tap(find.byKey(const Key('preview34-symbol-details-back')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('preview34-symbol')), findsOneWidget);
      await t.tap(find.byKey(const Key('preview34-replay')));
      await t.pumpAndSettle();
      final previous = find.byKey(const Key('preview34-replay-previous'));
      await t.tap(previous);
      await t.pumpAndSettle();
      await _menu(t, 'preview34-symbol-details-option');
      expect(t.widget<Text>(find.byKey(_close)).data, '70068.25');
      expect(find.text('70074.25'), findsNothing);
      expect(t.widget<Text>(display).data, '70068.25');
      final volume = find.byKey(_volume);
      await t.scrollUntilVisible(volume, 80);
      expect(t.widget<Text>(volume).data, '2.125');
      expect(requests, 1);
      expect(t.takeException(), isNull);
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale Symbol Details plots exact public archive levels without quote calls',
        (t) async {
      t.view.physicalSize = const Size(320, 660);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      var requests = 0;
      expect(realSource!['provider'], 'Binance Spot');
      expect(realSource['interval'], '5m');
      await t.pumpWidget(RepaintBoundary(
          key: _root,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('en'), Locale('ar')],
            locale: Locale(locale),
            theme: preview34Theme(
                locale == 'ar' ? Brightness.dark : Brightness.light,
                fontFamily: withFonts
                    ? (locale == 'ar' ? 'DetailsArabic' : 'DetailsLatin')
                    : null,
                fontFamilyFallback:
                    withFonts ? const ['DetailsLatin', 'DetailsArabic'] : null),
            home: Scaffold(
              body: Preview34ChartScreen(
                  active: true,
                  symbols: symbols,
                  onImmersive: (_) {},
                  onAccount: () => fail('not an account flow'),
                  loadMarket: (symbol, interval) async {
                    requests++;
                    expect(symbol.code, 'BTCUSDT');
                    expect(interval, '5m');
                    return PreviewFixture('Public archive witness',
                        'BINANCE:BTCUSDT', '5', actual!, const [], null);
                  }),
            ),
          )));
      await t.pumpAndSettle();
      await _menu(t, 'preview34-symbol-details-option');
      expect(t.widget<Text>(find.byKey(_close)).data, '85393.1');
      final high = find.byKey(const Key('preview34-symbol-range-high'));
      await t.ensureVisible(high);
      await t.tap(high);
      await t.pumpAndSettle();
      final value = find.byKey(const Key('preview34-symbol-range-value'));
      final expected = actual!.last.candle.high.toString();
      expect(
          t.widget<Text>(value).data,
          expected.endsWith('.0')
              ? expected.substring(0, expected.length - 2)
              : expected);
      expect(requests, 1);
      final detailsScroll = find.descendant(
          of: find.byKey(_route), matching: find.byType(Scrollable));
      t.state<ScrollableState>(detailsScroll).position.jumpTo(0);
      await t.pumpAndSettle();
      expect(find.text('BTCUSDT').hitTestable(), findsOneWidget);
      await _capture(t, 'TradeLab-Symbol-Details-$locale-real-320-Linux');
      final locate = find.byKey(const Key('preview34-symbol-details-locate'));
      if (locate.evaluate().isEmpty) await t.scrollUntilVisible(locate, 80);
      await t.ensureVisible(locate);
      await t.pumpAndSettle();
      await _capture(t, 'TradeLab-Symbol-Details-$locale-real-locate-Linux');
      await t.tap(locate);
      await t.pumpAndSettle();
      expect(find.byKey(_route), findsNothing);
      final dynamic painter = t.widget<CustomPaint>(
        find.byKey(const Key('pine-witness-crosshair'))).painter;
      expect(painter.inspection.value,
        (index: actual.length - 1, price: actual.last.candle.close));
      expect(requests, 1);
      await _capture(t, 'TradeLab-Symbol-Details-$locale-real-original-candle-Linux');
      expect(t.takeException(), isNull);
    }, skip: actual == null);
  }

  for (final (locale, width) in [('ar', 240.0), ('en', 320.0)]) {
    testWidgets('$locale details locate only the same currently loaded candle', (t) async {
      t.view.physicalSize = Size(width, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      var requests = 0;
      await t.pumpWidget(MaterialApp(
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: Preview34ChartScreen(
            active: true, symbols: symbols, onImmersive: (_) {},
            onAccount: () => fail('No account read for a closed Spot candle'),
            loadMarket: (symbol, interval) async {
              requests++;
              return PreviewFixture('Controlled closed Spot candles',
                  'BINANCE:${symbol.code}', '5', _raw, const [], null);
            },
          ))));
      await t.pumpAndSettle();
      final canvas = find.byKey(const Key('preview34-canvas-area'));
      final mountedChart = t.element(canvas);
      final locate = find.byKey(const Key('preview34-symbol-details-locate'));
      await _menu(t, 'preview34-symbol-details-option');
      if (locate.evaluate().isEmpty) await t.scrollUntilVisible(locate, 80);
      await t.ensureVisible(locate);
      expect(locate.hitTestable(), findsOneWidget);
      await t.tap(locate);
      await t.pumpAndSettle();
      expect(find.byKey(_route), findsNothing);
      expect(t.element(canvas), same(mountedChart));
      expect(requests, 1);
      final dynamic painter = t.widget<CustomPaint>(
        find.byKey(const Key('pine-witness-crosshair'))).painter;
      expect(painter.inspection.value, (index: _raw.length - 1, price: _raw.last.candle.close));

      await _menu(t, 'preview34-symbol-details-option');
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      await t.pumpAndSettle();
      expect(requests, 2);
      if (locate.evaluate().isEmpty) await t.scrollUntilVisible(locate, 80);
      await t.ensureVisible(locate);
      await t.tap(locate);
      await t.pumpAndSettle();
      expect(find.byKey(_route), findsOneWidget);
      expect(find.text(locale == 'ar'
        ? 'تغيّر الشارت؛ لم تُحدّد أي شمعة أخرى.'
        : 'The chart changed; no other candle was selected.'), findsOneWidget);
      expect(requests, 2);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
      'flat broker bar shows four known prices without inventing volume',
      (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Preview34SymbolDetails(
      symbol: TradeSymbol(
          'XAUUSD', 'Gold', InstrumentKind.gold, TradeSource.ctrader),
      interval: '1h',
      closed: PineChartCandle(TradeCandle(25, 25, 25, 25), 0, 3600000),
      replay: false,
      syntheticDisplay: false,
    )));
    expect(find.text('All four prices are equal'), findsOneWidget);
    final volume = find.byKey(_volume);
    await t.scrollUntilVisible(volume, 80);
    expect(t.widget<Text>(volume).data, 'Unavailable');
    expect(t.takeException(), isNull);
  });

  testWidgets('malformed and forming bars never expose a selectable level',
      (t) async {
    for (final bar in [
      const PineChartCandle(TradeCandle(25, 24, 23, 25), 0, 3600000),
      const PineChartCandle(TradeCandle(2, 3, 0, 1), 0, 3600000),
      const PineChartCandle(TradeCandle(25, 26, 23, 25), 0, 3600000,
          confirmed: false),
    ]) {
      await t.pumpWidget(MaterialApp(
          home: Preview34SymbolDetails(
        symbol: tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT'),
        interval: '1h',
        closed: bar,
        replay: false,
        syntheticDisplay: false,
      )));
      expect(find.byKey(const Key('preview34-symbol-range')), findsNothing);
      expect(find.byKey(_close), findsNothing);
      expect(find.byKey(const Key('preview34-symbol-details-unavailable')),
          findsOneWidget);
    }
  });

  testWidgets('broker source never fills an absent candle or an unknown volume',
      (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Preview34SymbolDetails(
      symbol: TradeSymbol(
          'XAUUSD', 'Gold', InstrumentKind.gold, TradeSource.ctrader),
      interval: '1h',
      closed: null,
      replay: false,
      syntheticDisplay: false,
    )));
    expect(find.text('cTrader'), findsOneWidget);
    expect(find.byKey(const Key('preview34-symbol-details-unavailable')),
        findsOneWidget);
    expect(find.byKey(_close), findsNothing);
  });
}
