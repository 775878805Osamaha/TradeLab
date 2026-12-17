import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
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
const frame = 300000;
const quarter = 900000;
const captureKey = Key('compare-linux-capture');

PineChartCandle _bar(int i, double base,
    {bool confirmed = true, int period = frame}) {
  final open = base + i * 2 + (i % 3) * 7;
  final close = open + (i.isOdd ? -5 : 7);
  final candle =
      TradeCandle(open, open + 11, open - 8, close, sourceVolume: 1.125);
  return PineChartCandle(candle, t0 + i * period, t0 + (i + 1) * period,
      confirmed: confirmed);
}

PreviewFixture _fixture(String id,
        {int start = 0, int end = 80, int? gap, int period = frame}) =>
    PreviewFixture(
        'Synthetic verification fixture',
        'BINANCE:$id',
        (period ~/ 60000).toString(),
        [
          for (int i = start; i < end; i++)
            if (i != gap)
              _bar(i, id == 'BTCUSDT' ? 72100 : 3120, period: period),
        ],
        const [],
        null);

Finder key(String label) => find.byKey(Key(label));
Future<void> tap(WidgetTester t, Finder control) async {
  await t.ensureVisible(control);
  await t.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget, reason: 'Touch target $control');
  await t.tap(control);
  await t.pumpAndSettle();
}

