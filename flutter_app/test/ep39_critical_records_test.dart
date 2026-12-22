import 'dart:async';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_research.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_forward_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

class _Disk implements FlutterSecureStorage {
  String? raw;
  int writes = 0;
  bool offline = false, interrupted = false;
  Completer<String?>? delay;
  Future<String?> _read() async {
    if (offline) throw StateError('offline');
    if (delay != null) return delay!.future;
    return raw;
  }
  Future<void> _write(String value) async {
    if (interrupted) throw StateError('interrupted');
    writes++;
    raw = value;
  }
  @override
  dynamic noSuchMethod(Invocation c) {
    if (c.memberName == #read) return _read();
    if (c.memberName == #write) return _write(c.namedArguments[#value] as String);
    throw StateError('unexpected operation');
  }
}

void main() {
  String wire(String name) => File('${Platform.environment["QUANT_FIXTURES"]}/$name.json').readAsStringSync();
  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }
  test('failed watchlist commit blocks queued drafts until a verified reload', () async {
    const prior = '{"version":1,"favorites":["BTCUSDT"]}';
    final disk = _Disk()..raw = prior..interrupted = true;
    final watch = WatchlistController(storage:disk);
    addTearDown(watch.dispose);
    await watch.load();
    watch.toggleFavorite('ETHUSDT');
    watch.toggleFavorite('EURUSD');
    await watch.pendingWrites;
    expect(watch.restoreBlocked,isTrue);
    expect(disk.raw,prior);
    disk.interrupted=false;
    await watch.load();
    expect(watch.favorites,{'BTCUSDT'});
    watch.toggleFavorite('ETHUSDT');
    await watch.pendingWrites;
    expect(jsonDecode(disk.raw!)['favorites'],['BTCUSDT','ETHUSDT']);
  });
  for (final kind in ['risk', 'forward']) {
    for (final fault in ['malformed', 'race', 'interrupted', 'delayed']) {
      testWidgets('$kind protects prior record on $fault and permits recovery', (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 2600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final store = _Disk();
        final parent = QuantIntentReceipt.parse(wire('intent'));
        final valid = wire(kind == 'risk' ? 'risk' : 'same-forward');
        final prefix = 'quant-$kind-';
        final saved = find.byKey(Key(kind == 'risk' ? 'quant-risk-reasons' : 'quant-forward-saved-card'));
        Future<void> open(_Disk disk) async {
          await tester.pumpWidget(MaterialApp(home: kind == 'risk'
            ? QuantRiskScreen(backtest: parent, storage: disk)
            : QuantForwardScreen(backtest: parent, storage: disk)));
          await tester.pumpAndSettle();
        }
        if (fault == 'delayed') {
          final old = _Disk()..delay = Completer<String?>();
          await open(old);
          store.raw = valid;
          await open(store);
          old.delay!.complete('{');
          await tester.pumpAndSettle();
          expect(saved, findsOneWidget);
          expect(old.writes, 0);
          return;
        }
        if (fault == 'malformed') store.raw = '{';
        if (fault == 'interrupted') store.raw = ' $valid';
        await open(store);
        await tap(tester, prefix + (kind == 'risk' ? 'diagnostics' : 'advanced-import'));
        await tester.enterText(find.byKey(Key('${prefix}paste')), valid);
        if (fault == 'race') store.raw = ' $valid';
        if (fault == 'interrupted') store.interrupted = true;
        final before = store.raw;
        if (fault == 'malformed') {
          expect(tester.widget<OutlinedButton>(find.byKey(Key('${prefix}save'))).onPressed, isNull);
        } else {
          await tap(tester, '${prefix}save');
        }
        expect(store.writes, 0);
        expect(store.raw, before);
        store.interrupted = false;
        store.raw = valid;
        await tap(tester, '${prefix}retry-read');
        expect(saved, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await open(store);
        expect(saved, findsOneWidget);
      });
    }
  }
  for (final fault in ['read','invalid','oversize','race','interrupted']) {
    testWidgets('chart history $fault preserves saved answers until reload', (tester) async {
      await tester.binding.setSurfaceSize(const Size(550, 1700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final disk = _Disk()..raw = '["older"]';
      if (fault == 'read') disk.offline = true;
      if (fault == 'invalid') disk.raw = '[1]';
      if (fault == 'oversize') disk.raw = jsonEncode(List.filled(21,'old'));
      if (fault == 'interrupted') disk.interrupted = true;
      Widget chart() => MaterialApp(home: ChartResearch(
        storage: disk, symbol:'BINANCE:BTCUSDT', interval:'5m', source:'Fixture',
        step:300000, replay:false, studies:const [],
        bars:[for (var i=0;i<3;i++) PineChartCandle(
          const TradeCandle(1,3,1,2,sourceVolume:1),i*300000,(i+1)*300000)]));
      await tester.pumpWidget(chart());
      await tester.pumpAndSettle();
      if (fault == 'race') disk.raw = '["newer"]';
      final prior = disk.raw;
      await tap(tester,'ask-Trend');
      expect(disk.raw,prior);
      expect(disk.writes,0);
      disk..offline=false..interrupted=false..raw='["recovered"]';
      await tap(tester,'research-reload');
      expect(find.text('recovered'), findsOneWidget);
      await tap(tester,'ask-Trend');
      expect(disk.writes,1);
      expect(jsonDecode(disk.raw!).last,'recovered');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(chart());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('answer-1')), findsOneWidget);
    });
  }
}
