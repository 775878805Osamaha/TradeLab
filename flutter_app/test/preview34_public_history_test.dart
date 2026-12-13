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
