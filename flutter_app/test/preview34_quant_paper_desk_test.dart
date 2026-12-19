import 'dart:io';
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
  double bid = 99.90;
  double ask = 100;
  int now = DateTime.now().millisecondsSinceEpoch + 60000;

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    expect(symbol.source, TradeSource.binance);
    expect(symbol.code, 'BTCUSDT');
    calls++;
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
        '$locale Quant Desk → fund → reject → review → confirm → halt → exit → reopen',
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
              target, key == 'quant-paper-toggle-halt' ? -150 : 150,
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
            theme: evidence == null && motion == null
                ? null
                : ThemeData(
                    fontFamily: locale == 'ar' ? 'DeskUiArabic' : 'DeskUiLatin',
                    fontFamilyFallback: const ['DeskUiLatin', 'DeskUiArabic']),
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
      final history = (await tester.runAsync(service.deskHistory))!;
      final position =
          history.singleWhere((row) => row.state == DeskPaperState.opened);
      expect(position.entryPrice, 100);
      await tap('quant-paper-toggle-halt');
      await until(() =>
          enabled('quant-paper-toggle-halt') &&
          find
              .text(locale == 'ar'
                  ? 'إيقاف طوارئ المكتب: مفعّل'
                  : 'Desk emergency stop: active')
              .evaluate()
              .isNotEmpty);
      fixture.ask = 111.1;
      fixture.bid = 111.0;
      await tap('quant-paper-exit-${position.id}');
      await until(() =>
          journal.entries.any((row) => row.kind == LedgerKind.closedTrade) &&
          enabled('quant-paper-refresh'));
      await capture('closed', 'quant-paper-history-${position.id}');
      expect(journal.entries.last.exitPrice, 111);
      await tap('quant-paper-audit');
      final auditExit = find.text(locale == 'ar' ? 'فحص الخروج' : 'Exit check');
      await until(() => auditExit.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await capture('audit', 'quant-paper-audit');
      final close = find.byTooltip(locale == 'ar' ? 'إغلاق' : 'Close').last;
      await tester.ensureVisible(close);
      await tester.pumpAndSettle();
      await tester.tap(close);
      await motionFrames(10);
      await tester.pumpAndSettle();

      await tap('quant-paper-back');
      await tap('quant-open-paper-desk');
      await until(() => enabled('quant-paper-toggle-halt'));
      expect(visits, 2);
      expect(enabled('quant-paper-review'), false);
      expect((await tester.runAsync(service.deskHalted)), true);
      expect(
          (await tester.runAsync(service.deskHistory))!.any((row) =>
              row.id == position.id && row.state == DeskPaperState.closed),
          true);
      await motionFrames(12);
      expect(tester.takeException(), isNull);
    });
  }
}
