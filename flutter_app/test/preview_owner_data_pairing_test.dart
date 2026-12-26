import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ctrader.dart';
import 'package:tradelab_flutter/engineering_preview/preview_owner_chart_cache.dart';

const _root = 'https://tradelab-ctrader-preview-ro.vercel.app';
const _base = '/auth/ctrader/preview34';
const _return = '$_root/tradelab-preview34/ctrader-return';
final _now = DateTime.utc(2026, 1, 12);
final _ticket = 'a' * 43;
final _invite = 'b' * 43;
const _session = 'fixture.read.session';

Uri _invitation(String challenge) =>
    Uri.parse('$_root$_base/data-start#invite=$_invite&challenge=$challenge');

http.Response _json(Object value) => http.Response(
      jsonEncode(value),
      200,
      headers: {'Content-Type': 'application/json;charset=utf-8'},
    );

Map<String, Object> _lease() => {
      'sessionToken': _session,
      'permission': 'read_only',
      'expiresUtcMs': _now.millisecondsSinceEpoch + 60000,
      'accountId': '42',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'owner ticket uses only pinned redemption and its bound DEMO account',
    () async {
      late String challenge;
      final opened = <Uri>[];
      final calls = <String>[];
      final c = Preview34CTrader(
        ownerData: true,
        dedicatedOrigin: _root,
        verifiedAppLink: (_) async => true,
        launch: (url) async {
          opened.add(url);
          return true;
        },
        clock: () => _now,
        client: MockClient((request) async {
          calls.add(request.url.path);
          expect(request.followRedirects, isFalse);
          expect(request.url.origin, _root);
          if (request.url.path == '$_base/data-redeem') {
            expect(request.headers['authorization'], isNull);
            final body = jsonDecode(request.body) as Map;
            expect(body['ticket'], _ticket);
            final proof = body['verifier'] as String;
            expect(
              base64Url
                  .encode(sha256.convert(ascii.encode(proof)).bytes)
                  .replaceAll('=', ''),
              challenge,
            );
            return _json(_lease());
          }
          expect(request.url.path, '/v1/owner-read/symbols');
          expect(request.headers['authorization'], 'Bearer $_session');
          expect(request.url.query, 'taxonomy=1');
          return _json({
            'symbols': [
              {'id': 5, 'name': 'GOLD.demo', 'category': 'Precious metals', 'assetClass': 'Commodities'},
            ],
          });
        }),
      );
      addTearDown(c.dispose);
      await c.connect();
      challenge = c.ownerChallenge!;
      expect(calls, isEmpty);
      expect(await c.openOwnerInvitation('/relative'), isFalse);
      expect(
        await c.openOwnerInvitation(_invitation('z' * 43).toString()),
        isFalse,
      );
      expect(opened, isEmpty);
      await c.acceptReturn(Uri.parse('$_return#data_ticket=$_ticket'));
      expect(
        calls,
        isEmpty,
        reason: 'An unopened invitation cannot redeem anything.',
      );
      final link = _invitation(challenge);
      expect(await c.openOwnerInvitation(link.toString()), isTrue);
      expect(opened, [link]);
      await c.acceptReturn(Uri.parse('$_return#ticket=legacy.iv.mac'));
      await c.acceptReturn(Uri.parse('$_return?x=1#data_ticket=$_ticket'));
      expect(calls, isEmpty);
      final response = Uri.parse('$_return#data_ticket=$_ticket');
      await Future.wait([c.acceptReturn(response), c.acceptReturn(response)]);
      expect(calls, ['$_base/data-redeem']);
      expect(c.phase, Preview34CTraderPhase.selecting);
      expect(c.accountOptions.single.live, isFalse);
      c.selectAccount(0);
      final discovered = (await c.supportedMarkets()).single;
      expect(discovered.code, 'GOLD.demo');
      expect(discovered.kind, InstrumentKind.brokerMarket);
      expect(discovered.brokerCategory, 'Precious metals');
      expect(discovered.brokerAssetClass, 'Commodities');
      expect(calls, ['$_base/data-redeem', '/v1/owner-read/symbols']);
    },
  );

  test(
    'disconnect aborts a local generation before a late redemption',
    () async {
      final response = Completer<http.Response>();
      final started = Completer<void>();
      final c = Preview34CTrader(
        ownerData: true,
        dedicatedOrigin: _root,
        clock: () => _now,
        verifiedAppLink: (_) async => true,
        launch: (_) async => true,
        client: MockClient((_) {
          started.complete();
          return response.future;
        }),
      );
      addTearDown(c.dispose);
      await c.connect();
      await c.openOwnerInvitation(_invitation(c.ownerChallenge!).toString());
      final attempt = c.acceptReturn(
        Uri.parse('$_return#data_ticket=$_ticket'),
      );
      await started.future;
      c.disconnect();
      response.complete(_json(_lease()));
      await attempt;
      expect(c.phase, Preview34CTraderPhase.disconnected);
      expect(c.canRead, isFalse);
      expect(c.accountOptions, isEmpty);
    },
  );

  test(
      'chart history consumes only a bound short ticket and verified closed bars',
      () async {
    const gold = TradeSymbol(
        'XAU.fixture', '', InstrumentKind.gold, TradeSource.ctrader);
    const step = 300000;
    final now = _now.millisecondsSinceEpoch;
    final calls = <String>[];
    final directory = await Directory.systemTemp.createTemp('owner-chart-wire-');
    final path = p.join(directory.path, 'chart.sqlite');
    addTearDown(() async {
      await databaseFactoryFfi.deleteDatabase(path);
      await directory.delete(recursive: true);
    });
    var variant = 'good';
    final waitHistory = Completer<void>();
    final stale = Completer<http.Response>();
    final c = Preview34CTrader(
      chartCache: PreviewOwnerChartCache(factory: databaseFactoryFfi, path: path),
      ownerData: true,
      dedicatedOrigin: _root,
      clock: () => _now,
      verifiedAppLink: (_) async => true,
      launch: (_) async => true,
      client: MockClient((request) async {
        final path = request.url.path;
        calls.add(path);
        expect(request.followRedirects, isFalse);
        if (path == '$_base/data-redeem') return _json(_lease());
        if (path == '/v1/owner-read/symbols') {
          expect(request.headers['authorization'], 'Bearer $_session');
          return _json({
            'symbols': [
              {'id': 73, 'name': gold.code}
            ]
          });
        }
        if (path == '/v1/owner-read/ticket') {
          expect(request.headers['authorization'], 'Bearer $_session');
          expect(jsonDecode(request.body), {'account': 42, 'symbol': 73});
          return _json(
              {'symbol': 73, 'ticket': _ticket, 'expiresUtcMs': now + 45000});
        }
        expect(path, '/v1/owner-read/history');
        expect(request.headers['authorization'], 'Bearer $_ticket');
        expect(request.url.queryParameters.keys.toSet(),
            {'from', 'to', 'period', 'symbol'});
        expect(request.url.queryParameters['symbol'], '73');
        expect(request.url.queryParameters['period'], 'M5');
        if (variant == 'late') {
          waitHistory.complete();
          return stale.future;
        }
        final upper = int.parse(request.url.queryParameters['to']!);
        final lower = upper - 2 * step;
        Map<String, Object> candle(int t) => {
              'timestamp': t,
              'open': 2000,
              'high': 2003,
              'low': 1999,
              'close': variant == 'conflict' ? 2001 : 2002,
              'volume': 18,
            };
        return _json({
          'candles': [
            candle(lower),
            candle(variant == 'open' ? upper + step : upper)
          ],
          'nextTo': lower - 1,
          'status': 'continue',
          'uncertainGaps': [
            if (variant != 'gap') {'after': lower, 'before': upper},
          ],
        });
      }),
    );
    addTearDown(c.dispose);
    await c.connect();
    await c.openOwnerInvitation(_invitation(c.ownerChallenge!).toString());
    await c.acceptReturn(Uri.parse('$_return#data_ticket=$_ticket'));
    c.selectAccount(0);
    final current = await c.load(gold, '5m');
    expect(
        current.candles.map((c) => c.openUtcMs), [now - 3 * step, now - step]);
    expect(current.candles.last.closeUtcMs, now);
    final older =
        await c.load(gold, '5m', beforeUtcMs: current.candles.first.openUtcMs);
    expect(older.candles.last.closeUtcMs, current.candles.first.openUtcMs);
    variant = 'conflict';
    await expectLater(c.load(gold, '5m'), throwsFormatException);
    variant = 'gap';
    await expectLater(c.load(gold, '5m'), throwsFormatException);
    variant = 'open';
    await expectLater(c.load(gold, '5m'), throwsFormatException);
    variant = 'late';
    final pending = c.load(gold, '5m');
    await waitHistory.future;
    final checked = expectLater(pending, throwsFormatException);
    c.disconnect();
    stale.complete(_json({}));
    await checked;
    expect(
        calls.where((p) => !p.contains('owner-read')), ['$_base/data-redeem']);
  });

  test('owner mode cannot silently fall back to another host', () async {
    final c = Preview34CTrader(
      ownerData: true,
      dedicatedOrigin: 'https://other.example',
      verifiedAppLink: (_) async => throw StateError('unexpected verification'),
      launch: (_) async => throw StateError('unexpected launch'),
      client: MockClient((_) => throw StateError('unexpected request')),
    );
    addTearDown(c.dispose);
    await c.connect();
    expect(c.phase, Preview34CTraderPhase.unavailable);
  });
}
