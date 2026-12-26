import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/market_controller.dart';

class _Pending implements FlutterSecureStorage {
  int reads = 0, deletes = 0;
  late Future<String?> Function(int) readValue;
  @override
  dynamic noSuchMethod(Invocation call) {
    expect(call.namedArguments[#key], 'tradelab_flutter_oauth_pending');
    if (call.memberName == #read) return readValue(++reads);
    if (call.memberName == #delete) {
      deletes++;
      return Future<void>.error(StateError('synthetic storage fault'));
    }
    throw StateError('unexpected operation');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final callback = Uri.parse('tradelabflutter://oauth/ctrader?ticket=fixture');
  const expired = '{"created":0,"verifier":"synthetic"}';
  for (final fault in ['read','recheck','changed','cleanup']) {
    test('read-only callback preserves pending state on $fault', () async {
      final store = _Pending()..readValue = (n) async {
        if (fault == 'read' || (fault == 'recheck' && n == 2)) throw StateError('offline');
        if (fault == 'changed' && n == 2) return 'newer';
        return expired;
      };
      final market = MarketController(storage: store);
      addTearDown(market.dispose);
      await market.completeOAuth(callback);
      expect(store.deletes, fault == 'cleanup' ? 1 : 0);
      expect(market.busy, isFalse);
      expect(market.error, isNotNull);
      expect(market.ctraderConnected, isFalse);
      expect(market.ctraderScope, 0);
      store.readValue = (_) async => null;
      final before = store.reads;
      await market.completeOAuth(callback);
      expect(store.reads, before + 1);
      expect(market.busy, isFalse);
    });
  }
  test('duplicate return during pending read cannot start another read', () async {
    final wait = Completer<String?>();
    final store = _Pending()..readValue = (_) => wait.future;
    final market = MarketController(storage: store);
    addTearDown(market.dispose);
    final first = market.completeOAuth(callback);
    await market.completeOAuth(callback);
    expect(store.reads, 1);
    wait.complete(null);
    await first;
    expect(market.busy, isFalse);
    expect(store.deletes, 0);
  });
}
