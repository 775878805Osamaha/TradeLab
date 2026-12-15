import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ctrader.dart';
import 'package:tradelab_flutter/engineering_preview/preview_ctrader_pending_return.dart';

const _origin = 'https://tradelab-ctrader-preview-ro.vercel.app';
const _start = '$_origin/auth/ctrader/preview34/data-start';
final _linked = Uri.parse('$_origin/tradelab-preview34/ctrader-return#data_ticket=${'A' * 43}');
final _initial = DateTime.utc(2026,1,12,12);

class _Store implements PreviewCTraderPendingReturnStore {
  String? value;
  bool failClear = false;
  Completer<void>? writing;
  Completer<void>? started;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String pending) async {
    started?.complete();
    await writing?.future;
    value = pending;
  }
  @override
  Future<void> clear() async {
    if (failClear) throw StateError('fixture key store unavailable');
    value = null;
  }
}

Preview34CTrader _client(_Store store, {
  Future<http.Response> Function(http.Request)? request,
  Future<bool> Function(String)? verified,
  Future<bool> Function(Uri)? launch,
  DateTime Function()? time,
}) => Preview34CTrader(ownerData:true,dedicatedOrigin:_origin,
    pendingReturnStore:store,verifiedAppLink:verified??((_)async=>true),
    launch:launch??((_)async=>true),clock:time??(()=>_initial),
    client:MockClient(request??((_)async=>throw StateError('unexpected request'))));

Future<bool> _open(Preview34CTrader broker) async {
  await broker.connect();
  return broker.openOwnerInvitation(
      '$_start#invite=${'B'*43}&challenge=${broker.ownerChallenge}');
}

void main() {
  test('approved owner return survives cold restart and is consumed once before POST', () async {
    final store = _Store();
    final first=_client(store,launch:(_)async {
      expect(store.value,isNotNull,reason:'durable proof must precede external browser');
      final persisted = jsonDecode(store.value!) as Map;
      expect(persisted.keys.toSet(), {'origin','verifier','issuedUtcMs','expiresUtcMs'});
      expect(persisted['expiresUtcMs']-persisted['issuedUtcMs'],600000);
      return true;
    });
    expect(await _open(first),isTrue);
    first.dispose();
    var posts=0;
    final second=_client(store,request:(req)async {
      posts++;
      expect(req.url.path,'/auth/ctrader/preview34/data-redeem');
      expect(store.value,isNull);
      expect(req.headers['authorization'],isNull);
      return http.Response(jsonEncode({
        'sessionToken':'fixture.read.session','permission':'read_only',
        'accountId':'42','expiresUtcMs':_initial.millisecondsSinceEpoch+45000,
      }),200);
    });
    addTearDown(second.dispose);
    await Future.wait([second.acceptReturn(_linked),second.acceptReturn(_linked)]);
    expect(second.phase,Preview34CTraderPhase.selecting);
    expect(posts,1);
    expect(store.value,isNull,reason:'no broker credentials persist');
  });

  test('cannot recover without the bound owner-opened flow', () async {
    final store=_Store();
    final first=_client(store);
    await first.connect();
    expect(first.ownerChallenge,isNotNull);
    expect(store.value,isNull);
    first.dispose();
    final second=_client(store);
    addTearDown(second.dispose);
    await second.acceptReturn(_linked);
    expect(second.phase,Preview34CTraderPhase.disconnected);
  });

  test('cold return fails closed on failed secure erase or expiry while checking App Links', () async {
    for (final blockedErase in [true,false]) {
      final store = _Store();
      final first=_client(store);
      expect(await _open(first),isTrue);
      first.dispose();
      store.failClear=blockedErase;
      var clock=_initial;
      var posts=0;
      final next=_client(store,time:()=>clock,verified:(_)async {
        if (!blockedErase) clock=_initial.add(const Duration(minutes:11));
        return true;
      },request:(_)async {
        posts++;
        throw StateError('unexpected');
      });
      await next.acceptReturn(_linked);
      expect(next.phase,Preview34CTraderPhase.rejected);
      expect(posts,0);
      next.dispose();
    }
  });

  test('disconnect during the secure write prevents launch and erases the stale proof', () async {
    final store=_Store();
    var launches=0;
    final first=_client(store,launch:(_)async {launches++; return true;});
    addTearDown(first.dispose);
    await first.connect();
    store.writing=Completer<void>();
    store.started=Completer<void>();
    final pending=first.openOwnerInvitation(
      '$_start#invite=${'B'*43}&challenge=${first.ownerChallenge}');
    await store.started!.future;
    first.disconnect();
    store.writing!.complete();
    expect(await pending,isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(launches,0);
    expect(store.value,isNull);
    expect(first.phase,Preview34CTraderPhase.disconnected);
  });
}
