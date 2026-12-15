import 'dart:io';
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
      expect(
          t.widget<Text>(find.byKey(_close)).textDirection, TextDirection.ltr);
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
      final volume = find.byKey(_volume);
      await t.scrollUntilVisible(volume, 80);
      expect(t.widget<Text>(volume).data, '2.125');
      expect(requests, 1);
      expect(t.takeException(), isNull);
    });
  }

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
