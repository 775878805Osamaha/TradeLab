import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_compare.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const t0 = 1764583200000;
const frame = preview34CompareStepMs;
const captureKey = Key('compare-linux-capture');

PineChartCandle _bar(int i, double base, {bool confirmed = true}) {
  final open = base + i * 2 + (i % 3) * 7;
  final close = open + (i.isOdd ? -5 : 7);
  final candle =
      TradeCandle(open, open + 11, open - 8, close, sourceVolume: 1.125);
  return PineChartCandle(candle, t0 + i * frame, t0 + (i + 1) * frame,
      confirmed: confirmed);
}

PreviewFixture _fixture(String id, {int start = 0, int end = 80, int? gap}) =>
    PreviewFixture(
        'Synthetic verification fixture',
        'BINANCE:$id',
        '5',
        [
          for (int i = start; i < end; i++)
            if (i != gap) _bar(i, id == 'BTCUSDT' ? 72100 : 3120),
        ],
        const [],
        null);

Finder key(String label) => find.byKey(Key(label));
Future<void> tap(WidgetTester t, Finder control) async {
  await t.ensureVisible(control);
  await t.tap(control);
  await t.pumpAndSettle();
}

Future<void> openRoute(WidgetTester t) async {
  await tap(t, key('preview34-chart-more'));
  await tap(t, key('preview34-compare-option'));
}

