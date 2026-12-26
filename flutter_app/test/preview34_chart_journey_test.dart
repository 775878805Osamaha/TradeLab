import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ctrader.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_studies.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_paper_journal.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/paper/paper_trade_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

class _ChartPaperQuotes implements PaperQuoteProvider {
  int reads = 0;
  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    reads++;
    expect(symbol.source, TradeSource.binance);
    return MarketQuote(symbol: symbol.code, source: TradeSource.binance,
      bid: 999, ask: 1001, timestampMs: DateTime.now().millisecondsSinceEpoch);
  }
}

class _ChartPaperStore implements PaperJournalStore {
  final entries = <LedgerEntry>[];
  @override
  Future<List<LedgerEntry>> list(String accountKey) async {
    expect(accountKey, 'local:guest');
    return List.of(entries);
  }
  @override
  Future<void> add(LedgerEntry entry) async {
    // Match SQLite's generated identity, not the unsaved entry placeholder.
    entries.add(LedgerEntry(
      id: entries.length + 1, accountKey: entry.accountKey, kind: entry.kind,
      timestampMs: entry.timestampMs, symbol: entry.symbol, side: entry.side,
      quantity: entry.quantity, entryPrice: entry.entryPrice,
      exitPrice: entry.exitPrice, fee: entry.fee, amount: entry.amount,
      openedAtMs: entry.openedAtMs,
    ));
  }
  @override
  Future<void> delete(String accountKey, int id) async => throw UnimplementedError();
  @override
  Future<void> closeTrade(String accountKey, int id,
      {required double exitPrice, required int timestampMs}) async {
    expect(accountKey, 'local:guest');
    final i = entries.indexWhere((row) =>
        row.id == id && row.accountKey == accountKey && row.kind == LedgerKind.openTrade);
    expect(i, isNonNegative);
    final row = entries[i];
    entries[i] = LedgerEntry(id: id, accountKey: accountKey,
      kind: LedgerKind.closedTrade, timestampMs: timestampMs,
      symbol: row.symbol, side: row.side, quantity: row.quantity,
      openedAtMs: row.openedAtMs, entryPrice: row.entryPrice, exitPrice: exitPrice);
  }
  @override
  Future<void> close() async {}
}

const _host = MethodChannel('tradelab.engineering33');

PreviewFixture syntheticChartFixture(TradeSymbol symbol, String interval, {int count = 80}) {
  // Synthetic prices only in test. The actual entrypoint always uses Binance
  // or a local user-selected fixture; this generator is not in the app.
  final step = (interval == '15m' ? 15 : 5) * 60000;
  return PreviewFixture(
    'Synthetic host acceptance',
    'BINANCE:${symbol.code}',
    '${step ~/ 60000}',
    List.unmodifiable([
      for (var i = 0; i < count; i++)
        PineChartCandle(
          TradeCandle(
            799 + i.toDouble(),
            802 + i.toDouble(),
            798 + i.toDouble(),
            801 + i.toDouble(),
            sourceVolume: 10,
          ),
          1700000000000 + i * step,
          1700000000000 + (i + 1) * step,
        ),
    ]),
    const [],
    null,
  );
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 220; attempt++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Expected integrated preview state was not reached');
}

final class _DelayingPrivateSession implements Preview34PineSession {
  _DelayingPrivateSession(this.delegate);
  final Preview34PineSession delegate;
  Completer<void>? holdResult;
  bool deferredReady = false;
  int calls = 0;
  int invalidations = 0;

  @override
  Future<List<PineWorkspaceLane>> evaluate(
    PreviewFixture fixture, PineWorkspaceSnapshot value,
  ) async {
    calls++;
    final hold = holdResult;
    final result = await delegate.evaluate(fixture, value);
    if (hold != null) {
      deferredReady = true;
      await hold.future;
    }
    return result;
  }

  @override
  Future<PineWorkspaceSnapshot> load() => delegate.load();
  @override
  Future<void> save(PineWorkspaceSnapshot value) => delegate.save(value);
  @override
  Future<PineReplayPlaybackWorker> openReplay(
    PreviewFixture fixture, PineWorkspaceSnapshot value,
  ) => delegate.openReplay(fixture, value);
  @override
  void invalidate() {
    invalidations++;
    delegate.invalidate();
  }

  @override
  Future<void> close() => delegate.close();
}

final class _FailingReplaySession implements Preview34PineSession {
  final opening = Completer<PineReplayPlaybackWorker>();
  int opens = 0;
  PineReplayPlaybackWorker? replacement;
  @override
  Future<PineWorkspaceSnapshot> load() async => PineWorkspaceSnapshot([
    PineWorkspaceScript(
      id: 'device-witness',
      title: 'EMA witness',
      kind: PineLaneKind.indicator,
      source: '//@version=6\nindicator("witness")\nplot(ta.ema(close,20))',
      inputs: const {},
      enabled: true,
    ),
  ]);
  @override
  Future<void> save(PineWorkspaceSnapshot value) async {}
  @override
  Future<List<PineWorkspaceLane>> evaluate(PreviewFixture fixture,
      PineWorkspaceSnapshot value) async => const [];
  @override
  Future<PineReplayPlaybackWorker> openReplay(PreviewFixture fixture,
      PineWorkspaceSnapshot value) {
    opens++;
    if (opens > 1 && replacement != null) return Future.value(replacement!);
    return opening.future;
  }
  @override
  void invalidate() {}
  @override
  Future<void> close() async {}
}

final class _HeldSeek implements PineReplayPlaybackWorker {
  final result = Completer<Map<String, Object?>>();
  int? requested;
  bool disposed = false;

  @override
  Future<Map<String, Object?>> seek(int cursor) {
    requested = cursor;
    return result.future;
  }

  void release(int close) {
    final cursor = requested!;
    result.complete({
      'ok': true, 'cursor': cursor, 'length': 256,
      'frame': <String,Object?>{'cursor': cursor, 'time_close': close},
      'drawings': <String,Object?>{},
    });
  }