Future<void> openRoute(WidgetTester t, {bool confirm = true}) async {
  await tap(t, key('preview34-chart-more'));
  await tap(t, key('preview34-compare-option'));
  if (confirm) await tap(t, key('preview-compare-confirm'));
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
      {String locale = 'en', double scale = 1}) async {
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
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

  test('UTC locator does not adjust calendar overflow or substitute a candle', () {
    final pairs = preview34ComparePairs(_fixture('BTCUSDT'),
      _fixture('ETHUSDT', start: 20), t0 + 80 * frame);
    expect(preview34CompareIndexAtUtc(pairs, '2025-12-01 11:40'), 0);
    expect(preview34CompareIndexAtUtc(pairs, '٢٠٢٥-١٢-٠١ ١١:٤٠'), 0);
    expect(preview34CompareIndexAtUtc(pairs, '۲۰۲۵-۱۲-۰۱ ۱۶:۳۵'), pairs.length - 1);
    for (final bad in [
      '2025-12-01 11:39', '2025-12-01 11:42', '2025-12-01 16:40',
      '2025-11-31 11:40', '2025-12-01 24:00', '2025-12-01 10:60',
      '2025-12-01 11:40+03:00', '2025-12-01 11:40:00',
      '2025-12-01T11:40', '2025-12-01 11:40 UTC',
    ]) {
      expect(preview34CompareIndexAtUtc(pairs, bad), isNull, reason: bad);
    }
  });

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale shared viewport presets preserve observed candle identity',
        (t) async {
      final calls = <String>[];
      await mount(t, ValueNotifier(null), (symbol, scale) async {
        calls.add('${symbol.code}:$scale');
        return _fixture(symbol.code, start: symbol.code == 'ETHUSDT' ? 20 : 0);
      }, locale: locale, scale: 1.25);
      await openRoute(t);
      t.view.physicalSize = const Size(240, 700);
      await t.pumpAndSettle();
      String value(String field) => t.widget<Text>(key('preview-compare-$field')).data!;
      Future<void> action(String id) async {
        final target = key(id);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget, reason: id);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      Future<void> preset(String name) async {
        await action('preview-compare-viewport');
        final target = key('preview-compare-viewport-$name');
        expect(t.getSize(target).height, greaterThanOrEqualTo(44));
        await action('preview-compare-viewport-$name');
      }

      await action('preview-compare-locate');
      await action('preview-compare-locator-earliest');
      final earliest = value('utc');
      final originalMain = value('main-ohlc'), originalPeer = value('peer-ohlc');
      await preset('selection');
      expect(value('window'), '1–12 / 60');
      expect(value('utc'), earliest);
      expect(value('main-ohlc'), originalMain);
      expect(value('peer-ohlc'), originalPeer);
      await preset('all');
      expect(value('window'), '1–60 / 60');
      expect(value('utc'), earliest);
      await action('preview-compare-toggle-index');
      expect(key('preview-compare-index-plot'), findsOneWidget);
      await preset('latest');
      expect(value('window'), '33–60 / 60');
      expect(value('utc'), '2025-12-01 16:35 UTC');
      expect(key('preview-compare-index-plot'), findsOneWidget);
      await action('preview-compare-toggle-index');
      expect(value('window'), '33–60 / 60');
      expect(value('main-ohlc'), isNot(originalMain));
      expect(value('peer-ohlc'), isNot(originalPeer));
      expect(calls, ['BTCUSDT:5m', 'ETHUSDT:5m']);
      expect(t.takeException(), isNull);
    });

    testWidgets('$locale UTC locator jumps both panes with unchanged zoom and no fetch', (t) async {
      final calls = <String>[];
      await mount(t, ValueNotifier(null), (symbol, scale) async {
        calls.add('${symbol.code}:$scale');
        return _fixture(symbol.code, start: symbol.code == 'ETHUSDT' ? 20 : 0);
      }, locale: locale, scale: 1.25);
      await openRoute(t);
      t.view.physicalSize = const Size(240, 700);
      await t.pumpAndSettle();
      String value(String field) => t.widget<Text>(key('preview-compare-$field')).data!;
      Future<void> control(String label) async {
        final target = key(label);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget, reason: label);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      final locator = key('preview-compare-locator-input');
      await control('preview-compare-zoom-in');
      await control('preview-compare-locate');
      await control('preview-compare-locator-latest');
      final latestWindow = value('window');
      final latestMain = value('main-ohlc'), latestPeer = value('peer-ohlc');
      expect(value('utc'), '2025-12-01 16:35 UTC');

      await control('preview-compare-locate');
      await t.enterText(locator, '2025-12-01 11:42');
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(key('preview-compare-locator-error'), findsOneWidget);
      expect(value('utc'), '2025-12-01 16:35 UTC');
      expect(value('window'), latestWindow);
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(locator, findsNothing);
      expect(value('window'), latestWindow);

      await control('preview-compare-locate');
      await capture(t, '$locale-utc-locator');
      await t.enterText(locator,
        locale == 'ar' ? '٢٠٢٥-١٢-٠١ ١١:٤٠' : '2025-12-01 11:40');
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(locator, findsNothing);
      expect(value('utc'), '2025-12-01 11:40 UTC');
      expect(value('main-ohlc'), 'O 72154.00  H 72165.00  L 72146.00  C 72161.00');
      expect(value('peer-ohlc'), 'O 3174.00  H 3185.00  L 3166.00  C 3181.00');
      expect(value('window'), '1–23 / 60');
      await capture(t, '$locale-utc-match');

      await control('preview-compare-locate');
      await control('preview-compare-locator-latest');
      expect(value('utc'), '2025-12-01 16:35 UTC');
      expect(value('window'), latestWindow);
      expect(value('main-ohlc'), latestMain);
      expect(value('peer-ohlc'), latestPeer);
      await control('preview-compare-locate');
      await control('preview-compare-locator-earliest');
      expect(value('utc'), '2025-12-01 11:40 UTC');
      expect(value('window'), '1–23 / 60');
      await control('preview-compare-back');
      expect(key('preview34-symbol'), findsOneWidget);
      expect(calls, ['BTCUSDT:5m', 'ETHUSDT:5m']);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('open UTC picker retires without applying any stale selection', (t) async {
    final retired = Completer<void>();
    var active = true, requests = 0;
    await t.pumpWidget(MaterialApp(home: Preview34MarketCompare(
      primary: _fixture('BTCUSDT'),
      companion: 'BINANCE:ETHUSDT',
      cutoff: t0 + 80 * frame,
      loadPeer: () async {
        requests++;
        return _fixture('ETHUSDT');
      },
      retired: retired.future,
      current: () => active,
      cancel: () {},
    )));
    await t.pumpAndSettle();
    await tap(t, key('preview-compare-confirm'));
    await tap(t, key('preview-compare-locate'));
    expect(key('preview-compare-locator-latest'), findsOneWidget);
    active = false;
    retired.complete();
    await t.pumpAndSettle();
    expect(key('preview-compare-locator-retired'), findsOneWidget);
    expect(key('preview-compare-locator-latest'), findsNothing);
    expect(key('preview-compare-locator-input'), findsNothing);
    expect(requests, 1);
  });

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

  testWidgets('retiring a paired view removes both indexed prices', (t) async {
    final retired = Completer<void>();
    var active = true;
    await t.pumpWidget(MaterialApp(home: Preview34MarketCompare(
      primary: _fixture('BTCUSDT'),
      companion: 'BINANCE:ETHUSDT',
      cutoff: t0 + 80 * frame,
      loadPeer: () async => _fixture('ETHUSDT'),
      retired: retired.future,
      current: () => active,
      cancel: () {},
    )));
    await t.pumpAndSettle();
    await tap(t, key('preview-compare-confirm'));
    await tap(t, key('preview-compare-toggle-index'));
    expect(key('preview-compare-index-main'), findsOneWidget);
    active = false;
    retired.complete();
    await t.pumpAndSettle();
    expect(key('preview-compare-index-main'), findsNothing);
    expect(key('preview-compare-index-peer'), findsNothing);
    expect(key('preview-compare-toggle-index'), findsNothing);
    expect(t.widget<Text>(key('preview-compare-status')).data,
        'The comparison context ended.');
  });

  testWidgets(
    '15m selection requests independently aligned 15m and preserves the parent',
    (t) async {
      final calls = <String>[];
      await mount(t, ValueNotifier(null), (symbol, interval) async {
        calls.add('${symbol.code}:$interval');
        return _fixture(
          symbol.code,
          period: interval == '15m' ? quarter : frame,
        );
      });
      await tap(t, key('preview34-interval'));
      await tap(t, key('preview34-interval-option-15m'));
      await openRoute(t);
      expect(calls, ['BTCUSDT:5m', 'BTCUSDT:15m', 'ETHUSDT:15m']);
      expect(
        t.widget<Text>(key('preview-compare-frame')).data,
        contains('15m'),
      );
      expect(
        t.widget<Text>(key('preview-compare-utc')).data,
        '2025-12-02 05:45 UTC',
      );
      final before = t.widget<Text>(key('preview-compare-utc')).data;
      await tap(t, key('preview-compare-previous'));
      expect(
        t.widget<Text>(key('preview-compare-utc')).data,
        '2025-12-02 05:30 UTC',
      );
      expect(t.widget<Text>(key('preview-compare-utc')).data, isNot(before));
      await capture(t, 'en-15m');
      await tap(t, key('preview-compare-back'));
      expect(key('preview34-interval'), findsOneWidget);
      expect(calls.length, 3);
      await tap(t, key('preview34-interval'));
      await tap(t, key('preview34-interval-option-1m'));
      await tap(t, key('preview34-chart-more'));
      expect(key('preview34-compare-option'), findsNothing);
    },
  );

  test('relative comparison indexes independently and keeps original closes', () {
    final pairs = preview34ComparePairs(_fixture('BTCUSDT'),
        _fixture('ETHUSDT', start: 20), t0 + 80 * frame);
    final index = preview34CompareIndexed(pairs)!;
    expect(index, hasLength(60));
    expect(index.first, (main: 100.0, peer: 100.0));
    for (var i = 0; i < pairs.length; i++) {
      expect(index[i].main, closeTo(
          pairs[i].main.candle.close * 100 / pairs.first.main.candle.close, 1e-11));
      expect(index[i].peer, closeTo(
          pairs[i].peer.candle.close * 100 / pairs.first.peer.candle.close, 1e-11));
    }
    expect(pairs.first.main.candle.close, _fixture('BTCUSDT').candles[20].candle.close);
    expect(() => index.clear(), throwsUnsupportedError);
    expect(preview34CompareIndexed(pairs.take(7).toList()), isNull);
  });

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale index shares the exact UTC cursor with raw panes', (t) async {
      final visited = <String>[];
      await mount(t, ValueNotifier(null), (symbol, interval) async {
        visited.add('${symbol.code}:$interval');
        return _fixture(symbol.code, start: symbol.code == 'ETHUSDT' ? 20 : 0);
      }, locale: locale, scale: 1.25);
      await openRoute(t);
      String value(String suffix) =>
          t.widget<Text>(key('preview-compare-$suffix')).data!;
      final utc = value('utc'), window = value('window'), raw = value('main-ohlc');
      await tap(t, key('preview-compare-toggle-index'));
      expect(key('preview-compare-index-plot'), findsOneWidget);
      expect(key('preview-compare-main-ohlc'), findsNothing);
      expect(value('utc'), utc);
      expect(value('window'), window);
      expect(value('index-anchor'), '2025-12-01 11:45 UTC');
      final lastIndex = value('index-main');
      await tap(t, key('preview-compare-zoom-in'));
      expect(value('window'), isNot(window));
      expect(value('index-main'), lastIndex);
      expect(value('index-anchor'), '2025-12-01 11:45 UTC');
      await tap(t, key('preview-compare-locate'));
      await tap(t, key('preview-compare-locator-earliest'));
      expect(value('index-main'), 'BTCUSDT · 100.000');
      expect(value('index-peer'), 'ETHUSDT · 100.000');
      expect(value('utc'), '2025-12-01 11:40 UTC');
      final selected = value('utc'), selectedWindow = value('window');
      await tap(t, key('preview-compare-toggle-index'));
      expect(value('main-ohlc'), isNot(raw));
      expect(value('utc'), selected);
      expect(value('window'), selectedWindow);
      expect(visited, ['BTCUSDT:5m', 'ETHUSDT:5m']);
      expect(t.takeException(), isNull);
    });
  }

  test(
      '15m scope refuses smaller candles relabeled or with a different close boundary',
      () {
    final primary = _fixture('BTCUSDT', period: quarter);
    final raw5m = _fixture('ETHUSDT');
    final relabeled = PreviewFixture(
      '',
      raw5m.symbol,
      '15',
      raw5m.candles,
      const [],
      null,
    );
    final cutoff = t0 + 80 * quarter;
    for (final peer in [
      raw5m,
      relabeled,
      _fixture('ETHUSDT', period: quarter, end: 79),
    ]) {
      expect(
        () => preview34ComparePairs(primary, peer, cutoff),
        throwsFormatException,
      );
    }
    expect(
      preview34ComparePairs(
        primary,
        _fixture('ETHUSDT', period: quarter),
        cutoff,
      ),
      hasLength(80),
    );
  });

  test(
      'signed endpoint returns and Pearson correlation agree with independent series',
      () {
    PreviewCompareResearch run(List<double> btc, List<double> eth) {
      PineChartCandle bar(double close, int i) => PineChartCandle(
            TradeCandle(close, close, close, close, sourceVolume: 1),
            t0 + frame * i,
            t0 + frame * (i + 1),
          );
      PreviewFixture series(String id, List<double> values) => PreviewFixture(
            '',
            'BINANCE:$id',
            '5',
            [for (var i = 0; i < values.length; i++) bar(values[i], i)],
            const [],
            null,
          );
      return preview34CompareResearch(preview34ComparePairs(
        series('BTCUSDT', btc),
        series('ETHUSDT', eth),
        t0 + frame * btc.length,
      ));
    }

    const main = [1.0, 2.0, 1.0, 4.0, 2.0, 8.0, 4.0, 8.0];
    final anti = run(main, main.map((close) => 8 / close).toList());
    expect(anti.mainLogReturn, closeTo(math.log(8), 1e-14));
    expect(anti.peerLogReturn, closeTo(-math.log(8), 1e-14));
    expect(anti.correlation, closeTo(-1, 1e-14));
    expect(anti.returnCount, 7);
    expect(anti.firstCloseUtcMs, t0 + frame);
    expect(anti.lastCloseUtcMs, t0 + frame * 8);
    expect(run(main, main).correlation, closeTo(1, 1e-14));
    expect(run(main, List.filled(8, 2)).correlation, isNull);
    expect(run(main, const [1, 2, 4, 8, 16, 32, 64, 128]).correlation, isNull);
  });

  testWidgets(
      'paired research stays within admitted window and restores cursor',
      (t) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    var requests = 0;
    await mount(t, symbols, (s, scale) async {
      requests++;
      return _fixture(s.code);
    });
    await openRoute(t);
    await tap(t, key('preview-compare-previous'));
    final previous = t.widget<Text>(key('preview-compare-utc')).data;
    await tap(t, key('preview-compare-research'));
    expect(key('preview-compare-main-plot'), findsNothing);
    expect(
        t.widget<Text>(key('preview-compare-research-sample')).data, '79 / 80');
    await tap(t, key('preview-compare-research-scope-visible'));
    expect(t.widget<Text>(key('preview-compare-research-sample')).data, '27 / 28');
    final scopeAll = key('preview-compare-research-scope-all');
    // The preceding tap may scroll the first option out of the lazy ListView.
    // Return to the start as a user would, then assert and tap the real control.
    final researchScroll = find.descendant(
        of: key('preview-compare-research-panel'),
        matching: find.byType(Scrollable));
    await t.scrollUntilVisible(scopeAll, -72, scrollable: researchScroll);
    expect(scopeAll.hitTestable(), findsOneWidget);
    await tap(t, scopeAll);
    expect(t.widget<Text>(key('preview-compare-research-sample')).data, '79 / 80');
    expect(requests, 2);
    await tap(t, key('preview-compare-research-back'));
    expect(t.widget<Text>(key('preview-compare-utc')).data, previous);
    await tap(t, key('preview-compare-research'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.widget<Text>(key('preview-compare-utc')).data, previous);
    await tap(t, key('preview-compare-research'));
    // The duplicate footer remains accessible even when it starts off-screen.
    await t.scrollUntilVisible(key('preview-compare-research-close'), 120,
        scrollable: find.descendant(
            of: key('preview-compare-research-panel'),
            matching: find.byType(Scrollable)));
    await tap(t, key('preview-compare-research-close'));
    expect(t.widget<Text>(key('preview-compare-utc')).data, previous);
    await tap(t, key('preview-compare-research'));
    symbols.value = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
    t.binding
        .scheduleFrame(); // Chart applies external market picks post-frame.
    await t.pumpAndSettle();
    expect(key('preview-compare-research-panel'), findsNothing);
    expect(find.text('The comparison context ended.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  final sourceReceipt = Platform.environment['TRADELAB_COMPARE_PUBLIC_RECEIPT'];
  final source15 = Platform.environment['TRADELAB_COMPARE_PUBLIC_15M_RECEIPT'];
  for (final useArchive15 in [false, true]) {
    final source = useArchive15 ? source15 : sourceReceipt;
    final scale = useArchive15 ? '15m' : '5m';
    final stride = useArchive15 ? quarter : frame;
    final mainClose = useArchive15 ? 85024.5 : 85393.1;
    final peerClose = useArchive15 ? 2740.8 : 2752.17;
    testWidgets(
        'captured Binance public Spot $scale rows reach both displayed panes at the same UTC',
        (t) async {
      final receipt = jsonDecode(File(source!).readAsStringSync()) as Map;
      expect(receipt['provider'], 'Binance Spot');
      expect(receipt['interval'], scale);
      final series = receipt['series'] as Map;
      final combined = <String, PreviewFixture>{};
      for (final ticker in ['BTCUSDT', 'ETHUSDT']) {
        final rows = (series[ticker] as List).cast<List>();
        expect(rows.length, 80);
        for (var i = 0; i < rows.length; i++) {
          expect(rows[i][0], (receipt['startUtcMs'] as int) + i * stride);
          expect(rows[i][1], (rows[i][0] as int) + stride);
        }
        double value(List row, int i) => double.parse(row[i] as String);
        combined[ticker] = PreviewFixture(
            'Binance Spot public archive window',
            'BINANCE:$ticker',
            (stride ~/ 60000).toString(),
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
      final pairs = preview34ComparePairs(combined['BTCUSDT']!,
          combined['ETHUSDT']!, receipt['endUtcMs'] as int);
      expect(pairs, hasLength(80));
      expect(pairs.last.main.candle.close, mainClose);
      expect(pairs.last.peer.candle.close, peerClose);
      var loads = 0;
      await mount(t, ValueNotifier(null), (symbol, selected) async {
        loads++;
        if (useArchive15 && selected == '5m') return _fixture(symbol.code);
        expect(selected, scale);
        return combined[symbol.code]!;
      }, locale: 'ar');
      if (useArchive15) {
        await tap(t, key('preview34-interval'));
        await tap(t, key('preview34-interval-option-15m'));
      }
      await openRoute(t, confirm: false);
      if (useArchive15) {
        expect(t.widget<Text>(key('preview-compare-setup-cutoff')).data,
            '2025-12-01 20:00 UTC');
        await capture(t, 'ar-real-public-15m-preflight');
      }
      await tap(t, key('preview-compare-confirm'));
      expect(t.widget<Text>(key('preview-compare-utc')).data,
          useArchive15 ? '2025-12-01 19:45 UTC' : '2025-12-01 16:35 UTC');
      expect(t.widget<Text>(key('preview-compare-main-ohlc')).data,
          contains(mainClose.toString()));
      expect(t.widget<Text>(key('preview-compare-peer-ohlc')).data,
          contains(peerClose.toString()));
      expect(t.takeException(), isNull);
      await capture(t, useArchive15 ? 'ar-real-public-15m' : 'ar-real-public');
      final pinnedLoads = loads;
      final row = pairs[20];
      final requested = DateTime.fromMillisecondsSinceEpoch(
        row.main.openUtcMs, isUtc: true,
      ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
      await tap(t, key('preview-compare-locate'));
      await t.enterText(key('preview-compare-locator-input'), requested);
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(t.widget<Text>(key('preview-compare-utc')).data, '$requested UTC');
      expect(t.widget<Text>(key('preview-compare-main-ohlc')).data,
          endsWith('C ${row.main.candle.close.toStringAsFixed(2)}'));
      expect(t.widget<Text>(key('preview-compare-peer-ohlc')).data,
          endsWith('C ${row.peer.candle.close.toStringAsFixed(2)}'));
      expect(loads, pinnedLoads);
      await capture(t, 'ar-real-public-$scale-utc-match');
      await tap(t, key('preview-compare-toggle-index'));
      expect(key('preview-compare-index-plot'), findsOneWidget);
      await capture(t, 'ar-real-public-$scale-base-100');
      await tap(t, key('preview-compare-toggle-index'));
      await tap(t, key('preview-compare-locate'));
      await tap(t, key('preview-compare-locator-latest'));
      expect(loads, pinnedLoads);
      if (useArchive15) {
        await tap(t, key('preview-compare-research'));
        String? read(String name) =>
            t.widget<Text>(key('preview-compare-research-$name')).data;
        expect(read('sample'), '79 / 80');
        expect(read('scope'), '2025-12-01 00:15 UTC\n2025-12-01 20:00 UTC');
        expect(read('main'), '-4.480%');
        expect(read('peer'), '-6.231%');
        expect(read('latest'), '+0.334% / +0.191%');
        expect(
            t
                .widget<Text>(key('preview-compare-research-latest'))
                .textDirection,
            TextDirection.ltr);
        expect(read('correlation'), '0.9073');
        await capture(t, 'ar-real-public-15m-research');
      }
    }, skip: source == null);
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale preflight owns the explicit peer and the selected frame',
        (t) async {
      final calls = <String>[];
      final symbols = ValueNotifier<TradeSymbol?>(null);
      await mount(t, symbols, (s, period) async {
        calls.add('${s.code}:$period');
        return _fixture(s.code, period: period == '15m' ? quarter : frame);
      }, locale: locale);
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      t.binding.scheduleFrame();
      await t.pumpAndSettle();
      await tap(t, key('preview34-interval'));
      await tap(t, key('preview34-interval-option-15m'));
      await tap(t, key('preview34-chart-more'));
      expect(find.text('BTCUSDT / ETHUSDT · 15m'), findsOneWidget);
      await tap(t, key('preview34-compare-option'));
      expect(calls, ['BTCUSDT:5m', 'ETHUSDT:5m', 'ETHUSDT:15m']);
      expect(
          t.widget<Text>(key('preview-compare-setup-primary')).data, 'ETHUSDT');
      expect(t.widget<Text>(key('preview-compare-setup-frame')).data,
          'Binance Spot · 15m');
      expect(t.widget<Text>(key('preview-compare-setup-cutoff')).data,
          '2025-12-02 06:00 UTC');
      expect(
          find.text(
              locale == 'ar' ? 'قارن مع BTCUSDT' : 'Compare with BTCUSDT'),
          findsOneWidget);
      await capture(t, '$locale-15m-preflight');
      await tap(t, key('preview-compare-cancel'));
      expect(calls.length, 3);
      await openRoute(t);
      expect(calls.last, 'BTCUSDT:15m');
      expect(calls.length, 4);
      expect(key('preview-compare-main-plot'), findsOneWidget);
    });
  }

  testWidgets('retirement in preflight never opens the now-stale peer',
      (t) async {
    final calls = <String>[];
    final symbols = ValueNotifier<TradeSymbol?>(null);
    await mount(t, symbols, (s, _) async {
      calls.add(s.code);
      return _fixture(s.code);
    });
    await openRoute(t, confirm: false);
    expect(key('preview-compare-confirm'), findsOneWidget);
    symbols.value = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
    t.binding.scheduleFrame();
    await t.pumpAndSettle();
    expect(key('preview-compare-confirm'), findsNothing);
    expect(find.text('The comparison context ended.'), findsOneWidget);
    expect(calls, ['BTCUSDT']);
  });

  testWidgets('invalid local closed window never requests the peer', (t) async {
    final calls = <String>[];
    await mount(t, ValueNotifier(null), (s, _) async {
      calls.add(s.code);
      return _fixture(s.code, gap: 50);
    });
    await openRoute(t, confirm: false);
    expect(key('preview-compare-confirm'), findsNothing);
    expect(find.text('A complete matching window could not be verified.'),
        findsOneWidget);
    expect(calls, ['BTCUSDT']);
  });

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
