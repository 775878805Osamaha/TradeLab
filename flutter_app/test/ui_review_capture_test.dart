import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/main.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/theme/tradelab_theme.dart';

import 'chart_visual_evidence_test.dart' show loadEvidenceFont;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadEvidenceFont('Roboto', 'EVIDENCE_ROBOTO');
    await loadEvidenceFont('Noto Sans Arabic', 'EVIDENCE_ARABIC');
    await loadEvidenceFont('MaterialIcons', 'EVIDENCE_ICONS');
  });
  for (final dark in [false, true]) {
    testWidgets('actual shell screenshots dark=$dark', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = MockClient((request) async {
        if (request.url.path == '/api/v3/klines') {
          return http.Response(jsonEncode(List.generate(120, (i) {
            final ms = 1700000000000 + i * 900000;
            final open = 35000 + 60 * math.sin(i * .2) + i;
            final close = open + (i.isEven ? 15 : -12);
            return [ms, open.toStringAsFixed(2),
              (math.max(open, close) + 8).toStringAsFixed(2),
              (math.min(open, close) - 8).toStringAsFixed(2),
              close.toStringAsFixed(2), '1', ms + 899999];
          })), 200);
        }
        if (request.url.path == '/api/v3/ticker/price') {
          final symbol = request.url.queryParameters['symbol'];
          return http.Response(jsonEncode({'symbol': symbol,
            'price': symbol == 'BTCUSDT' ? '35048.69' : '1800.12'}), 200);
        }
        return http.Response('{"error":"offline review"}', 503);
      });
      final market = MarketController(api: MarketApi(client: client));
      addTearDown(market.dispose);
      const root = Key('review-shell');
      final theme = dark ? TradeTheme.dark() : TradeTheme.light();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(textTheme: theme.textTheme.apply(
          fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'])),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (_, child) => Directionality(textDirection: TextDirection.rtl,
          child: child!),
        home: RepaintBoundary(key: root, child: TradeLabShell(
          controller: market, darkMode: dark, onDarkModeChanged: (_) {})),
      ));
      await tester.pumpAndSettle();
      final dir = Directory('build/ui_review')..createSync(recursive: true);
      Future<void> capture(String screen) async {
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(root));
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          } finally { image.dispose(); }
        });
        expect(bytes, isNotNull);
        File('${dir.path}/${dark ? "dark" : "light"}-$screen.png').writeAsBytesSync(bytes!);
      }
      await tester.tap(find.byKey(const Key('symbol-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BTCUSDT').last);
      await tester.pumpAndSettle();
      await capture('chart');
      for (final (label, screen) in [
        ('قائمة المراقبة', 'markets'), ('النتائج', 'results'), ('الحساب', 'account')
      ]) {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        await capture(screen);
      }
      File('${dir.path}/${dark ? "dark" : "light"}.json').writeAsStringSync(jsonEncode({
        'source': 'actual TradeLabShell from reviewed PR731 source 028d54ee',
        'quotes': 'offline synthetic mock prices; no live accounts',
        'dimensions': '390x844 logical, 780x1688 png',
        'device_capture': false,
      }));
    });
  }
}
