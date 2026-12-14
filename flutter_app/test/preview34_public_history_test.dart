import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_public_history.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _first = 1502942400000, _minute = 60000;
const _scope = <String, Object?>{
  'provider': 'binance',
  'venue': 'spot',
  'symbol': 'ETHUSDT',
  'timeframe_ms': _minute,
  'start_ms': _first,
  'end_ms': _first + _minute * 2,
  'closed_at_ms': _first + _minute * 4,
};

Map<String, Object?> reply(
  Map<String, Object?> scope, {
  List<Object?> rows = const [],
  List<Object?> gaps = const [],
}) =>
    {
      'version': 1,
      'generation': 0,
      'ok': true,
      'running': false,
      'cursor': null,
      'length': null,
      'public_window': {...scope, 'rows': rows, 'gaps': gaps},
    };

List<Object?> bar(int open) =>
    [open, open + _minute, '10', '12', '9', '11', '1.5'];
Finder k(String label) => find.byKey(ValueKey(label));

class _Worker implements Preview34PublicHistoryWorker {
  final pending = Completer<Map<String, Object?>>();
  Map<String, Object?>? scope;
  var disposed = false;

  @override
  Future<Map<String, Object?>> publicHistoryWindow(Map<String, Object?> scope) {
    this.scope = scope;
    return pending.future;
  }

  @override
  Future<void> dispose() async => disposed = true;
}


class _RecordingWorker implements Preview34PublicHistoryWorker {
  final scopes = <Map<String, Object?>>[];
  var responseRows = 0;
  var disposals = 0;
  bool reviseAnchor = false;
  bool omitTail = false;
  Completer<Map<String, Object?>>? paused;

