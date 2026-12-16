import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_timeframe_favorites.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

class _Store extends Preview34FrameFavoriteStore {
  _Store(this.values);
  final Map<TradeSource, String> values;
  int writes = 0;
  @override
  Future<String?> read(TradeSource source) async => values[source];
  @override
  Future<void> write(TradeSource source, String raw) async {
    values[source] = raw;
    writes++;
  }
}

void main() {
  final evidence = Platform.environment['TRADELAB_FRAME_FAVORITES_PNG'];
  if (evidence != null) {
    setUpAll(() async {
      for (final font in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
        final bytes = File('/usr/share/fonts/truetype/noto/$font.ttf').readAsBytesSync();
        await (FontLoader(font)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
  }
  test('versioned, bounded favorites accept only real supported frames', () {
    const backed = ['15m', '1m', '1D'];
    expect(Preview34FrameFavorites.decode(null, backed), isEmpty);
    final raw = Preview34FrameFavorites.encode(['1D', '1m'], backed);
    expect(Preview34FrameFavorites.decode(raw, backed), ['1D', '1m']);
    expect(Preview34FrameFavorites.decode(
      Preview34FrameFavorites.encode([], backed), backed), isEmpty);
    expect(() => Preview34FrameFavorites.decode(raw, ['1m']), throwsFormatException);
    expect(() => Preview34FrameFavorites.encode(['1m', '1m'], backed), throwsFormatException);
    expect(() => Preview34FrameFavorites.decode(
      '{"version":1,"frames":["2D"]}', backed), throwsFormatException);
    expect(() => Preview34FrameFavorites.decode(
      '{"version":1,"frames":[],"symbol":"BTC"}', backed), throwsFormatException);
    expect(() => Preview34FrameFavorites.decode('x' * 193, backed), throwsFormatException);
    expect(Preview34FrameFavoriteStore.key(TradeSource.ctrader),
      isNot(Preview34FrameFavoriteStore.key(TradeSource.binance)));
  });

  for (final ar in [false, true]) {
    testWidgets('mobile timeframe favorites persist; old same-venue menu retires ar=$ar', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 760);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final calls = <(String, String)>[];
      final settings = <TradeSource, String>{};
      var store = _Store(settings);

      const capture = Key('timeframe-favorites-capture');
      Future<void> mount() async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await t.pumpWidget(RepaintBoundary(
          key: capture,
          child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: evidence == null ? null : preview34Theme(Brightness.light,
            fontFamily: 'NotoSans-Regular',
            fontFamilyFallback: const ['NotoSansArabic-Regular']),
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: Preview34ChartScreen(
            active: true, symbols: symbols, onAccount: () => fail('No account'),
            onImmersive: (_) {}, frameFavoriteStore: store,
            loadMarket: (symbol, frame) async {
              calls.add((symbol.code, frame));
              return PreviewFixture('Synthetic candles', 'BINANCE:${symbol.code}', frame,
                [const PineChartCandle(TradeCandle(10, 12, 9, 11, sourceVolume: 1), 0, 60000)],
                const [], null);
            },
          )),
        )));
        await t.pumpAndSettle();
      }

      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        final target = key(id);
        expect(target, findsOneWidget);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await mount();
      await tap('preview34-interval');
      expect(key('preview34-interval-favorites'), findsNothing);
      await tap('preview34-manage-frame-favorites');
      await tap('preview34-favorite-frame-1D');
      await tap('preview34-favorite-frame-15m');
      await tap('preview34-save-frame-favorites');
      expect(store.writes, 1);
      expect(settings.keys, [TradeSource.binance]);
      expect(calls, [('BTCUSDT','5m')]);

      store = _Store(settings);
      await mount();
      await tap('preview34-interval');
      expect(key('preview34-interval-favorite-1D'), findsOneWidget);
      expect(key('preview34-interval-favorite-15m'), findsOneWidget);
      if (evidence != null && ar) {
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File(evidence).writeAsBytesSync(png.buffer.asUint8List(
              png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await tap('preview34-interval-favorite-15m');
      expect(calls.last, ('BTCUSDT','15m'));
      expect(calls.where((c) => c.$2 == '15m'), hasLength(1));
      await tap('preview34-interval');
      await tap('preview34-manage-frame-favorites');
      await tap('preview34-favorite-frame-1D');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(store.writes, 0);

      await tap('preview34-interval');
      expect(key('preview34-interval-favorite-1D'), findsOneWidget);
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      await t.pumpAndSettle();
      expect(calls.last, ('ETHUSDT','15m'));
      final before = calls.length;
      await tap('preview34-interval-favorite-1D');
      expect(calls, hasLength(before)); // old sheet may not select for new BTC/ETH scope.
      expect(calls.last, ('ETHUSDT','15m'));
      expect(t.takeException(), isNull);
    });
  }
}
