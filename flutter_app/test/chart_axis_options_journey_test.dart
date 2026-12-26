import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/screens/chart_screen.dart';
import 'package:tradelab_flutter/theme/tradelab_theme.dart';

Finder _key(String value) => find.byKey(Key(value));

void main() {
  final output = Platform.environment['TRADELAB_AXIS_EVIDENCE'];
  if (output != null) {
    setUpAll(() async {
      for (final (family, variable) in [
        ('Roboto', 'EVIDENCE_ROBOTO'),
        ('Noto Sans Arabic', 'EVIDENCE_ARABIC'),
        ('MaterialIcons', 'EVIDENCE_ICONS'),
      ]) {
        final file = File(Platform.environment[variable]!);
        await (FontLoader(family)
              ..addFont(
                  Future.value(ByteData.sublistView(file.readAsBytesSync()))))
            .load();
      }
    });
  }
  for (final (locale, width, dark) in [
    ('ar', 320.0, true),
    ('en', 320.0, false),
    ('ar', 390.0, false),
    ('en', 390.0, true),
  ]) {
    testWidgets('$locale ${width.toInt()}dp price and time settings are usable',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await tester.binding.setSurfaceSize(Size(width, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var requests = 0;
      final api = MarketApi(client: MockClient((request) async {
        if (request.url.path != '/api/v3/klines') {
          return http.Response('{"error":"isolated synthetic fixture"}', 503);
        }
        ++requests;
        final interval = request.url.queryParameters['interval'];
        final period = switch (interval) {
          '1m' => 60000,
          '15m' => 900000,
          _ => throw StateError('Unexpected candle interval $interval'),
        };
        final start = 1700000000000 ~/ period * period;
        return http.Response(
            jsonEncode(List.generate(120, (i) {
              final open = 35000 + (i % 9) * 8 + i;
              final close = open + (i.isEven ? -7 : 5);
              final stamp = start + i * period;
              return [
                stamp,
                '$open',
                '${open + 10}',
                '${open - 10}',
                '$close',
                '1',
                stamp + period - 1,
              ];
            })),
            200);
      }));
      final market = MarketController(api: api);
      addTearDown(market.dispose);
      const boundary = Key('axis-evidence-root');
      final theme = dark ? TradeTheme.dark() : TradeTheme.light();
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          locale: Locale(locale),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: output == null
              ? theme
              : theme.copyWith(
                  textTheme: theme.textTheme.apply(
                  fontFamily: locale == 'ar' ? 'Noto Sans Arabic' : 'Roboto',
                  fontFamilyFallback: const ['Roboto', 'Noto Sans Arabic'],
                )),
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(body: ChartScreen(controller: market)),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(_key('symbol-picker'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('chart-symbol-search'), 'BTC');
      await tester.pumpAndSettle();
      await tester.tap(_key('chart-symbol-option-BTCUSDT'));
      await tester.pumpAndSettle();
      final axis = _key('chart-price-axis-gesture');
      dynamic chart() => tester
          .widget<CustomPaint>(find
              .descendant(
                of: _key('chart-gesture-area'),
                matching: find.byType(CustomPaint),
              )
              .first)
          .painter;
      final candles = chart().candles;
      final timestamps = List<int>.of(chart().timestamps as List<int>);
      final viewport = chart().viewport;
      final admittedRequests = requests;
      final reset = _key('price-axis-reset-auto');
      const price = 'chart-price-axis-options';
      const time = 'chart-time-axis-options';
      bool? enabled(Finder finder) =>
          tester.widget<Semantics>(finder).properties.enabled;
      void expectReadable(Finder row) {
        final label = tester.widget<Text>(
          find.descendant(of: row, matching: find.byType(Text)).first,
        );
        final surface = tester.widget<Material>(
          find.descendant(of: row, matching: find.byType(Material)).first,
        );
        final l1 = label.style!.color!.computeLuminance();
        final l2 = surface.color!.computeLuminance();
        expect((math.max(l1, l2) + .05) / (math.min(l1, l2) + .05),
            greaterThanOrEqualTo(4.5));
      }

      Future<void> openPrice() async {
        await tester.longPress(axis);
        await tester.pumpAndSettle();
        expect(_key(price), findsOneWidget);
        expect(tester.getRect(_key(price)).left, greaterThanOrEqualTo(0));
        expect(tester.getRect(reset).height, greaterThanOrEqualTo(44));
        expect(reset.hitTestable(), findsOneWidget);
      }

      Future<void> capture(String phase) async {
        if (output == null) return;
        final rendered =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
        await tester.runAsync(() async {
          final image = await rendered.toImage(pixelRatio: 2);
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$output/$locale-${width.toInt()}-$phase.png')
                .writeAsBytesSync(data.buffer
                    .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await openPrice();
      expect(enabled(reset), isFalse);
      var state = tester.widget<Text>(_key('price-axis-range-state')).data;
      expect(state, locale == 'ar' ? 'مدى تلقائي' : 'Automatic range');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.drag(axis, const Offset(0, -57));
      await tester.pumpAndSettle();
      final narrowed = chart().priceScale;
      await openPrice();
      expect(enabled(reset), isTrue);
      state = tester.widget<Text>(_key('price-axis-range-state')).data;
      expect(state, locale == 'ar' ? 'مدى يدوي' : 'Manual range');
      await capture('price-manual');
      final active = _key('price-mode-تلقائي');
      expect(tester.widget<Semantics>(active).properties.selected, isTrue);
      expectReadable(active);
      expectReadable(reset);
      await tester.tap(active);
      await tester.pumpAndSettle();
      expect(chart().priceScale.minimum, narrowed.minimum);
      expect(chart().priceScale.maximum, narrowed.maximum);
      await openPrice();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(_key('chart-reset-price-scale'), findsNothing);
      await openPrice();
      final priceOnly = _key('price-scale-price-only');
      await tester.ensureVisible(priceOnly);
      await tester.pumpAndSettle();
      expect(priceOnly.hitTestable(), findsOneWidget);
      await tester.tap(priceOnly);
      await tester.pumpAndSettle();
      await openPrice();
      expect(tester.widget<Semantics>(priceOnly).properties.toggled, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(_key('chart-time-zone-menu'));
      await tester.pumpAndSettle();
      expect(_key(time), findsOneWidget);
      expect(find.text(locale == 'ar' ? 'صنعاء' : 'Sana’a'), findsOneWidget);
      final sanaa = _key('chart-time-zone-sanaa');
      expect(sanaa.hitTestable(), findsOneWidget);
      await tester.tap(sanaa);
      await tester.pumpAndSettle();
      expect(chart().symbolSettings.timeZone, ChartTimeZone.sanaa);
      final persisted = await const FlutterSecureStorage()
          .read(key: 'tradelab-chart-symbol-settings-v1');
      expect(
          ChartSymbolSettings.decode(persisted!).timeZone, ChartTimeZone.sanaa);
      await tester.tap(_key('chart-time-zone-menu'));
      await tester.pumpAndSettle();
      expect(tester.widget<Semantics>(sanaa).properties.selected, isTrue);
      await capture('time-zone');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(chart().candles, same(candles));
      expect(chart().timestamps, timestamps);
      expect(chart().viewport, same(viewport));
      expect(requests, admittedRequests);
      expect(tester.takeException(), isNull);
    });
  }
}
