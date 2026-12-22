import 'package:tradelab_flutter/engineering_preview/preview34_quant_forward_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';

class _Store implements FlutterSecureStorage {
  Future<String?> Function() readNow = () async => throw StateError('offline');
  final writes = <String>[];
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #read) return readNow();
    if (call.memberName == #write) {
      writes.add(call.namedArguments[#value] as String);
      return Future<void>.value();
    }
    throw StateError('unexpected method');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final saved = jsonEncode({'version': 1, 'favorites': ['BTCUSDT']});
  for (final fault in ['offline', 'malformed', 'pending']) {
    test('watchlist protects unreadable snapshot: $fault', () async {
      final store = _Store();
      final watch = WatchlistController(storage: store);
      addTearDown(watch.dispose);
      final read = Completer<String?>();
      if (fault == 'pending') store.readNow = () => read.future;
      if (fault == 'malformed') store.readNow = () async => '{';
      final restore = watch.load();
      if (fault == 'pending') {
        watch.toggleFavorite('ETHUSDT');
        read.complete(saved);
      }
      await restore;
      watch.toggleFavorite('EURUSD');
      await watch.pendingWrites;
      expect(watch.restoreBlocked, isTrue);
      expect(store.writes, isEmpty);
      store.readNow = () async => saved;
      await watch.load();
      expect(watch.restoreBlocked, isFalse);
      expect(watch.favorites, {'BTCUSDT'});
      watch.toggleFavorite('ETHUSDT');
      await watch.pendingWrites;
      expect(jsonDecode(store.writes.single)['favorites'], ['BTCUSDT','ETHUSDT']);
    });
  }

  testWidgets('risk read failure is distinct from an empty receipt', (tester) async {
    final store = _Store();
    final body = jsonEncode({
      for (final field in ['experiment','strategy_revision','development_plan','development_data','engine'])
        '${field}_sha256': 'a' * 64,
      'schema':'tradelab.quant.intent-backtest.v1',
      'scope':'local_binance_spot_development_only',
      'status':'COMPILE_REJECTED', 'executed':false, 'validation_performed':false,
      'paper_eligible':false, 'backtest':null,
      'compile':{'outcome':'rejected','script_kind':null,'diagnostics':[]},
    });
    final backtest = QuantIntentReceipt.parse(jsonEncode({
      'body':body, 'sha256':sha256.convert(utf8.encode(body)).toString(),
    }));
    await tester.pumpWidget(MaterialApp(home: QuantRiskScreen(backtest:backtest,storage:store)));
    await tester.pumpAndSettle();
    final retry = find.byKey(const Key('quant-risk-retry-read'));
    expect(retry, findsOneWidget);
    expect(find.textContaining('No saved risk review'), findsNothing);
    await tester.tap(find.byKey(const Key('quant-risk-diagnostics')));
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('quant-risk-save'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    store.readNow = () async => null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(find.textContaining('No saved risk review'), findsOneWidget);
    expect(store.writes, isEmpty);
  });
  testWidgets('forward read failure is distinct from an empty receipt', (tester) async {
    final store = _Store();
    final body = jsonEncode({
      for (final field in ['experiment','strategy_revision','development_plan','development_data','engine'])
        '${field}_sha256': 'a' * 64,
      'schema':'tradelab.quant.intent-backtest.v1',
      'scope':'local_binance_spot_development_only',
      'status':'COMPILE_REJECTED', 'executed':false, 'validation_performed':false,
      'paper_eligible':false, 'backtest':null,
      'compile':{'outcome':'rejected','script_kind':null,'diagnostics':[]},
    });
    final backtest = QuantIntentReceipt.parse(jsonEncode({
      'body':body, 'sha256':sha256.convert(utf8.encode(body)).toString(),
    }));
    await tester.pumpWidget(MaterialApp(home: QuantForwardScreen(backtest:backtest,storage:store)));
    await tester.pumpAndSettle();
    final retry = find.byKey(const Key('quant-forward-retry-read'));
    expect(retry, findsOneWidget);
    expect(find.textContaining('No saved diagnostic'), findsNothing);
    await tester.tap(find.byKey(const Key('quant-forward-advanced-import')));
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('quant-forward-save'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    store.readNow = () async => null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(find.textContaining('No saved diagnostic'), findsOneWidget);
    expect(store.writes, isEmpty);
  });
}