  @override
  Future<Map<String, Object?>> publicHistoryWindow(
      Map<String, Object?> scope) async {
    scopes.add(scope);
    if (paused != null) return paused!.future;
    final start = scope['start_ms'] as int;
    final end = scope['end_ms'] as int;
    final rows = <List<Object?>>[
      for (var at = start; at < end; at += _minute) bar(at)
    ];
    if (reviseAnchor) rows.first[6] = '1.25';
    if (omitTail) rows.removeLast();
    responseRows += rows.length;
    return reply(scope, rows: rows, gaps: [
      if (omitTail) [end - _minute, end, 'absent_in_verified_archive'],
    ]);
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _Bookmarks implements PreviewPublicBookmarkStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> save(String bookmark) async => value = bookmark;
  @override
  Future<void> clearIf(String bookmark) async {
    if (value == bookmark) value = null;
  }
}

void main() {
  test('worker rows and explicit gaps exhaust an exact causal slot range', () {
    final good = reply(_scope, rows: [
      bar(_first)
    ], gaps: [
      [_first + _minute, _first + 2 * _minute, 'quarantined_period']
    ]);
    final page = PreviewPublicArchivePage.verify(_scope, good);
    expect(page.candles.single.closeUtcMs, _first + _minute);
    expect(page.gaps.single.reason, 'quarantined_period');

    final bad = [
      reply(_scope, rows: [bar(_first)]),
      reply(_scope, rows: [
        bar(_first),
        bar(_first + _minute),
        bar(_first + 2 * _minute)
      ]),
      reply(_scope, rows: [
        bar(_first),
        bar(_first)
      ], gaps: [
        [_first + _minute, _first + 2 * _minute, 'quarantined_period']
      ]),
      reply(_scope, rows: [
        bar(_first)
      ], gaps: [
        [_first, _first + 2 * _minute, 'quarantined_period']
      ]),
      reply(_scope, rows: [
        bar(_first)
      ], gaps: [
        [_first + _minute, _first + 2 * _minute, 'unexpected']
      ]),
      reply({..._scope, 'symbol': 'BTCUSDT'},
          rows: [bar(_first), bar(_first + _minute)]),
    ];
    for (final object in bad) {
      expect(() => PreviewPublicArchivePage.verify(_scope, object),
          throwsFormatException);
    }
  });

  test('archive replay sends an exact close frontier and rejects gaps',
      () async {
    final worker = _Worker();
    final driver = PreviewPublicArchiveReplay(
        'ETHUSDT', _first + 2 * _minute, () async => worker);
    final close = _first + 2 * _minute;
    await expectLater(driver.read(close + _minute), throwsFormatException);
    expect(worker.scope, isNull);
    final read = driver.read(close);
    final checked = expectLater(read, throwsFormatException);
    await Future<void>.delayed(Duration.zero);
    expect(worker.scope, {..._scope, 'closed_at_ms': close});
    worker.pending.complete(reply(worker.scope!, rows: [
      bar(_first)
    ], gaps: [
      [_first + _minute, close, 'absent_in_verified_archive']
    ]));
    await checked;
    expect(worker.disposed, isTrue);
    driver.close();
  });


  test('32 single closed steps request only one anchor and one new candle',
      () async {
    final worker = _RecordingWorker();
    final driver =
        PreviewPublicArchiveReplay('BTCUSDT', _first + 400 * _minute,
            () async => worker);
    addTearDown(driver.close);
    const firstClose = _first + 128 * _minute;
    for (var step = 0; step <= 32; step++) {
      final close = firstClose + step * _minute;
      final page = await driver.read(close);
      expect(page.map((row) => row.openUtcMs),
          [for (var i = 128; i > 0; i--) close - i * _minute]);
      expect(page.every((row) => row.candle.sourceVolume == 1.5), isTrue);
      expect(worker.scopes.last['end_ms'], close);
      expect(worker.scopes.last['closed_at_ms'], close);
    }
    // Check cumulative IPC rows before page shapes so that the same witness
    // records the full baseline row count on a non-rolling implementation.
    expect(worker.responseRows, 128 + 32 * 2);
    for (var step = 0; step <= 32; step++) {
      final close = firstClose + step * _minute;
      expect(worker.scopes[step]['start_ms'],
          close - (step == 0 ? 128 : 2) * _minute);
    }
    final rewind = await driver.read(firstClose + 3 * _minute);
    expect(rewind.length, 128);
    expect(worker.scopes.last['start_ms'], _first + 3 * _minute);
  });

  test('changed anchor rejects forward frame, retires, then rebuilds',
      () async {
    final first = _RecordingWorker(), replacement = _RecordingWorker();
    final driver = PreviewPublicArchiveReplay(
        'ETHUSDT', _first + 140 * _minute,
        () async => first.scopes.isEmpty ? first : replacement);
    addTearDown(driver.close);
    const close = _first + 130 * _minute;
    await driver.read(close);
    first.reviseAnchor = true;
    await expectLater(driver.read(close + _minute), throwsFormatException);
    expect(first.disposals, 1);
    final retry = await driver.read(close + _minute);
    expect(retry.last.closeUtcMs, close + _minute);
    expect(replacement.scopes.single['start_ms'], _first + 3 * _minute);
  });

  test('cancelled rolling read releases the worker exactly once', () async {
    final first = _RecordingWorker(), replacement = _RecordingWorker();
    final driver = PreviewPublicArchiveReplay('ETHUSDT', _first + 140 * _minute,
        () async => first.scopes.isEmpty ? first : replacement);
    addTearDown(driver.close);
    const close = _first + 130 * _minute;
    await driver.read(close);
    final pending = first.paused = Completer();
    final retired = expectLater(driver.read(close + _minute), throwsFormatException);
    driver.cancel();
    driver.cancel();
    await expectLater(driver.read(close + _minute), throwsFormatException);
    final scope = first.scopes.last;
    final start = scope['start_ms'] as int;
    pending.complete(reply(scope, rows: [
      for (var at = start; at < close + _minute; at += _minute) bar(at)
    ]));
    await retired;
    expect(first.disposals, 1);
    final retry = await driver.read(close + _minute);
    expect(retry.last.closeUtcMs, close + _minute);
    expect(replacement.scopes.single['start_ms'], _first + 3 * _minute);
  });

  test('near listing, a missing newly closed slot is never filled', () async {
    final worker = _RecordingWorker();
    final driver =
        PreviewPublicArchiveReplay('BTCUSDT', _first + 5 * _minute,
            () async => worker);
    addTearDown(driver.close);
    expect((await driver.read(_first + _minute)).length, 1);
    expect((await driver.read(_first + 2 * _minute)).length, 2);
    worker.omitTail = true;
    await expectLater(driver.read(_first + 3 * _minute), throwsFormatException);
    expect(worker.disposals, 1);
  });

  test('closing during worker creation disposes the late lease once', () async {
    final worker = _RecordingWorker();
    final opening = Completer<Preview34PublicHistoryWorker>();
    final driver = PreviewPublicArchiveReplay(
        'ETHUSDT', _first + 10 * _minute, () => opening.future);
    final checked =
        expectLater(driver.read(_first + _minute), throwsFormatException);
    driver.close();
    driver.close();
    opening.complete(worker);
    await checked;
    expect(worker.scopes, isEmpty);
    expect(worker.disposals, 1);
  });

  Future<void> date(WidgetTester tester) async {
    await tester.tap(k('public-history-date'));
    await tester.pumpAndSettle();
    await tester.enterText(
        k('preview34-history-date-input'), '2017-08-17 04:01');
    await tester.pumpAndSettle();
    await tester.ensureVisible(k('preview34-history-date-submit'));
    await tester.tap(k('preview34-history-date-submit'));
    await tester.pumpAndSettle();
  }

  testWidgets('reopen explicitly resumes the exact window and verifies it',
      (tester) async {
    final saved = _Bookmarks();
    final first = _Worker();
    final second = _Worker();
    var opened = 0;
    Widget pane(_Worker worker) => MaterialApp(
            home: Preview34PublicHistoryPane(
          initialSymbol: 'ETHUSDT',
          bookmarks: saved,
          clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
              isUtc: true),
          openWorker: () async {
            opened++;
            return worker;
          },
        ));
    await tester.pumpWidget(pane(first));
    await date(tester);
    expect(opened, 1);
    expect(
        PreviewPublicPendingDownload.decode(saved.value, _first + 4 * _minute)
            ?.end,
        _first + 2 * _minute);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(first.disposed, isTrue);
    first.pending.completeError(StateError('closed route'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(pane(second));
    await tester.pumpAndSettle();
    expect(opened, 1); // No unsolicited network traffic on restart.
    await tester.tap(k('public-history-resume'));
    await tester.pumpAndSettle();
    expect(second.scope, _scope);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    second.pending
        .complete(reply(_scope, rows: [bar(_first), bar(_first + _minute)]));
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsOneWidget);
    expect(saved.value, isNull);
    expect(k('public-history-resume'), findsNothing);
  });

  test('oversized and out-of-frontier bookmarks do not acquire authority', () {
    const closed = _first + _minute * 4;
    final hint = PreviewPublicPendingDownload.prepare(
        'BTCUSDT', _first, closed, closed)!;
    expect(PreviewPublicPendingDownload.decode(hint.encode(), closed)?.symbol,
        'BTCUSDT');
    expect(PreviewPublicPendingDownload.decode(hint.encode(), closed - _minute),
        isNull);
    expect(PreviewPublicPendingDownload.decode('x' * 221, closed), isNull);
    expect(
        PreviewPublicPendingDownload.prepare('XAUUSD', _first, closed, closed),
        isNull);
  });

  testWidgets(
      'Settings exposes the download manager without opening the worker',
      (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Preview34Settings(
      dark: false,
      locale: const Locale('en'),
      onDark: (_) {},
      onLocale: (_) {},
      openPublicHistory: () async {
        opened++;
        return _Worker();
      },
    ))));
    await tester.ensureVisible(k('preview34-public-history'));
    await tester.tap(k('preview34-public-history'));
    await tester.pumpAndSettle();
    expect(find.text('Binance history downloads'), findsOneWidget);
    expect(opened, 0);
  });

  for (final cancel in [false, true]) {
    testWidgets(
        'download pins the route scope and cancel=$cancel fences the reply',
        (tester) async {
      final worker = _Worker();
      await tester.pumpWidget(MaterialApp(
          home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      )));
      await date(tester);
      expect(worker.scope, _scope);
      expect(k('public-history-loading'), findsOneWidget);
      if (cancel) {
        await tester.tap(k('public-history-cancel'));
        await tester.pumpAndSettle();
        expect(worker.disposed, isTrue);
        expect(find.text('Stopping the download…'), findsOneWidget);
        expect(tester.widget<PreviewAction>(k('public-history-date')).onPressed,
            isNull);
      }
      worker.pending
          .complete(reply(_scope, rows: [bar(_first), bar(_first + _minute)]));
      await tester.pumpAndSettle();
      expect(find.byType(PineWorkspaceChart),
          cancel ? findsNothing : findsOneWidget);
      expect(k('public-history-loading'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
