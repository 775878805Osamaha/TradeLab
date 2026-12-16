import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_interval_memory.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

class _Memory extends Preview34ChartIntervalStore {
  String? raw;
  Completer<String?>? held;
  int reads = 0, writes = 0;
  @override
  Future<String?> read() async {
    reads++;
    final one = held;
    held = null;
    return one == null ? raw : one.future;
  }
  @override
  Future<void> remember(String symbol, String frame, bool Function() owns) async {
    if (!owns()) return;
    raw = Preview34ChartIntervalMemory.updated(raw, symbol, frame);
    writes++;
  }
}

void main() {
  test('bounded per-symbol Spot map never accepts unsupported frames or broker keys', () {
    String? raw;
    for (var i = 0; i < 18; i++) {
      raw = Preview34ChartIntervalMemory.updated(raw, 'COIN${i}USDT', '15m');
    }
    final found = Preview34ChartIntervalMemory.decode(raw);
    expect(found, hasLength(16));
    expect(found['COIN0USDT'], isNull);
    expect(found['COIN17USDT'], '15m');
    expect(() => Preview34ChartIntervalMemory.updated(raw, 'CTRADER:XAUUSD','1m'),
      throwsFormatException);
    expect(() => Preview34ChartIntervalMemory.updated(raw, 'BTCUSDT','10m'),
      throwsFormatException);
    expect(() => Preview34ChartIntervalMemory.decode('z' * 1025), throwsFormatException);
  });

  for (final ar in [false, true]) {
    testWidgets('confirmed explicit frame survives recreation, Replay never writes ar=$ar',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(330, 760);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final market = ValueNotifier<TradeSymbol?>(null);
      final active = ValueNotifier(true);
      addTearDown(market.dispose);
      addTearDown(active.dispose);
      final store = _Memory();
      final calls = <(String, String)>[];
      var failNext = false;
      var unconfirmedNext = false;
      Future<void> mount() async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await t.pumpWidget(MaterialApp(
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, visible, child) => Preview34ChartScreen(
              active: visible, symbols: market, intervalMemoryStore: store,
              onImmersive: (_) {}, onAccount: () => fail('No account'),
              loadMarket: (symbol, frame) async {
                calls.add((symbol.code, frame));
                if (failNext) {
                  failNext = false;
                  throw const FormatException('Unadmitted fixture');
                }
                final confirmed = !unconfirmedNext;
                unconfirmedNext = false;
                final minutes = preview34Timeframes[frame]!;
                final width = minutes * 60000;
                return PreviewFixture('Synthetic admission witness', 'BINANCE:${symbol.code}',
                  frame == '1D' ? frame : '$minutes', [
                    for (var i = 0; i < 5; i++)
                      PineChartCandle(const TradeCandle(100, 105, 99, 104, sourceVolume: 1),
                        i * width, (i + 1) * width, confirmed: confirmed)
                  ], const [], null);
              },
            ),
          )),
        ));
        await t.pumpAndSettle();
      }

      Finder key(String id) => find.byKey(Key(id));
      Future<void> choose(String frame) async {
        await t.tap(key('preview34-interval'));
        await t.pumpAndSettle();
        final choice = key('preview34-interval-option-$frame');
        await t.ensureVisible(choice);
        await t.tap(choice);
        await t.pumpAndSettle();
      }

      await mount();
      expect(calls, [('BTCUSDT','5m')]);
      expect(store.writes, 0);
      await choose('15m');
      expect(calls.last, ('BTCUSDT','15m'));
      expect(Preview34ChartIntervalMemory.decode(store.raw), {'BTCUSDT':'15m'});
      expect(store.writes, 1);

      await mount();
      expect(calls.last, ('BTCUSDT','15m'));
      expect(store.writes, 1);
      await t.tap(key('preview34-replay'));
      await t.pumpAndSettle();
      expect(key('preview34-replay-price-only'), findsOneWidget);
      await choose('30m'); // running replay can exit, not rewrite raw preferences.
      expect(calls.last, ('BTCUSDT','30m'));
      expect(store.writes, 1);

      failNext = true;
      await choose('1h');
      expect(store.writes, 1);
      await mount();
      expect(calls.last, ('BTCUSDT','15m'));
      unconfirmedNext = true;
      await choose('1h');
      expect(calls.last, ('BTCUSDT','1h'));
      expect(store.writes, 1);

      final eth = tradeSymbols.firstWhere((symbol) => symbol.code == 'ETHUSDT');
      final btc = tradeSymbols.firstWhere((symbol) => symbol.code == 'BTCUSDT');
      market.value = eth;
      await t.pumpAndSettle();
      expect(calls.last, ('ETHUSDT','5m'));
      await choose('1h');
      expect(store.writes, 2);
      expect(Preview34ChartIntervalMemory.decode(store.raw),
        {'BTCUSDT':'15m', 'ETHUSDT':'1h'});
      market.value = btc;
      await t.pumpAndSettle();
      expect(calls.last, ('BTCUSDT','15m'));

      final stale = Completer<String?>();
      store.held = stale;
      market.value = eth;
      await t.pump();
      market.value = btc;
      await t.pumpAndSettle();
      final before = calls.length;
      stale.complete(store.raw);
      await t.pumpAndSettle();
      expect(calls, hasLength(before));
      expect(calls.last, ('BTCUSDT','15m'));
      expect(store.writes, 2);
      expect(t.takeException(), isNull);
    });
  }
}