  @override
  Future<void> dispose() async { disposed = true; }
}

void main() {
  for (final action in ['interval', 'symbol', 'cancel', 'wrong-close']) {
    testWidgets('pending Pine seek retires safely on $action', (tester) async {
    final session = _FailingReplaySession();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      Preview34ChartScreen(
        active: true,
        symbols: symbols,
        onAccount: () {},
        onImmersive: (_) {},
        openPine: () async => session,
        loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval, count: 256),
      ),
    )));
    await tester.pumpAndSettle();
    // The library opens the local Pine runtime on demand.
    await tester.tap(find.byKey(const Key('preview34-pine')));
    await tester.pumpAndSettle();
    expect(find.text('EMA witness'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pump();
    expect(session.opens, 1);
    PineWorkspaceChart chart() =>
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));

      final prior = _HeldSeek();
      final newer = _HeldSeek();
      session.replacement = newer;
      session.opening.complete(prior);
      await tester.pump();
      await tester.pump();
      expect(prior.requested, 60);
      const close = 1700000000000 + 60 * 300000;
      if (action == 'wrong-close') {
        prior.release(close + 300000);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview34-replay-failure')), findsOneWidget);
        expect(chart().playback, isNull);
        expect(chart().historicalCandles, hasLength(60));
        return;
      }
      if (action == 'cancel') {
        await tester.tap(find.byKey(const Key('preview34-replay-cancel-retry')));
      } else if (action == 'interval') {
        await tester.tap(find.byKey(const Key('preview34-interval')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        final choice = find.byKey(const Key('preview34-interval-option-15m'));
        await tester.ensureVisible(choice);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(choice);
      } else {
        symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      }
      for (var i=0; i<8; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      expect(prior.disposed, isTrue);
      final expected = action == 'interval' ? 20 : 60;
      if (action != 'cancel') {
        expect(newer.requested, expected);
        expect(chart().historicalCandles, hasLength(expected));
        newer.release(close);
      }
      await tester.pumpAndSettle();
      final accepted = chart().playback!;
      expect(accepted.cursor, expected);
      expect(accepted.frame['time_close'], close);
      prior.release(close);
      await tester.pumpAndSettle();
      expect(chart().playback, same(accepted));
      expect(chart().fullWitnessLabel, contains(action == 'symbol' ? 'ETHUSDT' : 'BTCUSDT'));
      expect(find.byKey(const Key('preview34-replay-failure')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }


  testWidgets('Arabic paper audit keeps negative signs and percent with values',
      (tester) async {
    const symbol = TradeSymbol(
      'BTCUSDT', 'Bitcoin', InstrumentKind.crypto, TradeSource.binance,
    );
    final store = _ChartPaperStore();
    await store.add(const LedgerEntry(
      id: 0, accountKey: 'local:guest', kind: LedgerKind.closedTrade,
      timestampMs: 1700000000000, symbol: 'BTCUSDT', side: PaperSide.buy,
      quantity: 1, entryPrice: 100, exitPrice: 101, fee: 2.5,
    ));
    final quotes = _ChartPaperQuotes();
    final journal = PaperJournalController(store: store);
    addTearDown(journal.dispose);
    await journal.useAccount(null);
    final service = PaperTradeService(quotes: quotes, journal: journal);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: Preview34PaperJournal(symbol: symbol, service: service)),
    ));
    await tester.tap(find.text('مراجعة الدفتر'));
    await tester.pumpAndSettle();
    expect(find.textContaining('صافي المحقق: \u2066-1.5\u2069'), findsOneWidget);
    expect(find.textContaining('نسبة الربح: \u20660.0%\u2069'), findsOneWidget);
    expect(find.textContaining('الربح/الخسارة: \u2066-1.5\u2069'), findsOneWidget);
    expect(quotes.reads, 0);
  });

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every((key) => env[key] != null);

  test('market boundary excludes gold from the Binance HTTP transport', () async {
    var requests = 0;
    final api = Preview34ClosedCandles(client: MockClient((request) async {
      requests++;
      fail('Unexpected market HTTP request');
    }));
    addTearDown(api.close);
    final gold = tradeSymbols.firstWhere((symbol) => symbol.code == 'XAUUSD');
    expect(gold.source, TradeSource.ctrader);
    await expectLater(preview34LoadMarket(gold, '5m', api),
        throwsA(isA<MarketDataException>()));
    expect(requests, 0);
  });

  testWidgets('Advanced Chart records verified Binance ask locally and hides paper trading in Replay',
      (tester) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final store = _ChartPaperStore();
    final quotes = _ChartPaperQuotes();
    final lateTrade = Completer<BinanceTradeRange>();
    const frame = Key('paper-journal-evidence-frame');
    final evidence = env['TRADELAB_PAPER_JOURNAL_EVIDENCE'];
    if (evidence != null) {
      await tester.runAsync(() async {
        final loader = FontLoader('PaperEvidence')
          ..addFont(Future.value(ByteData.sublistView(
            File(env['EVIDENCE_ROBOTO']!).readAsBytesSync(),
          )));
        await loader.load();
      });
    }
    final theme = ThemeData.dark();
    await tester.pumpWidget(RepaintBoundary(key: frame, child: MaterialApp(
      theme: evidence == null ? null : theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: 'PaperEvidence'),
      ),
      home: Scaffold(body: Preview34ChartScreen(
      active: true, symbols: symbols, onAccount: () {}, onImmersive: (_) {},
      openPine: () async => throw StateError('test disables runtime'),
      loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval, count: 256),
      loadOlderMarket: (symbol, interval, endUtcMs) async => throw StateError('no paging requested'),
      paperQuoteProvider: quotes, paperJournalStore: store,
      loadRange: (_) => lateTrade.future,
    )))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-chart-more')));
    await tester.pumpAndSettle();
    final paper = find.byKey(const Key('preview34-chart-paper-local'));
    await tester.ensureVisible(paper);
    await tester.tap(paper);
    await tester.pumpAndSettle();
    expect(find.text('ASK: 1001.0'), findsOneWidget);
    expect(store.entries, isEmpty);
    final open = find.byKey(const Key('paper-open-local-position'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record simulation'));
    await tester.pumpAndSettle();
    expect(quotes.reads, 1);
    expect(store.entries.single.entryPrice, 1001);
    expect(store.entries.single.accountKey, 'local:guest');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    final more = find.byKey(const Key('preview34-chart-more'));
    await tester.tap(more.hitTestable());
    await tester.pumpAndSettle();
    final journal = find.byKey(const Key('preview34-chart-paper-journal'));
    await tester.ensureVisible(journal);
    await tester.tap(journal.hitTestable());
    await tester.pumpAndSettle();
    final position = find.byKey(const Key('preview34-paper-position-1'));
    expect(position, findsOneWidget);
    expect(quotes.reads, 1, reason: 'readback needs no market quote');
    await tester.tap(position.hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('Device receipt time (UTC)'), findsOneWidget);
    expect(find.textContaining('Simulated exit: 999.0'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview34-paper-confirm-close')));
    await tester.pumpAndSettle();
    expect(store.entries.single.kind, LedgerKind.closedTrade);
    expect(store.entries.single.exitPrice, 999);
    expect(find.textContaining('P/L: -2.0'), findsOneWidget);
    final reconcile = find.text('Reconcile journal');
    await tester.ensureVisible(reconcile);
    await tester.tap(reconcile);
    await tester.pumpAndSettle();
    expect(find.textContaining('Open: 0 · Closed: 1'), findsOneWidget);
    expect(find.textContaining('Gross P/L: -2.0'), findsOneWidget);
    expect(find.textContaining('Recorded closed fees: 0.0'), findsOneWidget);
    expect(find.textContaining('Net realized: -2.0'), findsOneWidget);
    expect(find.textContaining('1 losses'), findsOneWidget);
    Future<void> capturePaper(String name) async {
      if (evidence == null) return;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File('$evidence/$name.png').writeAsBytesSync(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          image.dispose();
        }
      });
    }
    await capturePaper('paper-journal-en');
    await tester.tap(reconcile);
    await tester.pumpAndSettle();
    await tester.ensureVisible(position);
    await tester.tap(position.hitTestable());
    await tester.pumpAndSettle();
    final details = find.byKey(const Key('preview34-paper-close-details'));
    expect(details, findsOneWidget);
    expect(find.text('Simulated close details'), findsOneWidget);
    for (final value in ['1001.0', '999.0', '0.0', '-2.0']) {
      expect(find.descendant(of: details, matching: find.text(value)), findsWidgets);
    }
    expect(find.descendant(of: details, matching: find.text('Closed at (UTC)')),
        findsOneWidget);
    expect(store.entries.single.kind, LedgerKind.closedTrade);
    await capturePaper('paper-close-details-en');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(quotes.reads, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(more.hitTestable());
    await tester.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await tester.ensureVisible(type);
    await tester.tap(type.hitTestable());
    await tester.pumpAndSettle();
    final range = find.byKey(const Key('preview34-type-range'));
    await tester.ensureVisible(range);
    await tester.tap(range.hitTestable());
    await tester.pump(const Duration(milliseconds: 400));
    final pending = find.byKey(const Key('preview34-trade-snapshot-pending'));
    expect(pending, findsOneWidget);
    await tester.tap(more.hitTestable());
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('preview34-chart-type-row')), findsOneWidget);
    expect(paper, findsNothing,
        reason: 'paper must not obtain a receipt while the trade chart is being admitted');
    expect(journal, findsNothing);
    expect(quotes.reads, 2);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('preview34-cancel-trade-snapshot')));
    lateTrade.completeError(StateError('local witness retired the pending read'));
    await tester.pumpAndSettle();
    expect(pending, findsNothing);

    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview34-replay-price-only')), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview34-chart-more')));
    await tester.pumpAndSettle();
    expect(paper, findsNothing);
    expect(journal, findsNothing);
    expect(quotes.reads, 2);
  });

  testWidgets('BTCUSDT 256 closed bars replay without a Pine runtime', (
    tester,
  ) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      Preview34ChartScreen(
        active: true,
        symbols: symbols,
        onAccount: () {},
        onImmersive: (_) {},
        openPine: () async => throw StateError('test disables runtime'),
        loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval, count: 256),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview34-replay-price-only')), findsOneWidget);
    expect(find.text('60/256'), findsOneWidget);
    final chart = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(chart.playback?.cursor, 60);
    expect(chart.playback!.drawings, isEmpty);
    expect(chart.playback!.frame['time_close'], chart.supplied[59].closeUtcMs);
    final slider = tester.widget<Slider>(
      find.byKey(const Key('preview34-replay-slider')),
    );
    PineWorkspaceChart visible() =>
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    slider.onChangeStart!(60);
    slider.onChanged!(12);
    await tester.pump();
    expect(find.text('12/256'), findsOneWidget);
    expect(visible().playback, isNull);
    expect(visible().historicalCandles, hasLength(12));
    expect(visible().historicalCandles.last.closeUtcMs, chart.supplied[11].closeUtcMs);
    slider.onChanged!(95);
    await tester.pump();
    expect(visible().playback?.cursor, 60);
    slider.onChangeEnd!(60);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-replay-previous')));
    await tester.pumpAndSettle();
    final rewind = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(rewind.playback?.cursor, 59);
    expect(rewind.playback!.frame['time_close'], rewind.supplied[58].closeUtcMs);

    final speed = find.byKey(const Key('preview34-replay-speed'));
    await tester.tap(speed);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview-replay-speed-choice-4')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: speed, matching: find.text('4×')), findsOneWidget);
    expect(find.text('59/256'), findsOneWidget);

    await tester.tap(find.byKey(const Key('preview34-replay-date')));
    await tester.pumpAndSettle();
    final date = find.byKey(const Key('preview34-replay-date-entry'));
    final confirm = find.byKey(const Key('preview34-replay-date-confirm'));
    await tester.enterText(date, '2023-11-14 99:30');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(date, findsOneWidget);
    await tester.enterText(date, '2023-11-14 22:13');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('1/256'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview34-replay-previous')));
    await tester.pumpAndSettle();
    final first = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(first.playback?.cursor, 1);
    expect(first.playback!.frame['time_close'], first.supplied.first.closeUtcMs);
    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pumpAndSettle();
    slider.onChanged!(3);
    await tester.pump();
    expect(visible().playback?.cursor, 60);
    slider.onChangeEnd!(3);
    await tester.pumpAndSettle();
    expect(find.text('60/256'), findsOneWidget);
    expect(visible().playback?.cursor, 60);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening failure on 256 candles keeps only the selected prefix', (
    tester,
  ) async {
    final session = _FailingReplaySession();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      Preview34ChartScreen(
        active: true,
        symbols: symbols,
        onAccount: () {},
        onImmersive: (_) {},
        openPine: () async => session,
        loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval, count: 256),
      ),
    )));
    await tester.pumpAndSettle();
    // The library opens the local Pine runtime on demand.
    await tester.tap(find.byKey(const Key('preview34-pine')));
    await tester.pumpAndSettle();
    expect(find.text('EMA witness'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-replay')));
    await tester.pump();
    expect(session.opens, 1);
    PineWorkspaceChart chart() =>
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(chart().historicalCandles.length, 60);
    expect(chart().lanes, isEmpty);
    expect(chart().playback, isNull);
    final priceChartElement = tester.element(find.byType(PineWorkspaceChart));

    session.opening.completeError(const PineReplayPlaybackFailure(
      PineReplayFailureStage.workerOpen,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Replay session failed to open'), findsOneWidget);
    expect(find.text('60/256'), findsOneWidget);
    expect(chart().historicalCandles.length, 60);
    expect(chart().lanes, isEmpty);
    await tester.tap(find.byKey(const Key('preview34-replay-fallback-price')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview34-replay-failure')), findsNothing);
    expect(find.byKey(const Key('preview34-replay-price-only')), findsOneWidget);
    expect(chart().playback?.cursor, 60);
    expect(chart().playback!.drawings, isEmpty);
    expect(tester.element(find.byType(PineWorkspaceChart)), same(priceChartElement),
        reason: 'the verified prefix and completed Replay share the drawing owner');
    expect(session.opens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('XAUUSD remains cTrader-only across chart tab reactivation', (
    tester,
  ) async {
    final pendingBinance = Completer<PreviewFixture>();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final requests = <String>[];
    var accountActions = 0;
    Widget chart(bool active) => MaterialApp(
      home: Scaffold(
        body: Preview34ChartScreen(
          active: active,
          symbols: symbols,
          onAccount: () => accountActions++,
          onImmersive: (_) {},
          loadMarket: (symbol, interval) {
            requests.add('${symbol.code}:$interval');
            return pendingBinance.future;
          },
        ),
      ),
    );
    await tester.pumpWidget(chart(true));
    final gold = tradeSymbols.firstWhere((symbol) => symbol.code == 'XAUUSD');
    symbols.value = gold;
    await tester.pump();
    await tester.pump();
    final notEnabled = find.textContaining('Read-only access is disabled');
    expect(notEnabled, findsOneWidget);
    expect(find.text('XAUUSD'), findsOneWidget);
    pendingBinance.completeError(const MarketDataException('provider failed'));
    await tester.pump();
    expect(notEnabled, findsOneWidget);
    expect(find.textContaining('Could not load closed Binance'), findsNothing);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.pumpWidget(chart(false));
    await tester.pumpWidget(chart(true));
    await tester.pump();
    expect(requests, ['BTCUSDT:5m']);
    expect(notEnabled, findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Account'));
    expect(accountActions, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replacing equal-generation broker controllers retires pending old chart bars', (tester) async {
    const origin = 'https://tradelab-ctrader-preview-ro.vercel.app';
    const prefix = '/auth/ctrader/preview34';
    final clock = DateTime.utc(2026, 1, 12, 12);
    final now = clock.millisecondsSinceEpoch;
    final symbols = ValueNotifier<TradeSymbol?>(null);
    final oldHistory = Completer<http.Response>();
    final oldStarted = Completer<void>();
    final replacementHistory = Completer<http.Response>();
    var newHistory = 0;
    http.Response json(Object row) => http.Response(jsonEncode(row), 200);
    http.Response bars(int price) => json({
      'status':'range_lower_edge_reached','nextTo':null,'uncertainGaps':[],
      'candles':[{'timestamp':now-300000,'open':price,'high':price+2,
        'low':price-1,'close':price+1,'volume':8}],
    });
    Preview34CTrader broker(bool first) => Preview34CTrader(
      dedicatedOrigin: origin, ownerData: true, clock: () => clock,
      verifiedAppLink: (_) async => true, launch: (_) async => true,
      client: MockClient((request) async {
        switch (request.url.path) {
          case '$prefix/data-redeem':
            return json({'sessionToken':'fixture.app.readOnly','permission':'read_only',
              'accountId':first ? '42' : '43','expiresUtcMs':now+600000});
          case '/v1/owner-read/symbols':
            return json({'symbols':[{'id':12,'name':'XAUUSD'}]});
          case '/v1/owner-read/ticket':
            return json({'symbol':12,'ticket':'R'*43,'expiresUtcMs':now+45000});
          case '/v1/owner-read/history':
            if (first) {
              oldStarted.complete();
              return oldHistory.future;
            }
            newHistory++;
            return newHistory == 1 ? replacementHistory.future : bars(2500);
          default:
            throw StateError('Unexpected mock route: ${request.url.path}');
        }
      }),
    );
    final first=broker(true), second=broker(false);
    addTearDown(symbols.dispose);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    for (final item in [first, second]) {
      await item.connect();
      expect(await item.openOwnerInvitation(
        '$origin$prefix/data-start#invite=${'B'*43}&challenge=${item.ownerChallenge}'),isTrue);
      await item.acceptReturn(Uri.parse(
        '$origin/tradelab-preview34/ctrader-return#data_ticket=${'A'*43}'));
      item.selectAccount(0);
      expect(item.canRead,isTrue);
    }
    expect(first.generation,second.generation);
    Widget chart(Preview34CTrader connection) => MaterialApp(home:Scaffold(
      body:Preview34ChartScreen(active:true,symbols:symbols,onAccount:(){},
        onImmersive:(_){},cTrader:connection,openPine:() async => throw StateError('No runtime'),
        loadMarket:(symbol,interval) async => syntheticChartFixture(symbol,interval)),
    ));
    await tester.pumpWidget(chart(first));
    await tester.pumpAndSettle();
    symbols.value=tradeSymbols.firstWhere((symbol)=>symbol.code=='XAUUSD');
    await tester.pump();
    await tester.pump();
    expect(oldStarted.isCompleted,isTrue);
    final priceChart = find.byType(PineWorkspaceChart);
    void expectClosedPrice(double price) {
      expect(priceChart, findsOneWidget);
      final plot = tester.widget<PineWorkspaceChart>(priceChart);
      // The current historical route does not use Replay's supplied series.
      expect(plot.historicalCandles, hasLength(1));
      final witness = plot.historicalCandles.single;
      expect(witness.openUtcMs, now - 300000);
      expect(witness.closeUtcMs, now);
      expect(witness.candle.close, price);
    }

    await tester.pumpWidget(chart(second));
    await tester.pump();
    expect(newHistory, 1);
    expect(priceChart, findsNothing,
        reason: 'loading a new controller must not display the retired series');
    oldHistory.complete(bars(2100));
    await tester.pump();
    expect(priceChart, findsNothing,
        reason: 'a late old-account reply must not appear while the new one loads');
    replacementHistory.complete(bars(2400));
    await tester.pumpAndSettle();
    expectClosedPrice(2401);
    await tester.tap(find.byKey(const Key('preview34-chart-more')));
    await tester.pumpAndSettle();
    final reload = find.text('Reload candles');
    await tester.ensureVisible(reload);
    await tester.pumpAndSettle();
    expect(reload.hitTestable(), findsOneWidget);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(newHistory,2);
    expectClosedPrice(2501);
  });

  testWidgets('delayed first symbol cannot overwrite the current chart', (
    tester,
  ) async {
    final btc = Completer<PreviewFixture>();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onAccount: () {},
            onImmersive: (_) {},
            loadMarket: (symbol, interval) => symbol.code == 'BTCUSDT'
                ? btc.future
                : Future.value(syntheticChartFixture(symbol, interval)),
          ),
        ),
      ),
    );
    final eth = tradeSymbols.firstWhere((symbol) => symbol.code == 'ETHUSDT');
    symbols.value = eth;
    await tester.pump();
    await tester.pump();
    expect(find.text('ETHUSDT'), findsOneWidget);
    btc.complete(
      syntheticChartFixture(
        tradeSymbols.firstWhere((symbol) => symbol.code == 'BTCUSDT'),
        '5m',
      ),
    );
    await tester.pump();
    final chart = tester.widget<PineWorkspaceChart>(
      find.byType(PineWorkspaceChart),
    );
    expect(chart.fullWitnessLabel, contains('ETHUSDT'));
    expect(chart.fillAvailableSpace, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('private preflight keeps the previous chart on failure or cancel',
      (tester) async {
    final temp = Directory.systemTemp.createTempSync('trade-private-synthetic-');
    final symbols = ValueNotifier<TradeSymbol?>(null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_host, (call) async => <String, String>{
      'bridge': env['TRADELAB_PINE_BRIDGE']!,
      'python': env['TRADELAB_PY_HOME']!,
      'modules': env['TRADELAB_PINE_MODULES']!,
      'work': temp.path,
    });
    addTearDown(() {
      symbols.dispose();
      messenger.setMockMethodCallHandler(_host, null);
      temp.deleteSync(recursive: true);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late _DelayingPrivateSession session;
    var failSource = true;
    var exceedCellLimit = false;
    final overLimitSource = [
      '//@version=6',
      'strategy("Synthetic graph cap")',
      for (var i = 0; i < 11; i++) 'var g$i = array.new<int>(10000, 1)',
      'plot(close)',
    ].join('\n');
    final synthetic = syntheticChartFixture(
      tradeSymbols.firstWhere((symbol) => symbol.code == 'BTCUSDT'),
      '5m', count: 300,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true, symbols: symbols,
      onAccount: () {}, onImmersive: (_) {},
      loadMarket: (item, interval) async => syntheticChartFixture(item, interval),
      openPine: () async => session =
          _DelayingPrivateSession(await NativePreview34PineSession.start()),
      importLocal: (_) async => PreviewFixture(
        'Synthetic private file', 'TEST:LOCAL', synthetic.timeframe,
        synthetic.candles,
        exceedCellLimit
            ? [
                PineFeed(
                  symbol: 'TEST:PEER',
                  timeframe: synthetic.timeframe,
                  bars: const [
                    PineBar(
                      // Test chart's first candle starts at 1700000000000,
                      // off-grid; its supplemental candle must be aligned.
                      openUtcMs: 1699999800000,
                      closeUtcMs: 1700000100000,
                      open: 1, high: 2, low: 0, close: 1, volume: 4,
                    ),
                  ],
                ),
              ]
            : const [],
        PineWorkspaceScript(
          id: 'ahv10', title: 'Synthetic local strategy', kind: PineLaneKind.strategy,
          source: exceedCellLimit ? overLimitSource : failSource ? 'unsupported syntax' : '''//@version=6
strategy("Synthetic preview", process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==2
    strategy.close("L")
plot(close)
''',
        ),
      ),
    ))));
    final chart = find.byType(PineWorkspaceChart);
    await _waitFor(tester, () => chart.evaluate().isNotEmpty);
    Future<void> openFixture() async {
      await tester.tap(find.byKey(const Key('preview34-pine')));
      final library = find.text('Private script library');
      await _waitFor(tester, () => library.evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.ensureVisible(library);
      await tester.tap(library);
      final file = find.byKey(const ValueKey('preview34-open-local-ahv10'));
      await _waitFor(tester, () => file.evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.ensureVisible(file);
      await tester.tap(file);
      await tester.pump(const Duration(milliseconds: 320));
    }

    await openFixture();
    await _waitFor(tester, () =>
        find.textContaining('previous chart was kept').evaluate().isNotEmpty);
    expect(tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel,
        contains('BINANCE:BTCUSDT'));
    expect(session.calls, 1);
    failSource = false;
    exceedCellLimit = true;
    await openFixture();
    await _waitFor(tester, () =>
        find.textContaining('100000-cell limit').evaluate().isNotEmpty);
    expect(tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel,
        contains('BINANCE:BTCUSDT'));
    expect(session.calls, 2);
    exceedCellLimit = false;
    final hold = Completer<void>();
    session.holdResult = hold;
    await openFixture();
    final cancel = find.byKey(const Key('preview34-cancel-private-preview'));
    await _waitFor(tester, () =>
        cancel.evaluate().isNotEmpty && session.deferredReady);
    expect(tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel,
        contains('BINANCE:BTCUSDT'));
    final before = session.invalidations;
    await tester.tap(cancel);
    await tester.pump();
    expect(session.invalidations, before + 1);
    hold.complete();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel,
        contains('BINANCE:BTCUSDT'));
    session.holdResult = null;
    await openFixture();
    await _waitFor(tester, () => chart.evaluate().isNotEmpty &&
        (tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel ?? '')
            .contains('TEST:LOCAL'));
    final complete = tester.widget<PineWorkspaceChart>(chart);
    expect(complete.historicalCandles, hasLength(256));
    expect(complete.lanes.single.run!.result.events, hasLength(256));
    expect(complete.lanes.single.run!.result.events.any(
        (event) => event['strategy'] != null), true);
    expect(session.calls, 4);
    expect(File('${temp.path}/editor.json').existsSync(), false);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  }, skip: !hasNative);

  testWidgets('catalog renders native Keltner, quartiles and rolling close mode',
      (tester) async {
    final workspace =
        Directory.systemTemp.createTempSync('trade-keltner-chart-real-');
    final symbols = ValueNotifier<TradeSymbol?>(null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _host,
      (call) async => switch (call.method) {
        'install' => <String, String>{
            'bridge': env['TRADELAB_PINE_BRIDGE']!,
            'python': env['TRADELAB_PY_HOME']!,
            'modules': env['TRADELAB_PINE_MODULES']!,
            'work': workspace.path,
          },
        _ => null,
      },
    );
    addTearDown(() {
      symbols.dispose();
      messenger.setMockMethodCallHandler(_host, null);
      workspace.deleteSync(recursive: true);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const frame = Key('keltner-chart-evidence');
    final png = env['TRADELAB_KELTNER_CHART_EVIDENCE'];
    final needEvidenceFont = png != null || env['TRADELAB_QUARTILE_CHART_EVIDENCE'] != null;
    if (needEvidenceFont) {
      final bytes = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['KeltnerEvidence', 'sans-serif', 'Roboto', 'monospace']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    await tester.pumpWidget(RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: needEvidenceFont ? 'KeltnerEvidence' : null),
          home: Scaffold(
            body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onAccount: () {},
              onImmersive: (_) {},
              loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval),
            ),
          ),
        )));
    final chart = find.byType(PineWorkspaceChart);
    await _waitFor(tester, () => chart.evaluate().isNotEmpty &&
        tester.widget<PineWorkspaceChart>(chart).historicalCandles.length==80);
    Future<void> capture(String path) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(path).writeAsBytesSync(bytes!);
    }

    if (png != null) await capture(png.replaceFirst(RegExp(r'\.png$'), '-Before.png'));
    Future<void> add(String id, String title) async {
      await tester.tap(find.byKey(const Key('preview34-pine')));
      final library = find.byKey(const Key('preview34-indicator-library'));
      await _waitFor(tester, () => library.evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.tap(library);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      await tester.enterText(find.byType(TextField), title);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final row = find.byKey(Key('preview34-indicator-$id'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('preview34-indicator-add')));
    }

    await add('kc', 'Keltner Channels');
    await _waitFor(tester, () =>
        chart.evaluate().length == 1 &&
        tester.widget<PineWorkspaceChart>(chart).lanes.any((lane) =>
            lane.script.id == 'preview_builtin_kc' &&
            lane.error == null &&
            lane.run?.result.events.length == 80));
    final overlay = tester.widget<PineWorkspaceChart>(chart)
        .lanes.singleWhere((lane) => lane.script.id == 'preview_builtin_kc');
    final event = overlay.run!.result.events.last['tick'] as Map<String, Object?>;
    expect((event['plots'] as List<Object?>)
        .cast<List<Object?>>().map((pair) => pair.first),
        ['Basis', 'Upper', 'Lower']);
    await tester.pump(const Duration(milliseconds: 320));
    await add('kcw', 'Keltner Channel Width');
    final panel = find.byType(Preview34StudyPane);
    await _waitFor(tester, () => panel.evaluate().isNotEmpty &&
        tester.widget<Preview34StudyPane>(panel).studies.any((study) =>
            study.item.id == 'kcw' && study.rows.length == 80));
    expect(tester.widget<PineWorkspaceChart>(chart)
        .lanes.any((lane) => lane.script.id == 'preview_builtin_kcw'), isFalse);
    final study = tester.widget<Preview34StudyPane>(panel).studies.single;
    expect(study.rows.last.values.single, greaterThan(0));
    if (png != null) {
      final axis = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('preview34-study-axis-and-series')));
      expect((axis.painter as dynamic).axisLabelStyle.fontFamily,
          'KeltnerEvidence');
      await capture(png);
    }
    final eye = find.byKey(const ValueKey('preview34-study-visibility-kcw'));
    final series = find.byKey(const ValueKey('preview34-study-axis-and-series'));
    final priceChart = tester.widget<PineWorkspaceChart>(chart);
    final priceRect = tester.getRect(chart);
    final priceState = tester.state(chart);
    final paneRect = tester.getRect(panel);
    expect(tester.getSize(eye).shortestSide, greaterThanOrEqualTo(44));
    final eyeRect = tester.getRect(eye);
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(series, findsNothing);
    expect(find.text('Hidden from view only'), findsOneWidget);
    expect(tester.getRect(eye), eyeRect, reason: "Restore stays at the same touch target");
    expect(tester.widget<PineWorkspaceChart>(chart), same(priceChart));
    expect(tester.state(chart), same(priceState));
    expect(tester.getRect(chart), priceRect);
    expect(tester.getRect(panel), paneRect);
    expect(tester.widget<Preview34StudyPane>(panel).studies.single, same(study));
    if (png != null) await capture(png.replaceFirst(RegExp(r'\.png$'), '-Hidden.png'));

    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(series, findsOneWidget);
    expect(find.text('Hidden from view only'), findsNothing);
    expect(tester.widget<PineWorkspaceChart>(chart), same(priceChart));
    expect(tester.state(chart), same(priceState));
    expect(tester.widget<Preview34StudyPane>(panel).studies.single, same(study));
    expect(tester.getRect(chart), priceRect);
    if (png != null) await capture(png.replaceFirst(RegExp(r'\.png$'), '-Restored.png'));

    await tester.pump(const Duration(milliseconds: 320));
    await add('quartile-channel', 'Nearest-rank Quartile Channel');
    await _waitFor(tester, () => chart.evaluate().length == 1 &&
        tester.widget<PineWorkspaceChart>(chart)
        .lanes.any((lane) => lane.script.id == 'preview_builtin_quartile-channel'
            && lane.error == null && lane.run?.result.events.length == 80));
    final quantiles = tester.widget<PineWorkspaceChart>(chart).lanes
        .singleWhere((lane) => lane.script.id == 'preview_builtin_quartile-channel');
    final market = tester.widget<PineWorkspaceChart>(chart).historicalCandles
        .skip(60).map((item) => item.candle.close).toList()..sort();
    final quantileTick = quantiles.run!.result.events.last['tick']
        as Map<String, Object?>;
    final plots = (quantileTick['plots'] as List<Object?>).cast<List<Object?>>();
    expect(plots.map((pair) => pair.first), ['Q1', 'Q2', 'Q3']);
    expect(plots.map((pair) => pair.last), [market[4], market[9], market[14]]);
    final rankPng = env['TRADELAB_QUARTILE_CHART_EVIDENCE'];
    if (rankPng != null) await capture(rankPng);
    await tester.pump(const Duration(milliseconds: 320));
    Future<void> waitForOverlay(String id) => _waitFor(tester, () {
      if (chart.evaluate().length != 1) return false;
      for (final lane in tester.widget<PineWorkspaceChart>(chart).lanes) {
        if (lane.script.id != 'preview_builtin_$id') continue;
        if (lane.error != null) fail('$id did not execute: ${lane.error}');
        return lane.run?.result.events.length == 80;
      }
      return false;
    });
    await add('linear-quartile-channel', 'Linear Quartile Channel');
    await waitForOverlay('linear-quartile-channel');
    await tester.pump(const Duration(milliseconds: 320));
    // All four lanes executed on the real one-worker/two-queue service.
    // Hide one existing lane before adding the fifth; do not grow that limit.
    expect(tester.widget<PineWorkspaceChart>(chart).lanes
        .where((lane) => lane.error != null), isEmpty);
    await tester.tap(find.byKey(const Key('preview34-pine')));
    final manage = find.byKey(const Key('preview34-manage-indicators'));
    await _waitFor(tester, () => manage.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(manage);
    final hide = find.byKey(const ValueKey('preview34-indicator-hide-preview_builtin_kc'));
    await _waitFor(tester, () => hide.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(hide);
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview34-apply-indicator-changes')));
    await _waitFor(tester, () {
      if (chart.evaluate().length != 1) return false;
      final lanes = tester.widget<PineWorkspaceChart>(chart).lanes;
      return lanes.length == 2 &&
          lanes.every((lane) => lane.run?.result.events.length == 80 &&
              lane.script.id != 'preview_builtin_kc');
    });
    await tester.pump(const Duration(milliseconds: 320));
    await add('rolling-close-mode', 'Rolling Close Mode');
    await waitForOverlay('rolling-close-mode');
    List<List<Object?>> plotAt(String id, int index) {
      final lane = tester.widget<PineWorkspaceChart>(chart).lanes
          .singleWhere((item) => item.script.id == 'preview_builtin_$id');
      final tick = lane.run!.result.events[index]['tick'] as Map<String, Object?>;
      return (tick['plots'] as List<Object?>).cast<List<Object?>>();
    }

    double interpolatedAt(double ratio) {
      final index = (market.length - 1) * ratio;
      final lower = index.floor();
      final weight = index - lower;
      return market[lower] * (1 - weight) + market[lower + 1] * weight;
    }

    final linear = plotAt('linear-quartile-channel', 79);
    expect(linear.map((item) => item.first), ['Linear Q1', 'Linear Q2', 'Linear Q3']);
    for (final (i, ratio) in [(.25), (.5), (.75)].indexed) {
      expect(linear[i].last, closeTo(interpolatedAt(ratio), 1e-10));
    }
    expect(plotAt('linear-quartile-channel', 18).every((item) => item.last == null), isTrue);
    final counts = <double, int>{};
    for (final close in market) {
      counts.update(close, (count) => count + 1, ifAbsent: () => 1);
    }
    final peak = counts.values.reduce((a, b) => a > b ? a : b);
    final tied = counts.keys.where((close) => counts[close] == peak).toList()..sort();
    expect(plotAt('rolling-close-mode', 79).single, ['Close Mode', tied.first]);
    expect(plotAt('rolling-close-mode', 18).single, ['Close Mode', null]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 80)));
  }, skip: !hasNative);

  testWidgets(
    'chart tab writes a Pine strategy and uses real C Python Replay',
    (tester) async {
      final workspace = Directory.systemTemp.createTempSync(
        'trade-preview34-real-',
      );
      final symbols = ValueNotifier<TradeSymbol?>(null);
      var fullscreen = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        _host,
        (call) async => switch (call.method) {
          'install' => <String, String>{
              'bridge': env['TRADELAB_PINE_BRIDGE']!,
              'python': env['TRADELAB_PY_HOME']!,
              'modules': env['TRADELAB_PINE_MODULES']!,
              'work': workspace.path,
            },
          _ => null,
        },
      );
      addTearDown(() {
        symbols.dispose();
        messenger.setMockMethodCallHandler(_host, null);
        workspace.deleteSync(recursive: true);
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onAccount: () {},
              onImmersive: (value) => fullscreen = value,
              loadMarket: (symbol, interval) async =>
                  syntheticChartFixture(symbol, interval),
              editScript: (context, snapshot, prior, diagnostic) async =>
                  PineWorkspaceScript(
                id: 'paper-journey',
                title: 'Journey strategy',
                kind: PineLaneKind.strategy,
                source: '''
//@version=6
strategy("Journey", process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==2
    strategy.close("L")
plot(ta.ema(close,20), "Trend", color=color.red)
''',
              ),
            ),
          ),
        ),
      );
      await _waitFor(
        tester,
        () => find.byType(PineWorkspaceChart).evaluate().isNotEmpty,
      );
      expect(
        tester.getSize(find.byKey(const Key('preview34-canvas-area'))).height,
        greaterThan(420),
      );
      await tester.tap(find.byKey(const Key('preview34-fullscreen')));
      await tester.pump();
      expect(fullscreen, isTrue);
      await tester.tap(find.byKey(const Key('preview34-pine')));
      await _waitFor(
        tester,
        () => find.byKey(const Key('preview34-add-pine')).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('preview34-add-pine')));
      await _waitFor(tester, () {
        final f = find.byType(PineWorkspaceChart);
        return f.evaluate().length == 1 &&
            tester.widget<PineWorkspaceChart>(f).lanes.isNotEmpty;
      });
      await tester.pump(const Duration(milliseconds: 350));
      final chart = tester.widget<PineWorkspaceChart>(
        find.byType(PineWorkspaceChart),
      );
      expect(chart.lanes.single.error, isNull);
      expect(chart.lanes.single.run!.result.events.length, 80);
      expect(File('${workspace.path}/editor.json').existsSync(), isTrue);
      // Real Python/FFI jobs may still schedule frames behind the sheet.
      // Advance the route animation, then wait for the actual result below.
      await tester.tap(find.byKey(const Key('preview34-pine')));
      await _waitFor(tester, () =>
          find.byKey(const Key('preview34-indicator-library')).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.tap(find.byKey(const Key('preview34-indicator-library')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.tap(find.byKey(const Key('preview34-indicator-ema')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.enterText(find.byKey(const Key('preview34-indicator-input-Length')), '9');
      await tester.tap(find.byKey(const Key('preview34-indicator-add')));
      await _waitFor(tester, () {
        final chart = find.byType(PineWorkspaceChart);
        // The full-screen picker can still be popping. Wait until the chart
        // is onstage again, then check the actual native result as before.
        if (chart.evaluate().length != 1) return false;
        final rendered = tester.widget<PineWorkspaceChart>(chart);
        return rendered.lanes.any((lane) => lane.script.id == 'preview_builtin_ema' &&
            lane.run?.result.events.length == 80);
      });
      final builtIn = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
          .lanes.singleWhere((lane) => lane.script.id == 'preview_builtin_ema');
      expect(builtIn.script.inputs['Length'], 9);
      expect(builtIn.error, isNull);
      await tester.tap(find.byKey(const Key('preview34-pine')));
      await _waitFor(tester, () =>
          find.byKey(const Key('preview34-indicator-library')).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.tap(find.byKey(const Key('preview34-indicator-library')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.enterText(find.byType(TextField), 'RSI');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.tap(find.byKey(const Key('preview34-indicator-rsi')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.tap(find.byKey(const Key('preview34-indicator-add')));
      final pane = find.byType(Preview34StudyPane);
      await _waitFor(tester, () => pane.evaluate().isNotEmpty &&
          tester.widget<Preview34StudyPane>(pane).studies.single.rows.length == 80);
      expect(tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
          .lanes.any((lane) => lane.script.id == 'preview_builtin_rsi'), isFalse);


      await tester.tap(find.byKey(const Key('preview34-replay')));
      await tester.pump();
      await _waitFor(tester, () {
        final chart = find.byType(PineWorkspaceChart);
        return chart.evaluate().isNotEmpty &&
            tester.widget<PineWorkspaceChart>(chart).playback?.cursor == 60;
      });
      expect(find.text('60/80'), findsOneWidget);
      final replay = tester.widget<PineWorkspaceChart>(
        find.byType(PineWorkspaceChart),
      );
      expect(replay.playback!.cursor, 60);
      final replayCaption = tester.widget<Text>(
        find.byKey(const Key('preview34-replay-cursor-caption')),
      );
      expect(replayCaption.data, endsWith(' UTC'));
      expect(replayCaption.textDirection, TextDirection.ltr);
      expect(replay.hiddenReplayPlotKeys, contains('preview_builtin_rsi'));
      expect(tester.widget<Preview34StudyPane>(pane).studies.single.rows.single.bar, 59);
      expect(replay.fillAvailableSpace, isTrue);
      await tester.tap(find.byKey(const Key('preview34-replay-previous')));
      await _waitFor(tester, () =>
          tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
              .playback?.cursor == 59);
      expect(find.text('59/80'), findsOneWidget);
      expect(tester.widget<Preview34StudyPane>(pane).studies.single.rows.single.bar, 58);
      await tester.tap(find.byKey(const Key('preview34-replay')));
      await _waitFor(tester, () => find.text('59/80').evaluate().isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
    },
    skip: !hasNative,
  );
}
