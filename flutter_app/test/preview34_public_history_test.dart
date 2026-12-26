import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_public_history.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_panel.dart';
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
  var reads = 0;

  @override
  Future<Map<String, Object?>> publicHistoryWindow(Map<String, Object?> scope) {
    reads++;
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
    final driver = PreviewPublicArchiveReplay(
        'BTCUSDT', _first + 400 * _minute, () async => worker);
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
    final driver = PreviewPublicArchiveReplay('ETHUSDT', _first + 140 * _minute,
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
    final retired =
        expectLater(driver.read(close + _minute), throwsFormatException);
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
    final driver = PreviewPublicArchiveReplay(
        'BTCUSDT', _first + 5 * _minute, () async => worker);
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

  Future<void> date(WidgetTester tester,
      [String utc = '2017-08-17 04:01']) async {
    await tester.tap(k('public-history-date'));
    await tester.pumpAndSettle();
    await tester.enterText(k('preview34-history-date-input'), utc);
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
  test('exact echoed worker scope still rejects unsupported venue or symbol',
      () {
    for (final change in [
      {'symbol': 'XAUUSD'},
      {'venue': 'futures'},
      {'provider': 'other'},
      {'timeframe_ms': 300000},
    ]) {
      final request = {..._scope, ...change};
      expect(
        () => PreviewPublicArchivePage.verify(
          request,
          reply(request, rows: [bar(_first), bar(_first + _minute)]),
        ),
        throwsFormatException,
      );
    }
  });

  testWidgets(
      'verified ETH window opens exact chart with no second worker read',
      (tester) async {
    final worker = _RecordingWorker();
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      ),
    ));
    await date(tester);
    final mini =
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    final chartLink = k('public-history-open-verified-chart');
    await tester.ensureVisible(chartLink);
    await tester.tap(chartLink);
    await tester.pumpAndSettle();
    final route = k('public-history-verified-chart-route');
    final chart = tester.widget<PineWorkspaceChart>(
      find.descendant(of: route, matching: find.byType(PineWorkspaceChart)),
    );
    expect(chart.historicalCandles, same(mini.historicalCandles));
    expect(chart.historicalCandles.map((row) => row.openUtcMs),
        [_first, _first + _minute]);
    expect(chart.verifiedTradedVolume, isTrue);
    expect(find.text('BINANCE:ETHUSDT · 1m'), findsWidgets);
    expect(worker.scopes, [_scope]);
    await tester.tap(k('public-history-verified-chart-back'));
    await tester.pumpAndSettle();
    expect(chartLink, findsOneWidget);
    await tester.tap(k('public-history-BTCUSDT'));
    await tester.pumpAndSettle();
    expect(chartLink, findsNothing);
    expect(k('public-history-verified-bounds'), findsNothing);
    expect(worker.scopes, [_scope]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('gaps gate the chart; rejected replacement retains last receipt',
      (tester) async {
    final worker = _RecordingWorker()..omitTail = true;
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      ),
    ));
    await date(tester);
    expect(find.text('Verified closed candles: 1'), findsOneWidget);
    expect(find.text('Minutes without verified candles: 1'), findsOneWidget);
    expect(k('public-history-open-verified-chart'), findsNothing);
    worker.paused = Completer<Map<String, Object?>>();
    await tester.tap(k('public-history-next'));
    await tester.pumpAndSettle();
    await tester.tap(k('public-history-cancel'));
    await tester.pumpAndSettle();
    final next = worker.scopes.last;
    expect(next['start_ms'], _first + _minute * 2);
    worker.paused!.complete(reply(next,
        rows: [bar(_first + _minute * 2), bar(_first + _minute * 3)]));
    await tester.pumpAndSettle();
    expect(find.text('Verified closed candles: 1'), findsOneWidget);
    expect(find.text('Minutes without verified candles: 1'), findsOneWidget);
    expect(k('public-history-open-verified-chart'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('compact Arabic receipt and chart render without clipping',
      (t) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final directory = Platform.environment['TRADELAB_ARCHIVE_CHART_EVIDENCE'];
    final realReceiptPath =
        Platform.environment['TRADELAB_ARCHIVE_1M_VERIFIED_RECEIPT'];
    final isMarket = realReceiptPath != null;
    final String symbol = isMarket ? 'BTCUSDT' : 'ETHUSDT';
    final count = isMarket ? 128 : 64;
    final evidenceLabel = isMarket ? 'BTCUSDT-2026-12-12-1m' : 'AR-Fixture';
    var theme = preview34Theme(Brightness.dark);
    if (directory != null) {
      const fonts = {
        'ArchiveLatin': '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        'ArchiveArabic':
            '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
        'sans-serif': '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      };
      if (fonts.values.every((file) => File(file).existsSync())) {
        for (final entry in fonts.entries) {
          final loader = FontLoader(entry.key)
            ..addFont(Future.value(
                ByteData.sublistView(File(entry.value).readAsBytesSync())));
          await loader.load();
        }
        theme = preview34Theme(Brightness.dark,
            fontFamily: 'ArchiveArabic',
            fontFamilyFallback: const ['ArchiveLatin', 'ArchiveArabic']);
      }
    }
    const shot = Key('archive-capture');
    final worker = _Worker();
    await t.pumpWidget(RepaintBoundary(
      key: shot,
      child: MaterialApp(
        theme: theme,
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Preview34PublicHistoryPane(
          initialSymbol: symbol,
          openWorker: () async => worker,
          clock: () => isMarket
              ? DateTime.utc(2026, 12, 12, 14, 8)
              : DateTime.utc(2017, 8, 17, 7),
        ),
      ),
    ));
    Future<void> capture(String name) async {
      if (directory == null) return;
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(shot));
      await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File('$directory/$name.png').writeAsBytesSync(bytes.buffer
              .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
    }

    await capture('TradeLab-History-Manager-$evidenceLabel-Linux');
    await date(t, isMarket ? '2026-12-12 14:07' : '2017-08-17 05:03');
    if (isMarket) {
      final bytes = File(realReceiptPath).readAsBytesSync();
      expect(sha256.convert(bytes).toString(),
          '72ff752cbce994516141cb55607af94878ed0f5285572f8c3e0f6522c094b464');
      final qualified = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final window = qualified['public_window'] as Map;
      expect(
          worker.scope!.entries
              .every((field) => window[field.key] == field.value),
          isTrue);
      expect(window['rows'], hasLength(128));
      expect(window['gaps'], isEmpty);
      worker.pending.complete(qualified);
    } else {
      worker.pending.complete(reply(worker.scope!, rows: [
        for (var i = 0; i < 64; i++)
          [
            _first + i * _minute,
            _first + (i + 1) * _minute,
            '${280 + i % 9}',
            '${300 + i % 12}',
            '${274 + i % 7}',
            '${284 + (i * 3) % 15}',
            '${4 + i % 11}.25'
          ],
      ]));
    }
    await t.pumpAndSettle();
    expect(find.text('شموع مغلقة موثّقة: $count'), findsOneWidget);
    expect(find.text('نهاية الطلب (غير مشمولة)'), findsOneWidget);
    final chartLink = k('public-history-open-verified-chart');
    await capture('TradeLab-History-Verified-Coverage-$evidenceLabel-Linux');
    await t.ensureVisible(chartLink);
    await t.tap(chartLink);
    await t.pumpAndSettle();
    expect(k('public-history-verified-chart-route'), findsOneWidget);
    expect(
        t
            .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
            .historicalCandles
            .length,
        count);
    expect(t.takeException(), isNull);
    await capture('TradeLab-History-Verified-Chart-$evidenceLabel-Linux');
    final rawFinder = find.byType(PineWorkspaceChart);
    final element = t.element(rawFinder);
    final closed = t.widget<PineWorkspaceChart>(rawFinder).historicalCandles;
    for (final (kind, id, plot, time) in [
      (
        Preview34HistoricalEventKind.lineBreak,
        'line-break',
        'event-plot',
        'source-time'
      ),
      (Preview34HistoricalEventKind.kagi, 'kagi', 'plot', 'source-time'),
      (
        Preview34HistoricalEventKind.pointAndFigure,
        'point-figure',
        'plot',
        'source-time'
      ),
    ]) {
      await t.tap(k('public-history-verified-chart-type'));
      await t.pumpAndSettle();
      if (kind == Preview34HistoricalEventKind.lineBreak) {
        await capture('TradeLab-Archive-Chart-Type-$evidenceLabel-Linux');
      }
      final choice = k('public-history-event-${kind.name}');
      await t.ensureVisible(choice);
      await t.tap(choice);
      await t.pumpAndSettle();
      final eventRoute = t.widget<Preview34HistoricalEventRoute>(
          find.byType(Preview34HistoricalEventRoute));
      expect(eventRoute.source, same(closed));
      expect(eventRoute.symbol, 'BINANCE:$symbol');
      expect(eventRoute.interval, '1m');
      expect(eventRoute.kind, kind);
      expect(k('preview34-$id-$plot'), findsOneWidget);
      final utc = t.widget<Text>(k('preview34-$id-$time')).data!;
      expect(
          closed.any((bar) =>
              bar.closeUtcMs == DateTime.parse(utc).millisecondsSinceEpoch),
          isTrue);
      expect(k('public-history-verified-chart-route'), findsNothing);
      await capture('TradeLab-Archive-$id-$evidenceLabel-Linux');
      await t.tap(k('preview34-$id-exit'));
      await t.pumpAndSettle();
      expect(t.element(rawFinder), same(element));
      expect(worker.reads, 1);
      expect(t.takeException(), isNull);
    }
  });
  testWidgets('same completed window reopens from the live pane without a read',
      (tester) async {
    final worker = _RecordingWorker();
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      ),
    ));
    await date(tester);
    final original = tester
        .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
        .historicalCandles;
    await tester.tap(k('public-history-BTCUSDT'));
    await tester.pumpAndSettle();
    expect(k('public-history-coverage'), findsNothing);
    await tester.tap(k('public-history-ETHUSDT'));
    await tester.pumpAndSettle();
    await date(tester);
    expect(worker.scopes, [_scope]);
    expect(
        tester
            .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
            .historicalCandles,
        same(original));
  });

  testWidgets(
      'retired request worker is closed once and stale reply is rejected',
      (tester) async {
    final worker = _RecordingWorker()
      ..paused = Completer<Map<String, Object?>>();
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      ),
    ));
    await date(tester);
    expect(worker.scopes, [_scope]);
    await tester.tap(k('public-history-cancel'));
    await tester.pumpAndSettle();
    expect(worker.disposals, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    worker.paused!
        .complete(reply(_scope, rows: [bar(_first), bar(_first + _minute)]));
    await tester.pumpAndSettle();
    expect(worker.disposals, 1);
    expect(find.byType(PineWorkspaceChart), findsNothing);
  });

  testWidgets(
      'latest reviewed request surfaces failures and retries exact scope',
      (tester) async {
    final store = _Bookmarks();
    final busy = _Worker();
    final invalid = _Worker();
    final correct = _RecordingWorker();
    var opens = 0;
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'ETHUSDT',
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        bookmarks: store,
        openWorker: () async {
          opens++;
          if (opens == 1) throw StateError('private engine details');
          return switch (opens) {
            2 => busy,
            3 => invalid,
            _ => correct,
          };
        },
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> tap(String name) async {
      final target = k(name);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(preview34SupportsPublicHistorySymbol('ETHUSDT'), isTrue);
    expect(preview34SupportsPublicHistorySymbol('SOLUSDT'), isFalse);
    await tap('public-history-latest-reviewed');
    expect(find.textContaining('Could not retrieve the Binance window'),
        findsOneWidget);
    expect(find.textContaining('private engine details'), findsNothing);
    expect(k('public-history-open-verified-chart'), findsNothing);

    await tap('public-history-resume');
    final scope = {..._scope, 'end_ms': _first + 4 * _minute};
    expect(busy.scope, scope);
    busy.pending.complete({
      'version': 1,
      'generation': 0,
      'ok': false,
      'cursor': null,
      'error': {'type': 'PublicHistoryUnavailable', 'message': 'busy'},
    });
    await tester.pumpAndSettle();
    expect(find.text('Another archive request is active. Try again.'),
        findsOneWidget);
    expect(busy.disposed, isTrue);
    expect(find.byType(PineWorkspaceChart), findsNothing);

    await tap('public-history-resume');
    expect(invalid.scope, scope);
    invalid.pending.complete(reply({...scope, 'symbol': 'BTCUSDT'}));
    await tester.pumpAndSettle();
    expect(
        find.text('The Binance window failed verification.'), findsOneWidget);
    expect(invalid.disposed, isTrue);
    expect(find.byType(PineWorkspaceChart), findsNothing);

    await tap('public-history-resume');
    expect(correct.scopes, [scope]);
    expect(k('public-history-error'), findsNothing);
    expect(k('public-history-open-verified-chart'), findsOneWidget);
    expect(store.value, isNull);
    await tap('public-history-open-verified-chart');
    expect(k('public-history-verified-chart-route'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopened retry hint admits no stale or wrong-symbol candles',
      (tester) async {
    final store = _Bookmarks()
      ..value = PreviewPublicPendingDownload.prepare(
              'ETHUSDT', _first, _first + 2 * _minute, _first + 4 * _minute)!
          .encode();
    final worker = _Worker();
    await tester.pumpWidget(MaterialApp(
      home: Preview34PublicHistoryPane(
        initialSymbol: 'BTCUSDT',
        bookmarks: store,
        clock: () => DateTime.fromMillisecondsSinceEpoch(_first + 4 * _minute,
            isUtc: true),
        openWorker: () async => worker,
      ),
    ));
    await tester.pumpAndSettle();
    expect(k('public-history-resume'), findsOneWidget);
    expect(worker.scope, isNull);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.tap(k('public-history-resume'));
    await tester.pumpAndSettle();
    expect(worker.scope, _scope);
    worker.pending.complete(reply({..._scope, 'symbol': 'BTCUSDT'},
        rows: [bar(_first), bar(_first + _minute)]));
    await tester.pumpAndSettle();
    expect(k('public-history-error'), findsOneWidget);
    expect(k('public-history-resume'), findsOneWidget);
    expect(k('public-history-open-verified-chart'), findsNothing);
    expect(find.byType(PineWorkspaceChart), findsNothing);
  });
}
