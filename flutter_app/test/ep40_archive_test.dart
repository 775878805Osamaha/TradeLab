import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_public_history.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart' show Preview34PublicHistoryWorker;
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

import 'preview34_public_history_test.dart' show bar, reply;

const _minute = 60000;
const _start = 1502942400000;
const _closed = _start + 130 * _minute;

class _Archive implements Preview34PublicHistoryWorker {
  int reads = 0;
  @override
  Future<Map<String, Object?>> publicHistoryWindow(Map<String, Object?> request) async {
    reads++;
    final from = request['start_ms'] as int;
    final to = request['end_ms'] as int;
    return reply(request, rows: [
      for (var at = from; at < to; at += _minute) bar(at),
    ]);
  }

  @override
  Future<void> dispose() async {}
}

class _Store implements PreviewPublicBookmarkStore {
  int writes = 0;
  String? raw;
  bool refuse = false;
  @override
  Future<String?> read() async {
    if (refuse) throw StateError('storage unavailable');
    return raw;
  }

  @override
  Future<void> save(String bookmark) async {
    writes++;
    raw = bookmark;
  }

  @override
  Future<void> clearIf(String bookmark) async {
    if (raw == bookmark) raw = null;
  }
}

void main() {
  Widget host(String lang, _Archive worker, _Store store) => MaterialApp(
    locale: Locale(lang),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Preview34PublicHistoryPane(
      initialSymbol: 'BTCUSDT',
      clock: () => DateTime.fromMillisecondsSinceEpoch(_closed, isUtc: true),
      bookmarks: store,
      openWorker: () async => worker,
    ),
  );

  for (final lang in ['en', 'ar']) {
    testWidgets('verified archive changes UTC interval in memory $lang', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = _Archive();
      await tester.pumpWidget(host(lang, source, _Store()));
      await tester.pumpAndSettle();
      Future<void> tap(String name) async {
        final target = find.byKey(Key(name));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tap('public-history-latest-reviewed');
      await tap('public-history-open-verified-chart');
      PineWorkspaceChart inspect() =>
          tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      final original = inspect().historicalCandles;
      expect(original, hasLength(128));
      for (final width in [3, 5, 15, 1]) {
        await tap('archive-timeframe');
        await tester.tap(find.text('${width}m').last);
        await tester.pumpAndSettle();
        final chart = inspect();
        final rows = chart.historicalCandles;
        final first = width == 1 ? 2 : width;
        final end = (130 ~/ width) * width;
        expect(rows, hasLength((end - first) ~/ width));
        expect(rows.first.openUtcMs, _start + first * _minute);
        expect(rows.last.closeUtcMs, _start + end * _minute);
        expect(rows.every((r) => r.candle.sourceVolume == width * 1.5), isTrue);
        expect(chart.tradedVolumeIntervalMs, width * _minute);
        expect(chart.fullWitnessLabel, 'BINANCE:BTCUSDT · ${width}m');
        expect(source.reads, 1);
        if (width == 1) expect(rows, same(original));
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('unreadable or future bookmark is never overwritten by manual reads', (tester) async {
    final source = _Archive();
    final store = _Store()..refuse = true;
    await tester.pumpWidget(host('en', source, store));
    await tester.pumpAndSettle();
    final retry = find.byKey(const Key('public-history-retry-bookmark'));
    expect(retry, findsOneWidget);
    store.refuse = false;
    store.raw = '{"version":2}';
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsOneWidget);
    await tester.tap(find.byKey(const Key('public-history-latest-reviewed')));
    await tester.pumpAndSettle();
    expect(store.raw, '{"version":2}');
    expect(store.writes, 0);
    expect(source.reads, 1);
    expect(find.byKey(const Key('public-history-open-verified-chart')), findsOneWidget);
    store.raw = PreviewPublicPendingDownload.prepare('ETHUSDT', _start, _closed - 2*_minute, _closed)!.encode();
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(find.byKey(const Key('public-history-resume')), findsOneWidget);
    expect(source.reads, 1);
  });
}
