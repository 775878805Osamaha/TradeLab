import 'dart:async';
import 'dart:io';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_paper_desk.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/paper/paper_desk_execution.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/paper/paper_trade_service.dart';

class _QuoteFixture implements PaperQuoteProvider {
  int calls = 0;
  Completer<MarketQuote>? deferred;
  bool unavailable = false;
  double bid = 99.90;
  double ask = 100;
  int now = DateTime.now().millisecondsSinceEpoch + 60000;

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    expect(symbol.source, TradeSource.binance);
    expect(symbol.code, 'BTCUSDT');
    calls++;
    final pending = deferred;
    if (pending != null) {
      deferred = null;
      return pending.future;
    }
    if (unavailable) throw StateError('injected offline fixture');
    return MarketQuote(
      symbol: symbol.code,
      source: symbol.source,
      bid: bid,
      ask: ask,
      timestampMs: now,
      bidUnits: 20,
      askUnits: 20,
    );
  }
}

void main() {
  sqfliteFfiInit();
  final evidence = Platform.environment['TRADELAB_DESK_PAPER_RENDER'];
  final motion = Platform.environment['TRADELAB_DESK_PAPER_MOTION'];
  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale Quant Desk → fund → reject → review → confirm → mark → halt → break-even → reduce → exit → reopen',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('tradelab-desk-ui-');
      final factory = databaseFactoryFfi;
      await tester.runAsync(() => factory.setDatabasesPath(folder.path));
      final journal = PaperJournalController(
          store: SqlitePaperJournalStore(factory: factory));
      final fixture = _QuoteFixture();
      final workspace = PreviewQuantWorkspace();
      addTearDown(journal.dispose);
      addTearDown(workspace.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      if (evidence != null || motion != null) {
        for (final (family, path) in [
          ('DeskUiLatin', Platform.environment['TRADELAB_DESK_PAPER_LATIN']!),
          ('DeskUiArabic', Platform.environment['TRADELAB_DESK_PAPER_ARABIC']!),
          ('MaterialIcons', Platform.environment['TRADELAB_DESK_PAPER_ICONS']!),
        ]) {
          final raw = File(path).readAsBytesSync();
          await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }
      const frame = Key('paper-desk-capture-root');
      var frameNumber = 0;
      final clip = motion == null ? null : Directory('$motion/$locale');
      clip?.createSync(recursive: true);
      Future<void> snapshot(String path) async {
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File(path).writeAsBytesSync(bytes.buffer
                .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      // Capture rendered Flutter frames at a deterministic 25 Hz. No
      // interpolation or screenshot-to-video pan effect is introduced.
      Future<void> motionFrames(int count) async {
        if (clip == null) return;
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          final number = (frameNumber++).toString().padLeft(5, '0');
          await snapshot('${clip.path}/frame-$number.png');
        }
      }

      Finder by(String key) => find.byKey(Key(key));
      bool enabled(String key) {
        final node = by(key);
        return node.evaluate().length == 1 &&
            tester.widget<PreviewAction>(node).onPressed != null;
      }

      Future<void> until(bool Function() predicate) async {
        for (var n = 0; n < 160; n++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (predicate()) return;
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)));
        }
        expect(predicate(), isTrue, reason: 'Timed out waiting for UI/storage');
      }

      Future<void> tap(String key) async {
        final target = by(key);
        final list = find.descendant(
            of: by('quant-paper-desk'), matching: find.byType(Scrollable));
        if (target.evaluate().isEmpty && list.evaluate().isNotEmpty) {
          await tester.scrollUntilVisible(
              target,
              key == 'quant-paper-toggle-halt' || key == 'quant-paper-portfolio'
                  ? -150
                  : 150,
              scrollable: list.first);
        }
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        if (tester.widget(target) is PreviewAction)
          await until(() => enabled(key));
        await motionFrames(4);
        await tester.tap(target);
        await motionFrames(10);
        await tester.pumpAndSettle();
      }

      Future<void> fill(String key, String value) async {
        await tester.ensureVisible(by(key));
        await tester.pumpAndSettle();
        await tester.enterText(by(key), value);
        await motionFrames(6);
        await tester.pumpAndSettle();
      }

      Future<void> closePanel() async {
        final close = find.byTooltip(locale == 'ar' ? 'إغلاق' : 'Close').last;
        await tester.ensureVisible(close);
        await tester.pumpAndSettle();
        await tester.tap(close);
        await motionFrames(10);
        await tester.pumpAndSettle();
      }

      Future<void> capture(String label, String anchor) async {
        if (evidence == null && motion == null) return;
        if (by(anchor).evaluate().isNotEmpty)
          await tester.ensureVisible(by(anchor));
        await tester.pumpAndSettle();
        if (evidence != null) await snapshot('$evidence/$locale-$label.png');
        await motionFrames(12);
      }

      int visits = 0;
      await tester.pumpWidget(RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              brightness: locale == 'ar' ? Brightness.light : Brightness.dark,
              fontFamily: evidence == null && motion == null
                  ? null
                  : locale == 'ar' ? 'DeskUiArabic' : 'DeskUiLatin',
              fontFamilyFallback: evidence == null && motion == null
                  ? null
                  : const ['DeskUiLatin', 'DeskUiArabic'],
            ),
            home: Builder(
                builder: (context) => Preview34QuantWorkspaceScreen(
                      workspace: workspace,
                      embedded: true,
                      openPaperDesk: () {
                        visits++;
                        bool live = true;
                        bool current() => live;
                        final service = PaperTradeService(
                            quotes: fixture,
                            journal: journal,
                            nowMs: () => fixture.now,
                            contextCurrent: current);
                        Navigator.of(context)
                            .push<void>(MaterialPageRoute(
                                builder: (_) => Preview34QuantPaperDesk(
                                    service: service, current: current)))
                            .whenComplete(() => live = false);
                      },
                    )),
          )));
      await motionFrames(10);
      await tap('quant-open-paper-desk');
      await until(() => enabled('quant-paper-toggle-halt'));
      expect(enabled('quant-paper-review'), false);
      expect(fixture.calls, 0);
      await capture('desk-halted', 'quant-paper-toggle-halt');
      await tap('quant-paper-toggle-halt');
      await until(() => enabled('quant-paper-review'));

      await fill('quant-paper-units', locale == 'ar' ? '٠٫٥' : '0.5');
      await fill('quant-paper-stop', '95');
      await fill('quant-paper-target', '110');
      await tap('quant-paper-review');
      await until(() => find
          .text(locale == 'ar'
              ? 'الدفتر بحاجة إلى رصيد افتراضي موجب.'
              : 'The journal requires a positive virtual balance.')
          .evaluate()
          .isNotEmpty);
      expect(by('quant-paper-confirm'), findsNothing);

      await until(() => enabled('quant-paper-fund'));
      await tap('quant-paper-fund');
      await fill('quant-paper-fund-amount', '1000');
      await tap('quant-paper-fund-confirm');
      await until(() => by('quant-paper-funded').evaluate().isNotEmpty);
      expect(journal.entries.single.kind, LedgerKind.deposit);

      await tap('quant-paper-review');
      await until(() => enabled('quant-paper-confirm'));
      expect(journal.entries.where((row) => row.kind == LedgerKind.openTrade),
          isEmpty);
      await capture('review', 'quant-paper-confirm');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(by('quant-paper-confirm'), findsNothing);
      expect(enabled('quant-paper-review'), false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await until(() => enabled('quant-paper-review'));
      expect(visits, 1, reason: 'Resume the current desk route, not a new visit');
      expect(by('quant-paper-confirm'), findsNothing,
          reason: 'An earlier confirmation must not resume with the desk');
      await tap('quant-paper-review');
      await until(() => enabled('quant-paper-confirm'));
      // Editing must retire the specific confirmation, not reuse its ticket.
      await fill('quant-paper-stop', '96');
      expect(by('quant-paper-confirm'), findsNothing);
      await tap('quant-paper-review');
      await until(() => enabled('quant-paper-confirm'));
      await tap('quant-paper-confirm');
      await until(() =>
          journal.entries.any((row) => row.kind == LedgerKind.openTrade) &&
          enabled('quant-paper-review'));
      final service = PaperTradeService(
          quotes: fixture, journal: journal, nowMs: () => fixture.now);
      final history = (await tester.runAsync(() => service.deskHistory()))!;
      final position =
          history.singleWhere((row) => row.state == DeskPaperState.opened);
      expect(position.entryPrice, 100);
      fixture.ask = 105.1;
      fixture.bid = 105.0;
      await tap('quant-paper-portfolio');
      await until(
        () => by('quant-portfolio-unrealized').evaluate().isNotEmpty,
      );
      expect(by('quant-paper-portfolio-dashboard'), findsOneWidget);
      expect(
        tester.widget<Text>(by('quant-portfolio-unrealized')).data,
        '+2.45 USD',
      );
      expect(by('quant-portfolio-position-${position.positionId}'), findsOneWidget);
      for (final (key,value) in [('fee','0.050000'),('sl','96.000000'),('tp','110.000000'),('trail','—')]) {
        expect(tester.widget<Text>(by('position-$key-${position.positionId}')).data,contains(value));
      }
      expect(by('levels-${position.positionId}'), findsOneWidget);
      await capture('price-levels', 'levels-${position.positionId}');
      await capture('position-protection', 'position-sl-${position.positionId}');
      // Use the actual SQLite receipt and the same selector and price plot as
      // the chart. The route and single bar below are test fixtures.
      // SQLite uses platform futures while the widget binding owns the clock.
      // Pump both until the receipt arrives instead of blocking the fake zone.
      PaperPortfolioSnapshot? receipt;
      final request = service.paperPortfolio().then((value) {
        receipt = value;
      });
      await until(() => receipt != null);
      await request;
      final book = receipt!;
      final context = tester.element(by('quant-portfolio-equity'));
      final colors = Theme.of(context).colorScheme;
      final code = book.positions.single.symbol;
      expect(paperChartLevels(book, 'OTHER', colors), isEmpty);
      final lines = paperChartLevels(book, code, colors);
      expect(lines.map((l) => l.price), [100, 96, 110]);
      final nav = Navigator.of(context);
      var returned = false;
      final route = nav.push<void>(MaterialPageRoute(builder: (_) =>
        Scaffold(
          appBar: AppBar(title: Text('SIM · $code · Fixture')),
          body: PineWorkspaceChart(
            lanes: const [],
            fillAvailableSpace: true,
            historicalCandles: [
              PineChartCandle(TradeCandle(100, 112, 92, 105), 0, 60000),
            ],
            paperLevels: [
              ...lines,
              (label: 'OUT', price: 999999.0, color: colors.error),
            ],
          ),
        ),
      )).then((_) { returned = true; });
      await tester.pumpAndSettle();
      expect(by('paper-level-overlay'), findsOneWidget);
      expect(find.textContaining('SL · 96'), findsOneWidget);
      expect(find.textContaining('TP · 110'), findsOneWidget);
      expect(find.textContaining('OUT ·'), findsNothing);
      await capture('chart-levels', 'paper-level-overlay');
      nav.pop();
      await tester.pumpAndSettle();
      await until(() => returned);
      await route;
      await capture('portfolio-open', 'quant-portfolio-equity');
      await tap('portfolio-ask-risk');
      expect(tester.widget<Text>(by('portfolio-answer')).data, contains('%'));
      await tap('portfolio-ask-pnl');
      expect(tester.widget<Text>(by('portfolio-answer')).data, contains('+2.45'));
      await capture('portfolio-assistant', 'portfolio-answer');
      await tap('portfolio-ask-protection');
      final protection = tester.widget<Text>(by('portfolio-answer')).data!;
      expect(protection, contains('0.050000 USD'));
      expect(protection, contains(locale == 'ar' ? 'وقف متحرك لـ0' : '0 a trailing stop'));
      await capture('portfolio-protection', 'portfolio-answer');
      final pending = Completer<MarketQuote>();
      fixture.deferred = pending;
      await tap('quant-portfolio-refresh');
      await until(() => fixture.deferred == null);
      final beforeResume = fixture.calls;
      final beforeLedger = journal.entries.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(by('quant-portfolio-equity'), findsNothing);
      expect(by('portfolio-answer'), findsNothing);
      expect(enabled('quant-portfolio-refresh'), isFalse);
      fixture.unavailable = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await until(() => by('quant-portfolio-missing').evaluate().isNotEmpty);
      expect(fixture.calls, greaterThan(beforeResume));
      pending.complete(MarketQuote(
        symbol: 'BTCUSDT', source: TradeSource.binance,
        bid: 111, ask: 112, timestampMs: fixture.now, bidUnits: 20, askUnits: 20,
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(by('quant-portfolio-missing'), findsOneWidget);
      expect(tester.widget<Text>(by('quant-portfolio-equity')).data, '—');
      await capture('portfolio-resumed-offline', 'quant-portfolio-missing');
      expect(visits, 1);
      expect(journal.entries.length, beforeLedger);
      expect(by('portfolio-answer'), findsNothing);
      expect(enabled('quant-portfolio-refresh'), isTrue);
      await tap('quant-portfolio-refresh');
      await until(() => by('quant-portfolio-missing').evaluate().isNotEmpty);
      expect(tester.widget<Text>(by('quant-portfolio-equity')).data, '—');
      expect(tester.widget<Text>(by('quant-portfolio-unrealized')).data, '—');
      expect(tester.widget<Text>(by('quant-portfolio-exposure')).data, '—');
      await capture('portfolio-missing', 'quant-portfolio-missing');
      await tap('portfolio-ask-protection');
      expect(tester.widget<Text>(by('portfolio-answer')).data, protection);
      await tap('portfolio-ask-marks');
      expect(tester.widget<Text>(by('portfolio-quality')).data,
          locale == 'ar' ? 'بيانات ناقصة' : 'Incomplete data');
      await tap('portfolio-ask-risk');
      expect(tester.widget<Text>(by('portfolio-answer')).data, isNot(contains('%')));
      fixture.unavailable = false;
      await closePanel();
      await tap('quant-paper-toggle-halt');
      await until(() =>
          enabled('quant-paper-toggle-halt') &&
          find
              .text(locale == 'ar'
                  ? 'إيقاف الطوارئ العام: مفعّل'
                  : 'Global emergency stop: active')
              .evaluate()
              .isNotEmpty);
      fixture.now += 1000;
      fixture.ask = 106.1;
      fixture.bid = 106.0;
      final originalStop = position.stopPrice;
      expect(originalStop, 96);
      final breakEvenKey = 'quant-paper-break-even-${position.id}';
      await tap(breakEvenKey);
      await until(() => enabled('quant-paper-break-even-confirm'));
      final beforeCancel = fixture.calls;
      await closePanel();
      expect(fixture.calls, beforeCancel);
      expect(
        (await tester.runAsync(() => service.deskHistory()))!
            .singleWhere((row) => row.id == position.id).stopPrice,
        originalStop,
      );

      await tap(breakEvenKey);
      await tap('quant-paper-break-even-confirm');
      await until(() => by('quant-paper-break-even-receipt').evaluate().isNotEmpty);
      final breakEven = (await tester.runAsync(() => service.deskHistory()))!
          .singleWhere((row) => row.id == position.id).stopPrice;
      expect(breakEven, closeTo((100 + .05 / .5) / .999, 1e-10));
      final shown = breakEven!.toStringAsPrecision(10);
      final summaryStop = by('quant-paper-current-stop-price');
      final durableStop = by('quant-paper-stop-price-${position.id}');
      final deskScroll = find.descendant(
          of: by('quant-paper-desk'), matching: find.byType(Scrollable)).first;
      Future<String?> readStop(Finder field, double step) async {
        await tester.scrollUntilVisible(field, step, scrollable: deskScroll);
        await tester.pumpAndSettle();
        return tester.widget<Text>(field).data;
      }

      // ListView virtualizes the two cards. Inspect each laid-out card via
      // scrolling rather than waiting for both to exist in the viewport cache.
      final journalStopLabel = await readStop(durableStop, 120);
      expect(journalStopLabel, contains(shown));
      expect(await readStop(summaryStop, -120), journalStopLabel);
      expect(await tester.runAsync(service.deskHalted), isTrue);
      expect(journal.entries.where((row) => row.kind == LedgerKind.openTrade), hasLength(1));
      await capture('break-even', 'quant-paper-break-even-receipt');
      await tap('quant-paper-reduce-${position.id}');
      await fill('quant-paper-reduce-amount', locale == 'ar' ? '٠٫٢' : '0.2');
      final lateExit = Completer<MarketQuote>();
      fixture.deferred = lateExit;
      await tap('quant-paper-reduce-confirm');
      await until(() => fixture.deferred == null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      lateExit.complete(MarketQuote(
        symbol: 'BTCUSDT', source: TradeSource.binance, bid: 106, ask: 106.1,
        timestampMs: fixture.now, bidUnits: 20, askUnits: 20,
      ));
      await until(() => enabled('quant-paper-refresh'));
      expect(journal.entries.where((e) => e.kind == LedgerKind.closedTrade), isEmpty);
      expect(by('quant-paper-reduction-receipt'), findsNothing);
      await tap('quant-paper-reduce-${position.id}');
      final retry = tester.widget<TextField>(by('quant-paper-reduce-amount'));
      expect(retry.readOnly, isTrue);
      expect(retry.controller!.text, '0.2');
      await capture('resume-reduction', 'quant-paper-reduce-confirm');
      await tap('quant-paper-reduce-confirm');
      await until(() => by('quant-paper-reduction-receipt').evaluate().isNotEmpty);
      final remaining = journal.entries.singleWhere(
          (row) => row.kind == LedgerKind.openTrade);
      expect(remaining.quantity, closeTo(.3, 1e-10));
      final partial = journal.entries.singleWhere(
          (row) => row.kind == LedgerKind.closedTrade);
      expect(partial.quantity, closeTo(.2, 1e-10));
      expect(partial.exitPrice, 106);
      await capture('partial', 'quant-paper-reduction-receipt');
      fixture.now += 1000;
      fixture.ask = 111.1;
      fixture.bid = 111.0;
      await tap('quant-paper-exit-${position.id}');
      await until(() =>
          journal.entries.where((row) => row.kind == LedgerKind.closedTrade).length == 2 &&
          enabled('quant-paper-refresh'));
      await capture('closed', 'quant-paper-history-${position.id}');
      expect(journal.entries.singleWhere((row) => row.id == remaining.id).exitPrice,
          111);
      await tap('quant-paper-audit');
      final auditExit = find.text(locale == 'ar' ? 'فحص الخروج' : 'Exit check');
      await until(() => auditExit.evaluate().isNotEmpty);
      expect(find.text(locale == 'ar'
          ? 'تعديل الوقف إلى التعادل'
          : 'Break-even stop adjusted'), findsOneWidget);
      await tester.pumpAndSettle();
      await capture('audit', 'quant-paper-audit');
      await closePanel();

      await tap('quant-paper-back');
      await tap('quant-open-paper-desk');
      await until(() => enabled('quant-paper-toggle-halt'));
      expect(visits, 2);
      expect(enabled('quant-paper-review'), false);
      expect((await tester.runAsync(service.deskHalted)), true);
      expect(
          (await tester.runAsync(() => service.deskHistory()))!.any((row) =>
              row.id == position.id && row.state == DeskPaperState.closed),
          true);
      await tap('quant-paper-portfolio');
      await until(() => by('quant-portfolio-realized').evaluate().isNotEmpty);
      expect(
        tester.widget<Text>(by('quant-portfolio-realized')).data,
        '+4.40 USD',
      );
      expect(by('quant-portfolio-position-${position.positionId}'), findsNothing);
      await capture('portfolio-recovered', 'quant-portfolio-realized');
      await closePanel();
      await motionFrames(12);
      expect(tester.takeException(), isNull);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
