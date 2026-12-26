import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';

final _market = PreviewDeepCoverage(
  symbol: 'TEST:DEMO', timeframe: '1D',
  firstUtc: DateTime.utc(2021), endUtc: DateTime.utc(2022),
  interval: const Duration(days: 1), candles: 365, maxRunBars: 365,
);

PreviewDeepEquityPoint _point(int day, double equity, double? dd) => (
  openMs: _market.firstUtc.add(Duration(days: day)).millisecondsSinceEpoch,
  equity: equity, drawdown: dd,
);

PreviewDeepReceipt _receipt({
  String archive = 'a', String market = 'b', String hash = 'c',
  String profit = '2.01', int bars = 365, String equity = '102.01',
  List<PreviewDeepEquityPoint> points = const [],
}) => PreviewDeepReceipt(
  window: (start: _market.firstUtc,
      end: _market.firstUtc.add(Duration(days: bars))),
  processed: bars,
  sha256: hash * 64,
  marketProvenance: PreviewDeepMarketProvenance(
    archiveSha256: archive * 64, marketSha256: market * 64,
  ),
  broker: PreviewDeepBrokerSummary(
    fills: 4, closedTrades: 2, equity: equity, netProfit: profit,
    openProfit: '0', maxDrawdown: '4.0', equityCurve: points,
  ),
);

class _Driver implements PreviewDeepDriver {
  @override
  PreviewDeepCoverage get coverage => _market;

  int starts = 0;

  @override
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  }) async {
    starts++;
    onProcessed(365);
    return _receipt(hash: 'd', profit: '3.01', equity: '103.01');
  }
}

void main() {
  test('same market comparison preserves exact decimals and incomplete overlap', () {
    final a = _receipt(profit: '9007199254740992.01', points: [
      _point(0, 100, 0), _point(4, 98, 2), _point(10, 99, 1),
      _point(364, 102.01, null),
    ]);
    final b = _receipt(hash: 'f', profit: '9007199254740992.02', points: [
      _point(0, 100, 0), _point(9, 99, 1), _point(10, 98, 2),
      _point(364, 102.01, 0),
    ]);
    final result = comparePreviewDeepReports(_market, a, b);
    expect(result.block, isNull);
    expect(result.sameReceipt, isFalse);
    expect(result.fieldDifferences, 1);
    expect(result.shared, 3);
    expect([result.onlySaved, result.onlyCurrent], [1, 1]);
    expect(result.drawdowns, 2);
    expect([result.equityDifferences, result.drawdownDifferences], [1, 1]);
    expect(result.firstDifferenceUtc, DateTime.utc(2021, 1, 11));
  });

  test('different scopes, missing hashes and malformed samples cannot compare', () {
    PreviewComparisonBlock? block(PreviewDeepReceipt r) =>
        comparePreviewDeepReports(_market, _receipt(), r).block;
    expect(block(_receipt(bars: 364)), PreviewComparisonBlock.scope);
    for (final r in [_receipt(market: 'f'), _receipt(archive: 'e'), _receipt(archive: '')]) {
      expect(block(r), PreviewComparisonBlock.provenance);
    }
    for (final rows in [
      [_point(0, 100, 0), _point(0, 101, 0), _point(364, 102.01, 0)],
      [_point(0, 100, 5), _point(364, 102.01, 0)],
      [_point(0, double.nan, 0), _point(364, 102.01, 0)],
      [_point(0, 100, 0), _point(364, 103, 0)],
      [_point(0, 100, 0), _point(363, 102.01, 0)],
    ]) {
      expect(block(_receipt(points: rows)), PreviewComparisonBlock.malformed);
    }
    expect(block(_receipt(profit: '1e999')), PreviewComparisonBlock.malformed);
  });

  test('matching totals alone do not invent a drawdown or equity trace', () {
    final d = comparePreviewDeepReports(_market, _receipt(), _receipt());
    expect(d.sameReceipt, isTrue);
    expect(d.fieldDifferences, 0);
    expect(d.firstDifferenceUtc, isNull);
    expect(d.shared, 0);
    expect(d.drawdowns, 0);
  });

  testWidgets('a replacement report scope cannot save or compare a previous run', (tester) async {
    final driver = _Driver();
    PreviewDeepReportAccess access() => PreviewDeepReportAccess(
      current: () => true,
      save: (_) async => fail('stale report save'),
      read: () async => _receipt(),
    );
    final scope = ValueNotifier(access());
    addTearDown(scope.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: preview34Theme(Brightness.light),
      home: ValueListenableBuilder<PreviewDeepReportAccess>(
        valueListenable: scope,
        builder: (_, value, child) => PreviewDeepBacktest(driver: driver, reportAccess: value),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deep-run')));
    await tester.pumpAndSettle();
    scope.value = access();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deep-save-report')), findsNothing);
    final open = find.byKey(const Key('deep-open-saved-report'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deep-saved-report')), findsOneWidget);
    expect(find.byKey(const Key('deep-saved-comparison')), findsNothing);
    expect(driver.starts, 1);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('$lang reopen compares without rerunning, saving or exporting', (tester) async {
      final driver = _Driver();
      var reads = 0, saves = 0, copies = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copies++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.binding.setSurfaceSize(const Size(410, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        home: PreviewDeepBacktest(
          driver: driver,
          reportAccess: PreviewDeepReportAccess(
            current: () => true,
            save: (_) async { saves++; },
            read: () async { reads++; return _receipt(); },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        final target = find.byKey(Key(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tap('deep-run');
      await tap('deep-open-saved-report');
      expect(find.byKey(const Key('deep-saved-report')), findsOneWidget);
      await tap('deep-saved-comparison');
      final field = tester.widget<Text>(find.byKey(const Key('deep-compare-field-3')));
      expect(field.data, '2.01 → 3.01');
      expect(field.textDirection, TextDirection.ltr);
      expect(find.textContaining(lang == 'ar' ? 'إجمالي الرسوم' : 'Fee total'), findsOneWidget);
      expect([driver.starts, reads, saves, copies], [1, 1, 0, 0]);
      expect(tester.takeException(), isNull);
    });
  }
}
