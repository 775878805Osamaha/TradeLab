import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_price_alerts.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_spot_alerts.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_spot_scan.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_markets_browse.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

final _now = DateTime.utc(2025, 3, 3, 12);
final _stamp = _now.millisecondsSinceEpoch;
final _btc = tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT');
const _step = 300000;

PreviewFixture _fixture(int last, {bool confirmed = true, bool gap = false,
    String symbol = 'BINANCE:BTCUSDT', int length = 40}) =>
    PreviewFixture('Test', symbol, '5', [
      for (var i = length - 1; i >= 0; i--)
        if (!gap || i != 2)
          PineChartCandle(
            TradeCandle(90, 115, 80, last - i * _step > _stamp ? 110 : 90,
                sourceVolume: 12),
            last - (i + 1) * _step, last - i * _step,
            confirmed: i != 0 || confirmed,
          ),
    ], const [], null);

Future<void> _tap(WidgetTester t, String id) async {
  final item = find.byKey(Key(id));
  expect(item, findsOneWidget);
  await t.ensureVisible(item);
  await t.pumpAndSettle();
  await t.tap(item);
  await t.pumpAndSettle();
}

Widget _app(bool ar, Widget child) => MaterialApp(
  locale: Locale(ar ? 'ar' : 'en'),
  supportedLocales: const [Locale('ar'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: preview34Theme(Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  test('filters parse localized bounds and require verified turnover metadata for counts', () {
    final scan = Ep40SpotScan.parse(['٢٥٫٥', '۱۰۰', '-٢', '٢', '2'])!;
    final quote = PreviewMarketStat.decode('BTCUSDT', {
      'symbol': 'BTCUSDT', 'lastPrice': '25.5', 'priceChangePercent': '2',
      'closeTime': _stamp, 'openTime': _stamp - 86400000, 'count': 2,
      'openPrice': '25', 'highPrice': '26', 'lowPrice': '24',
      'volume': '2', 'quoteVolume': '50.5',
    }, _stamp);
    expect(scan.accepts(quote), isTrue);
    expect(scan.accepts(PreviewMarketStat('BTCUSDT', 25.5, 2, _stamp)), isFalse);
    expect(scan.accepts(null), isFalse);
    expect(Ep40SpotScan.parse(['2', '1', '', '', '']), isNull);
    expect(Ep40SpotScan.parse(['', '', 'NaN', '', '']), isNull);
    expect(Ep40SpotScan.parse(['', '', '-101', '', '']), isNull);
    expect(Ep40SpotScan.parse(['', '', '', '', '1.1']), isNull);
  });

  test('only consecutive confirmed Spot closes may trigger once, gaps pause', () {
    final book = ChartAlertBook();
    addTearDown(book.dispose);
    final old = Ep40SpotCloses.read(_btc, '5m', _fixture(_stamp), _stamp)!;
    final next = _stamp + _step;
    final fresh = Ep40SpotCloses.read(_btc, '5m', _fixture(next), next)!;
    for (final invalid in [
      _fixture(next, confirmed: false), _fixture(next, gap: true),
      _fixture(next, symbol: 'BINANCE:ETHUSDT'), _fixture(_stamp),
      _fixture(next + _step),
    ]) {
      expect(Ep40SpotCloses.read(_btc, '5m', invalid, next), isNull);
    }
    expect(Ep40SpotCloses.read(_btc, '3m', _fixture(next), next), isNull);
    expect(book.arm(old.scope, 100, ChartAlertDirection.above, old.bars.last), isTrue);
    expect(old.observe(book).fired, isEmpty);
    expect(fresh.observe(book).fired.single.triggeredAt, next);
    expect(fresh.observe(book).fired, isEmpty);
    expect(book.arm(old.scope, 100, ChartAlertDirection.above, old.bars.last), isTrue);
    final disconnected = Ep40SpotCloses.read(_btc, '5m',
        _fixture(next, length: 1), next)!;
    expect(disconnected.observe(book).paused, 1);
    expect(book.items.last.paused, isTrue);
    expect(book.items.last.triggered, isFalse);
  });

  for (final ar in [true, false]) {
    testWidgets('scanner filters current page without dropping subscriptions ar=$ar', (t) async {
      final quotes = ValueNotifier({
        'BTCUSDT': PreviewMarketStat('BTCUSDT', 100, 2, _stamp),
        'ETHUSDT': PreviewMarketStat('ETHUSDT', 25, -2, _stamp),
      });
      addTearDown(quotes.dispose);
      final pages = <List<String>>[];
      await t.pumpWidget(_app(ar, ValueListenableBuilder(
        valueListenable: quotes,
        builder: (_, values, child) => Preview34MarketsBrowse(
          quotes: values, refreshing: false, onRefresh: () {}, onChart: (_) {},
          clock: () => _now,
          onVisibleMarkets: (symbols) => pages.add(symbols.map((s) => s.code).toList()),
        ),
      )));
      await t.pumpAndSettle();
      await _tap(t, 'ep40-scan-open');
      await t.enterText(find.byKey(const Key('ep40-scan-field-2')), ar ? '١' : '1');
      await _tap(t, 'ep40-scan-apply');
      final btc = find.byKey(const Key('preview34-markets-row-BTCUSDT'));
      final eth = find.byKey(const Key('preview34-markets-row-ETHUSDT'));
      expect(btc, findsOneWidget);
      expect(eth, findsNothing);
      quotes.value = {
        'BTCUSDT': PreviewMarketStat('BTCUSDT', 100, 3, _stamp - 91000),
        'ETHUSDT': PreviewMarketStat('ETHUSDT', 26, 1, _stamp),
      };
      await t.pumpAndSettle();
      expect(btc, findsNothing);
      expect(eth, findsOneWidget);
      expect(pages.single, containsAll(['BTCUSDT', 'ETHUSDT']));
      await _tap(t, 'ep40-scan-open');
      await _tap(t, 'ep40-scan-clear');
      expect(btc, findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('chart alert route saves and checks the next verified close ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 850);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      Future<void> mount(int stamp) async {
        await t.pumpWidget(_app(ar, Preview34ChartScreen(
          symbols: symbols, active: true, onAccount: () {}, onImmersive: (_) {},
          loadMarket: (symbol, interval) async => _fixture(stamp),
          alertClock: () => DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true),
        )));
        await t.pumpAndSettle();
        if (stamp > _stamp) {
          expect(find.byKey(const Key('ep40-spot-alert-notice')), findsOneWidget);
          expect(find.byKey(const Key('preview34-chart-more')).hitTestable(), findsOneWidget);
        }
        await _tap(t, 'preview34-chart-more');
        await _tap(t, 'chart-workspace');
        await _tap(t, 'workspace-spot-alerts');
      }

      await mount(_stamp);
      await t.enterText(find.byKey(const Key('price-alert-target')), ar ? '١٠٠' : '100');
      await _tap(t, 'price-alert-arm');
      expect(find.text(ar ? 'مسلّح · ينتظر إغلاقًا جديدًا' : 'Watching for the next close'),
          findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await mount(_stamp + _step);
      expect(find.textContaining(ar ? 'تحقق عند إغلاق 110' : 'Triggered at close 110'),
          findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
