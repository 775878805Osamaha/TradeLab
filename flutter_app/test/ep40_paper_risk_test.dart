import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_paper_desk.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/paper/paper_desk_execution.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';

import 'paper_desk_execution_test.dart' show TestFeed, eth, plan;

void main() {
  sqfliteFfiInit();
  for (final code in ['ar', 'en']) {
    testWidgets('$code paper confirmation follows the reviewed ticket through risk and stop changes',
        (t) async {
      final ar = code == 'ar';
      final directory = Directory.systemTemp.createTempSync('ep40-paper-risk-');
      final factory = createDatabaseFactoryFfi(noIsolate: true);
      final db = SqlitePaperJournalStore(factory: factory);
      final journal = PaperJournalController(store: db);
      final feed = TestFeed();
      final desk = PaperTradeService(
        journal: journal,
        quotes: feed,
        nowMs: () => feed.now,
      );
      addTearDown(() async {
        journal.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });
      final held = await t.runAsync(() async {
        await factory.setDatabasesPath(directory.path);
        await journal.refresh();
        await journal.add(LedgerEntry(
          id: 0,
          accountKey: deskPaperAccount,
          kind: LedgerKind.deposit,
          amount: 1000,
          timestampMs: feed.now,
        ));
        await desk.setDeskHalted(false);
        return desk.commitDesk(await desk.reviewDesk(eth, plan));
      });
      expect(held?.state, DeskPaperState.opened);
      feed.now++;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(460, 2400);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(MaterialApp(
        locale: Locale(code),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Preview34QuantPaperDesk(
          initialCode: 'BTCUSDT',
          service: desk,
          current: () => true,
        ),
      ));

      Finder key(String suffix) => find.byKey(Key('quant-paper-$suffix'));
      bool enabled(String suffix) => key(suffix).evaluate().isNotEmpty &&
          t.widget<PreviewAction>(key(suffix)).onPressed != null;
      bool decision(String text) => find.descendant(
          of: key('current-decision'), matching: find.textContaining(text)).evaluate().isNotEmpty;
      Future<void> until(bool Function() ready, String reason) async {
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 20));
          if (ready()) return;
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
        expect(ready(), isTrue, reason: reason);
      }
      Future<void> tap(String suffix) async {
        await until(() => enabled(suffix), 'button $suffix');
        await t.ensureVisible(key(suffix));
        await t.pumpAndSettle();
        await t.tap(key(suffix));
        await t.pump();
      }
      Future<void> field(String suffix, String text) async {
        await t.enterText(key(suffix), text);
        await t.pump();
      }
      Future<void> review() async {
        feed.now++;
        await tap('review');
        await until(() => enabled('confirm'), 'new BTC review');
        expect(decision('BTCUSDT'), isTrue);
        expect(key('review-cleared'), findsNothing);
      }
      void noConfirmation() {
        expect(key('confirm'), findsNothing);
        expect(t.widget<Text>(key('review-cleared')).data,
            contains(ar ? 'أُلغيت المراجعة السابقة' : 'Previous review cleared'));
      }

      await until(() => enabled('review'), 'funded desk');
      await field('units', ar ? '١' : '1');
      await field('stop', ar ? '٨٠' : '80');
      await field('target', ar ? '١١٠' : '110');
      await tap('review');
      await until(() => enabled('review') && decision(ar
          ? 'تتجاوز المخاطرة المقدّرة حد الصفقة.'
          : 'Estimated risk exceeds the per-trade limit.'), 'reject excessive risk');
      expect(key('confirm'), findsNothing);

      await field('stop', ar ? '٩٥' : '95');
      await review();
      final previousTap = t.widget<PreviewAction>(key('confirm')).onPressed!;
      // The position check replaces the decision shown beside Confirm. A
      // pending BTC entry must never be offered under the ETH result.
      await tap('exit-${held!.id}');
      await until(() => enabled('review') && decision('ETHUSDT'), 'ETH position check');
      noConfirmation();

      await review();
      await t.runAsync(() async {
        await desk.setDeskHalted(true);
        await desk.setDeskHalted(false);
      });
      await tap('refresh');
      await until(() => enabled('review'), 'read changed journal');
      noConfirmation();

      await review();
      previousTap(); // A callback retained by the previous UI frame.
      await t.pump();
      expect(enabled('confirm'), isTrue);
      final waiting = Completer<void>();
      feed.pending = waiting.future;
      await tap('confirm');
      expect(enabled('review'), isFalse);
      expect(enabled('toggle-halt'), isTrue);
      await tap('toggle-halt');
      await until(() => t.widget<Text>(key('halt-status')).data ==
          (ar ? 'إيقاف الطوارئ العام: مفعّل' : 'Global emergency stop: active'),
          'emergency stop while the confirmation waits for a quote');
      waiting.complete();
      await until(() => enabled('toggle-halt') && decision(ar
          ? 'إيقاف الطوارئ مفعّل.' : 'The emergency stop is active.'), 'halted confirmation');
      expect(key('confirm'), findsNothing);
      expect(enabled('review'), isFalse);
      await tap('toggle-halt');
      await until(() => enabled('review'), 'explicit rearm');
      expect(key('confirm'), findsNothing);

      final history = await t.runAsync(() => desk.deskHistory());
      expect(history!.where((d) => d.state == DeskPaperState.opened).single.id, held.id);
      expect(history.where((d) => d.reason == DeskPaperReason.tradeRisk), hasLength(1));
      expect(history.where((d) => d.reason == DeskPaperReason.halted), hasLength(1));
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
