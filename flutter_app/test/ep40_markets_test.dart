import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

import 'preview34_spot_ticker_feed_test.dart' show tick;

final class _Socket implements PreviewTickerSocket {
  final incoming = StreamController<Object?>.broadcast(sync: true);
  bool closed = false;

  @override
  Stream<Object?> get messages => incoming.stream;

  @override
  Future<void> close() async {
    closed = true;
    await incoming.close();
  }
}

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets('$language Markets requires new published prices after disconnect', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await t.binding.setSurfaceSize(const Size(400, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final sockets = <_Socket>[];
      final requests = <String>[];
      final ar = language == 'ar';
      final locale = Locale(language);
      var now = DateTime.utc(2025, 1, 1, 12).millisecondsSinceEpoch;
      var snapshot = now - 2000;
      final waiting = ar ? 'بانتظار أسعار حديثة' : 'Waiting for fresh stream prices';
      final retry = ar ? 'إعادة الاتصال' : 'Reconnecting';
      final healthy = ar ? 'بث أسعار Binance Spot متصل' : 'price stream connected';
      Finder key(String id) => find.byKey(Key(id));
      String text(String id) => t.widget<Text>(key(id)).data!;
      String health() => text('preview34-spot-health');
      String price() => text('preview34-markets-price-BTCUSDT');
      Future<void> advance(int milliseconds) async {
        now += milliseconds;
        await t.pump(Duration(milliseconds: milliseconds));
        await t.pump();
      }

      await t.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        home: Preview34Shell(
          locale: locale, dark: false, onDark: (_) {}, onLocale: (_) {},
          marketRefreshEnabled: true, marketTickerEnabled: true,
          marketClock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
          marketLoader: (_, __) async => throw const FormatException('No chart fixture'),
          statsLoader: (symbol) async {
            requests.add(symbol);
            return PreviewMarketStat(symbol, 89, 1.25, snapshot);
          },
          tickerOpener: (plan, _) async {
            expect(plan.symbols.keys.toSet(), {'BTCUSDT', 'ETHUSDT'});
            final socket = _Socket();
            sockets.add(socket);
            return socket;
          },
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(key('preview34-tab-3'));
      await t.pumpAndSettle();
      await advance(320);
      await t.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(price(), '89.0');
      final beforeDisconnect = now;
      sockets.single.incoming.add(tick('BTCUSDT', now, close: '93.75'));
      await t.pump();
      expect(health(), contains(waiting));
      await advance(500);
      expect(health(), contains(healthy));
      expect(price(), '93.75');

      sockets.single.incoming.addError(StateError('offline'));
      await t.pump();
      expect(health(), contains(retry));
      await advance(2050);
      expect(sockets, hasLength(2));
      expect(sockets.first.closed, isTrue);
      // The new transport replays the last timestamp with a different price.
      sockets.last.incoming.add(tick('BTCUSDT', beforeDisconnect, close: '95.55'));
      await advance(500);
      expect(health(), contains(retry));
      expect(price(), '93.75');
      expect(requests, hasLength(2));

      snapshot = now - 11; // Same provider close as the next streamed ticker.
      sockets.last.incoming.add(tick('BTCUSDT', now, close: '97.25'));
      await t.pump();
      expect(health(), contains(waiting));
      await advance(500);
      expect(health(), contains(healthy));
      expect(price(), '97.25');
      await advance(5100);
      expect(health(), contains(waiting));
      expect(key('preview34-markets-unavailable-BTCUSDT'), findsOneWidget);
      expect(text('preview34-markets-price-ETHUSDT'), '89.0');

      // An explicit refresh can restart a silent socket. An older REST
      // snapshot cannot turn an expired streamed price into a 90s quote.
      await t.tap(key('preview34-markets-refresh'));
      await t.pumpAndSettle();
      expect(requests, hasLength(4));
      expect(sockets, hasLength(3));
      expect(sockets[1].closed, isTrue);
      expect(key('preview34-markets-unavailable-BTCUSDT'), findsOneWidget);
      sockets.last.incoming.add(tick('BTCUSDT', now, close: '92.5'));
      await advance(500);
      expect(health(), contains(healthy));
      expect(price(), '92.5');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();
      expect(sockets.last.closed, isTrue);
      expect(t.takeException(), isNull);
    });
  }
}
