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
  bool failRead = false, failWrite = false;
  bool failClear = false;
  Completer<void>? writing;
  Completer<void>? started;
  @override
  Future<String?> read() async {
    if (failRead) throw StateError('locked');
    return value;
  }
  @override
  Future<void> write(String pending) async {
    started?.complete();
    await writing?.future;
    if (failWrite) throw StateError('commit interrupted');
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
  bool selfService = false,
  http.Client? rawClient,
}) => Preview34CTrader(ownerData:true,ownerSelfService:selfService,dedicatedOrigin:_origin,
    pendingReturnStore:store,verifiedAppLink:verified??((_)async=>true),
    launch:launch??((_)async=>true),clock:time??(()=>_initial),
    client:rawClient??MockClient(request??((_)async=>throw StateError('unexpected request'))));

Future<bool> _open(Preview34CTrader broker) async {
  await broker.connect();
  return broker.openOwnerInvitation(
      '$_start#invite=${'B'*43}&challenge=${broker.ownerChallenge}');
}

const _selfPath = '/auth/ctrader/preview34/owner-connect';
const _qualified = {
  'enabled': true,
  'protocol': 'tradelab.ctrader.owner-connect.v1',
  'scope': 'accounts',
  'ownerVerification': 'passkey_uv_required',
  'demoOnly': true,
};