Future<void> capture(WidgetTester t, String suffix) async {
  final dir = Platform.environment['TRADELAB_COMPARE_EVIDENCE'];
  if (dir == null) return;
  final boundary =
      t.renderObject<RenderRepaintBoundary>(find.byKey(captureKey));
  await t.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final info = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('$dir/TradeLab-Compare-$suffix-Linux.png').writeAsBytesSync(
        info.buffer.asUint8List(info.offsetInBytes, info.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  const fonts = {
    'CompareLatin': '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    'CompareArabic':
        '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
  };
  final withFonts = Platform.environment['TRADELAB_COMPARE_EVIDENCE'] != null &&
      fonts.values.every((path) => File(path).existsSync());
  if (withFonts) {
    setUpAll(() async {
      for (final entry in fonts.entries) {
        await (FontLoader(entry.key)
              ..addFont(Future.value(
                  ByteData.sublistView(File(entry.value).readAsBytesSync()))))
            .load();
      }
    });
  }

  test(
      'exact close horizon, contiguous same-grid intersection and immutable identity',
      () {
    final primary = _fixture('BTCUSDT');
    final peer = _fixture('ETHUSDT', start: 30);
    final matched = preview34ComparePairs(primary, peer, t0 + 80 * frame);
    expect(matched, hasLength(50));
    expect(matched.first.main.openUtcMs, t0 + 30 * frame);
    expect(identical(matched.last.peer, peer.candles.last), true);
    expect(() => matched.clear(), throwsUnsupportedError);
    final mutable = _fixture('ETHUSDT');
    mutable.candles[79] = _bar(79, 3140, confirmed: false);
    for (final rejected in [
      mutable,
      _fixture('ETHUSDT', end: 79),
      _fixture('ETHUSDT', end: 81),
      _fixture('ETHUSDT', gap: 67),
      _fixture('ETHUSDT', start: 75),
      _fixture('BTCUSDT'),
      _fixture('XAUUSD'),
      PreviewFixture('', peer.symbol, '1', peer.candles, const [], null),
    ]) {
      expect(() => preview34ComparePairs(primary, rejected, t0 + 80 * frame),
          throwsFormatException);
    }
  });

  Future<void> mount(WidgetTester t, ValueNotifier<TradeSymbol?> symbols,
      Future<PreviewFixture> Function(TradeSymbol, String) loader,
      {String locale = 'en'}) async {
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(symbols.dispose);
    await t.pumpWidget(RepaintBoundary(
      key: captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(
            locale == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: withFonts ? 'CompareLatin' : null,
            fontFamilyFallback: withFonts ? const ['CompareArabic'] : null),
        home: Material(
            child: Preview34ChartScreen(
          active: true,
          symbols: symbols,
          loadMarket: loader,
          onAccount: () => fail('Compare does not open broker/account'),
          onImmersive: (_) {},
        )),
      ),
    ));
    await t.pumpAndSettle();
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        'real $locale compact route shares selection, pan and zoom across panes',
        (t) async {
      final visited = <String>[];
      await mount(t, ValueNotifier(null), (symbol, scale) async {
        visited.add('${symbol.code}:$scale');
        return _fixture(symbol.code, start: symbol.code == 'ETHUSDT' ? 20 : 0);
      }, locale: locale);
      await openRoute(t);
      expect(visited, ['BTCUSDT:5m', 'ETHUSDT:5m']);
      final main = key('preview-compare-main-plot');
      final peer = key('preview-compare-peer-plot');
      String value(String suffix) =>
          t.widget<Text>(key('preview-compare-$suffix')).data!;
      expect(main, findsOneWidget);
      expect(peer, findsOneWidget);
      final firstTime = value('utc');
      final firstMain = value('main-ohlc'), firstPeer = value('peer-ohlc');
      await t.tap(peer);
      await t.pumpAndSettle();
      expect(value('utc'), isNot(firstTime));
      expect(value('main-ohlc'), isNot(firstMain));
      expect(value('peer-ohlc'), isNot(firstPeer));
      expect(value('utc'), '2025-12-01 15:30 UTC');
      expect(key('preview-compare-time-ruler'), findsOneWidget);
      final beforePinch = value('window');
      final center = t.getCenter(peer);
      final leftFinger =
          await t.startGesture(center - const Offset(19, 0), pointer: 11);
      final rightFinger =
          await t.startGesture(center + const Offset(19, 0), pointer: 12);
      await leftFinger.moveBy(const Offset(-25, 0));
      await rightFinger.moveBy(const Offset(25, 0));
      await t.pumpAndSettle();
      await leftFinger.up();
      await rightFinger.up();
      await t.pumpAndSettle();
      expect(value('window'), isNot(beforePinch));
      final firstWindow = value('window');
      await tap(t, key('preview-compare-zoom-in'));
      expect(value('window'), isNot(firstWindow));
      final zoomedWindow = value('window');
      await t.drag(main, const Offset(80, 0));
      await t.pumpAndSettle();
      expect(value('window'), isNot(zoomedWindow));
      await capture(t, locale);
      await tap(t, key('preview-compare-back'));
      expect(key('preview34-symbol'), findsOneWidget);
      expect(visited, ['BTCUSDT:5m', 'ETHUSDT:5m']);
      await tap(t, key('preview34-replay'));
      await tap(t, key('preview34-chart-more'));
      expect(key('preview34-compare-option'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  final sourceReceipt = Platform.environment['TRADELAB_COMPARE_PUBLIC_RECEIPT'];
  testWidgets(
      'captured Binance public Spot rows reach both displayed panes at the same UTC',
      (t) async {
    final receipt = jsonDecode(File(sourceReceipt!).readAsStringSync()) as Map;
    expect(receipt['provider'], 'Binance Spot');
    expect(receipt['interval'], '5m');
    final source = receipt['series'] as Map;
    final combined = <String, PreviewFixture>{};
    for (final ticker in ['BTCUSDT', 'ETHUSDT']) {
      final rows = (source[ticker] as List).cast<List>();
      expect(rows.length, 80);
      for (var i = 0; i < rows.length; i++) {
        expect(rows[i][0], (receipt['startUtcMs'] as int) + i * frame);
        expect(rows[i][1], (rows[i][0] as int) + frame);
      }
      double value(List row, int i) => double.parse(row[i] as String);
      combined[ticker] = PreviewFixture(
          'Binance Spot public archive window',
          'BINANCE:$ticker',
          '5',
          [
            for (final row in rows)
              PineChartCandle(
                  TradeCandle(value(row, 2), value(row, 3), value(row, 4),
                      value(row, 5),
                      sourceVolume: value(row, 6)),
                  row[0] as int,
                  row[1] as int),
          ],
          const [],
          null);
    }
    final pairs = preview34ComparePairs(
        combined['BTCUSDT']!, combined['ETHUSDT']!, receipt['endUtcMs'] as int);
    expect(pairs, hasLength(80));
    expect(pairs.last.main.candle.close, 85393.1);
    expect(pairs.last.peer.candle.close, 2752.17);
    await mount(t, ValueNotifier(null), (symbol, scale) async {
      expect(scale, '5m');
      return combined[symbol.code]!;
    }, locale: 'ar');
    await openRoute(t);
    expect(t.widget<Text>(key('preview-compare-utc')).data,
        '2025-12-01 16:35 UTC');
    expect(t.widget<Text>(key('preview-compare-main-ohlc')).data,
        contains('85393.1'));
    expect(t.widget<Text>(key('preview-compare-peer-ohlc')).data,
        contains('2752.17'));
    expect(t.takeException(), isNull);
    await capture(t, 'ar-real-public');
  }, skip: sourceReceipt == null);

  testWidgets('market switch retires a late peer and never displays it',
      (t) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    final slow = Completer<PreviewFixture>();
    await mount(
        t,
        symbols,
        (s, _) =>
            s.code == 'ETHUSDT' ? slow.future : Future.value(_fixture(s.code)));
    await openRoute(t);
    expect(key('preview-compare-status'), findsOneWidget);
    symbols.value = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
    await t.pumpAndSettle();
    slow.complete(_fixture('ETHUSDT'));
    await t.pumpAndSettle();
    expect(find.text('The comparison context ended.'), findsOneWidget);
    expect(key('preview-compare-main-plot'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('peer with a raw gap fails without replacing parent chart',
      (t) async {
    await mount(t, ValueNotifier(null),
        (s, _) async => _fixture(s.code, gap: s.code == 'ETHUSDT' ? 70 : null));
    await openRoute(t);
    expect(find.text('A complete matching window could not be verified.'),
        findsOneWidget);
    expect(key('preview-compare-main-plot'), findsNothing);
    await tap(t, key('preview-compare-back'));
    expect(key('preview34-symbol'), findsOneWidget);
  });
}
