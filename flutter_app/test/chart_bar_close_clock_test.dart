import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_bar_close_clock.dart';
import 'package:tradelab_flutter/chart/chart_scale_settings.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';

void main() {
  final base = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;

  test('countdown rejects stale, misaligned and unverified intervals', () {
    ChartBarCloseWindow? window(int open, int receipt, [String frame = '1m']) =>
        ChartBarCloseWindow.binance(
          timeframe: frame,
          lastClosedOpenMs: open,
          verifiedMs: receipt,
        );
    final minute = window(base, base + 60000)!;
    expect(minute.labelAt(base + 59999), isNull);
    expect(minute.labelAt(base + 60000), '01:00');
    expect(minute.labelAt(base + 119999), '00:01');
    expect(minute.labelAt(base + 120000), isNull);
    expect(window(base + 1, base + 60000), isNull);
    expect(window(base, base + 120000), isNull);
    expect(window(base, base + 60000, 'range'), isNull);

    final hour = window(base, base + 3600000, '1h')!;
    expect(hour.labelAt(base + 3600000), '01:00:00');
    expect(hour.labelAt(base + 3670000), isNull, reason: 'No fresh receipt');

    final february = DateTime.utc(2024, 2).millisecondsSinceEpoch;
    final march = DateTime.utc(2024, 3).millisecondsSinceEpoch;
    final april = DateTime.utc(2024, 4).millisecondsSinceEpoch;
    expect(window(february, march, '1M')!.endMs, april);
    expect(window(february, march, '1M')!.labelAt(march), '31d 00h');
  });

  for (final enabled in [true, false]) {
    testWidgets(
        'verified Binance countdown obeys Replay and preference ($enabled)',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'tradelab-chart-scale-settings-v1':
            ChartScaleSettings(countdown: enabled).encode(),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      var now = base + 30 * 60000 + 20000;
      var requests = 0;
      final market = MarketController(
        clock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        api: MarketApi(client: MockClient((request) async {
          if (request.url.path != '/api/v3/klines') {
            return http.Response('[]', 200);
          }
          requests++;
          return http.Response(
              jsonEncode([
                for (var i = 0; i < 30; i++)
                  [
                    base + i * 60000,
                    '100',
                    '102',
                    '99',
                    '101',
                    '1',
                    base + (i + 1) * 60000 - 1
                  ],
              ]),
              200);
        })),
      );
      addTearDown(market.dispose);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(TradeLabApp(controller: market));
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('chart-gesture-area'));
      dynamic painter() => tester
          .widget<CustomPaint>(find
              .descendant(of: chart, matching: find.byType(CustomPaint))
              .first)
          .painter;
      ChartBarCloseClock? clock() =>
          painter().barCloseClock as ChartBarCloseClock?;
      expect(clock(), isNull, reason: 'No verified cTrader feed');
      await tester.tap(find.byKey(const Key('symbol-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('chart-symbol-search')), 'BTC');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
      await tester.pumpAndSettle();
      expect(clock()?.label, enabled ? '00:40' : null);
      expect(painter().candles.length, 30);
      final requestCount = requests;
      now += 1000;
      await tester.pump(const Duration(seconds: 1));
      expect(clock()?.label, enabled ? '00:39' : null);
      final replay = find.byKey(const Key('chart-header-replay'));
      await tester.tap(replay);
      await tester.pumpAndSettle();
      expect(clock(), isNull);
      expect(painter().candles.length, 15);
      await tester.tap(replay);
      await tester.pumpAndSettle();
      expect(clock()?.label, enabled ? '00:39' : null);
      now = base + 31 * 60000;
      await tester.pump(const Duration(seconds: 1));
      expect(clock()?.label, isNull,
          reason: 'No confirmation of a newer close');
      expect(painter().candles.length, 30);
      expect(requests, requestCount);
      expect(tester.takeException(), isNull);
    });
  }
}