void main() {
  test('failed read and damaged return do not erase the device record', () async {
    for (final blocked in [true, false]) {
      final store = _Store()..value = '{'..failRead = blocked;
      final client = _client(store);
      await client.acceptReturn(_linked);
      await client.connect();
      expect(client.phase, Preview34CTraderPhase.disconnected);
      expect(store.value, '{');
      client.dispose();
    }
  });
  test('read failure permits later cold restoration without a new proof', () async {
    final store = _Store();
    final first = _client(store);
    expect(await _open(first), isTrue);
    first.dispose();
    final saved = store.value;
    store.failRead = true;
    final locked = _client(store);
    await locked.acceptReturn(_linked);
    locked.dispose();
    expect(store.value, saved);
    store.failRead = false;
    final retry = _client(store);
    addTearDown(retry.dispose);
    await retry.connect();
    expect(retry.phase, Preview34CTraderPhase.authorizing);
    expect(store.value, saved);
  });
  test('failed commit never launches the owner browser', () async {
    final store = _Store()..failWrite = true;
    var launches = 0;
    final client = _client(store, launch: (_) async { launches++; return true; });
    addTearDown(client.dispose);
    expect(await _open(client), isFalse);
    expect(launches, 0);
    expect(store.value, isNull);
  });
  test('newer proof blocks consumption and cleanup by a stale screen', () async {
    final store = _Store();
    var posts = 0;
    final client = _client(store, request: (_) async { posts++; throw StateError('unexpected'); });
    addTearDown(client.dispose);
    expect(await _open(client), isTrue);
    final other = jsonEncode((jsonDecode(store.value!) as Map)..['verifier'] = 'X'*43);
    store.value = other;
    await client.acceptReturn(_linked);
    await Future<void>.delayed(Duration.zero);
    expect(posts,0);
    expect(store.value,other);
  });

  test('self-service opens only the exact owner gate and cold return redeems once', () async {
    final store = _Store();
    final opened = <Uri>[];
    final first = _client(store,selfService:true,request:(req) async {
      expect(req.url.toString(),'$_origin$_selfPath/readiness');
      expect(req.method,'GET');
      expect(req.followRedirects,isFalse);
      expect(req.headers['authorization'],isNull);
      expect(req.body,isEmpty);
      return http.Response(jsonEncode(_qualified),200);
    },launch:(url) async {
      expect(store.value,isNotNull);
      opened.add(url);
      return true;
    });
    await first.connect();
    expect(first.phase,Preview34CTraderPhase.authorizing);
    expect(first.ownerChallenge,isNull);
    final url=opened.single;
    expect(url.origin,_origin);
    expect(url.path,_selfPath);
    expect(url.hasQuery,isFalse);
    expect(url.fragment, matches(RegExp(r'^challenge=[A-Za-z0-9_-]{43}$')));
    final saved=jsonDecode(store.value!) as Map;
    expect(url.fragment, isNot(contains(saved['verifier'])));
    expect(await first.openOwnerInvitation('$_start#invite=${'B'*43}&${url.fragment}'),isFalse);
    first.dispose();

    var redeemed=0;
    final second=_client(store,selfService:true,request:(req) async {
      redeemed++;
      expect(req.url.path,'/auth/ctrader/preview34/data-redeem');
      expect(store.value,isNull);
      expect(req.headers['authorization'],isNull);
      return http.Response(jsonEncode({'sessionToken':'fixture.read.session',
        'permission':'read_only','accountId':'42',
        'expiresUtcMs':_initial.millisecondsSinceEpoch+45000}),200);
    });
    addTearDown(second.dispose);
    await Future.wait([second.acceptReturn(_linked),second.acceptReturn(_linked)]);
    expect(redeemed,1);
    expect(second.phase,Preview34CTraderPhase.selecting);
  });

  for (final selfService in [false, true]) {
    test('owner return waits for secure persistence and launch dispatch (self-service=$selfService)', () async {
      final store = _Store()
        ..started = Completer<void>()
        ..writing = Completer<void>();
      final launchStarted = Completer<void>();
      final browser = Completer<bool>();
      var redemptions = 0;
      final broker = _client(store, selfService: selfService, request: (req) async {
        if (req.method == 'GET') {
          expect(req.url.path, '$_selfPath/readiness');
          return http.Response(jsonEncode(_qualified), 200);
        }
        expect(req.url.path, '/auth/ctrader/preview34/data-redeem');
        expect(store.value, isNull);
        redemptions++;
        return http.Response(jsonEncode({
          'sessionToken': 'fixture.read.session', 'permission': 'read_only',
          'accountId': '42', 'expiresUtcMs': _initial.millisecondsSinceEpoch + 45000,
        }), 200);
      }, launch: (_) {
        expect(store.value, isNotNull);
        launchStarted.complete();
        return browser.future;
      });
      addTearDown(broker.dispose);
      final opening = selfService ? broker.connect() : _open(broker);
      await store.started!.future;
      final early = broker.acceptReturn(_linked);
      try {
        await Future<void>.delayed(Duration.zero);
        expect(broker.phase, Preview34CTraderPhase.authorizing);
        expect(launchStarted.isCompleted, isFalse);
        expect(redemptions, 0);
      } finally {
        store.writing!.complete();
      }
      await early;
      await launchStarted.future;
      await Future.wait([broker.acceptReturn(_linked), broker.acceptReturn(_linked)]);
      expect(broker.phase, Preview34CTraderPhase.selecting);
      expect(redemptions, 1);
      // A late negative acknowledgement is possible after the callback
      // completed. It must not overwrite the selected-session state.
      browser.complete(!selfService);
      await opening;
      expect(broker.phase, Preview34CTraderPhase.selecting);
      expect(redemptions, 1);
    });
  }

  test('self-service has no invitation fallback and refuses missing or weakened readiness', () async {
    for(final (body,status,verified,expectRequests) in [
      (_qualified,404,true,1),
      (_qualified,410,true,1),
      (_qualified,302,true,1),
      (_qualified,401,true,1),
      (_qualified,503,true,1),
      ({..._qualified,'enabled':false},200,true,1),
      ({..._qualified,'scope':'trade'},200,true,1),
      ({..._qualified,'ownerVerification':'app_link_only'},200,true,1),
      ({..._qualified,'demoOnly':false},200,true,1),
      ({..._qualified,'redirect':'https://wrong.invalid'},200,true,1),
      (_qualified,200,false,0),
    ]) {
      final store=_Store();
      var requests=0, launches=0;
      final broker=_client(store,selfService:true,verified:(_) async => verified,
        request:(request) async {
          requests++;
          expect(request.method, 'GET');
          expect(request.url, Uri.parse('$_origin/auth/ctrader/preview34/owner-connect/readiness'));
          final headerNames = request.headers.keys.map((key) => key.toLowerCase());
          expect(headerNames, isNot(contains('authorization')));
          expect(headerNames, isNot(contains('cookie')));
          return http.Response(jsonEncode(body), status);
        },
        launch:(_) async { launches++; return true; });
      await broker.connect();
      await broker.acceptReturn(_linked);
      expect(broker.phase,Preview34CTraderPhase.rejected);
      expect(broker.connectionBlock, switch ((verified, status)) {
        (false, _) => PreviewCTraderConnectionBlock.appLinkUnverified,
        (true, 404 || 410) => PreviewCTraderConnectionBlock.ownerGateNotFound,
        _ => PreviewCTraderConnectionBlock.ownerGateUnavailable,
      });
      expect(broker.ownerChallenge,isNull);
      expect(store.value,isNull);
      expect(requests,expectRequests);
      expect(launches,0);
      broker.dispose();
    }
  });

  test('owner discovery stops an oversized unannounced stream without authorization', () async {
    final store = _Store();
    var read = 0;
    var retired = false;
    var launches = 0;
    Stream<List<int>> chunks() async* {
      try {
        for (var i = 0; i < 8; i++) {
          read++;
          yield List<int>.filled(576, 32);
        }
      } finally {
        retired = true;
      }
    }
    final broker = _client(store, selfService: true, rawClient: MockClient.streaming(
      (request, body) async {
        expect(request.url.path, '$_selfPath/readiness');
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], isNull);
        return http.StreamedResponse(chunks(), 200);
      },
    ), launch: (_) async { launches++; return true; });
    addTearDown(broker.dispose);
    await broker.connect();
    await Future<void>.delayed(Duration.zero);
    expect(read, 2);
    expect(retired, isTrue);
    expect(broker.phase, Preview34CTraderPhase.rejected);
    expect(broker.connectionBlock, PreviewCTraderConnectionBlock.ownerGateUnavailable);
    expect(store.value, isNull);
    expect(launches, 0);
  });

  test('self-service cannot adopt a pending manual invitation after a rebuild', () async {
    final store=_Store();
    final manual=_client(store);
    expect(await _open(manual),isTrue);
    manual.dispose();
    final self=_client(store,selfService:true);
    addTearDown(self.dispose);
    await self.acceptReturn(_linked);
    expect(self.phase,Preview34CTraderPhase.disconnected);
    expect(store.value,isNull);
  });

  test('disconnect fences a late readiness reply before persistence or launch', () async {
    final store=_Store();
    final response=Completer<http.Response>();
    final started=Completer<void>();
    var launches=0;
    final broker=_client(store,selfService:true,
      request:(_) { started.complete(); return response.future; },
      launch:(_) async { launches++; return true; });
    addTearDown(broker.dispose);
    final connecting=broker.connect();
    await started.future;
    broker.disconnect();
    response.complete(http.Response(jsonEncode(_qualified),200));
    await connecting;
    expect(broker.phase,Preview34CTraderPhase.disconnected);
    expect(launches,0);
    expect(store.value,isNull);
  });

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

  for (final launchThrows in [false, true]) {
    test('failed owner browser dispatch requires durable cleanup before reconnect (throws=$launchThrows)', () async {
      final store = _Store();
      var launches = 0;
      final broker = _client(store, selfService: true, launch: (_) async {
        launches++;
        expect(store.value, isNotNull);
        if (launches == 1) {
          store.failClear = true;
          if (launchThrows) throw StateError('fixture launcher unavailable');
          return false;
        }
        return true;
      }, request: (request) async {
        expect(request.url.path, '$_selfPath/readiness');
        return http.Response(jsonEncode(_qualified), 200);
      });
      addTearDown(broker.dispose);
      await broker.connect();
      await Future<void>.delayed(Duration.zero);
      expect(broker.phase, Preview34CTraderPhase.rejected);
      expect(broker.pendingCancellation, PreviewCTraderPendingCancellation.failed);
      expect(store.value, isNotNull);
      await broker.acceptReturn(_linked);
      await broker.connect();
      expect(launches, 1);
      store.failClear = false;
      expect(await broker.cancelPendingConnection(), isTrue);
      expect(store.value, isNull);
      await broker.connect();
      expect(launches, 2);
      expect(broker.phase, Preview34CTraderPhase.authorizing);
    });
  }

  test('startup blocks reconnect until invalid saved proof is erased', () async {
    final store = _Store()..value = '{'..failClear = true;
    var checks = 0;
    final broker = _client(store, selfService: true, verified: (_) async {
      checks++;
      return false;
    });
    addTearDown(broker.dispose);
    await broker.acceptReturn(_linked);
    expect(broker.phase, Preview34CTraderPhase.disconnected);
    expect(broker.pendingCancellation, PreviewCTraderPendingCancellation.failed);
    await broker.connect();
    expect(checks, 0);
    expect(store.value, '{');
    store.failClear = false;
    expect(await broker.cancelPendingConnection(), isTrue);
    expect(store.value, isNull);
    await broker.connect();
    expect(checks, 1);
    expect(broker.phase, Preview34CTraderPhase.rejected);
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
