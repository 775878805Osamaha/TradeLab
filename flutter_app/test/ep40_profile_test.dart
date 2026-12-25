import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/binance_trade_footprint.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_binance_footprint.dart';

FootprintVolumeProfile _profile(List<int> dense, {int pitch=1, BigInt? size}) {
  final levels = <FootprintLevel>[];
  final scale = size ?? BigInt.one;
  for (var i = dense.length - 1; i >= 0; i--) {
    if (dense[i] == 0) continue;
    levels.add((priceFloor: (i+1)*pitch, priceCeiling: (i+2)*pitch-1,
        buy: BigInt.from(dense[i])*scale, sell: BigInt.zero, buyTrades: 1, sellTrades: 0));
  }
  return (startUtcMs: 0, endUtcMs: 1000, trades: levels.length,
      buy: levels.fold<BigInt>(BigInt.zero, (sum, r) => sum+r.buy),
      sell: BigInt.zero, levels: levels,
      pointOfControl: levels.reduce((a,b) => a.buy > b.buy ? a : b));
}

// Independent dense-grid walk, including empty price rows. No rows are
// materialized in the production algorithm for a large price discontinuity.
(int,int,int) _oracle(List<int> raw, int pct) {
  final center = raw.indexOf(raw.reduce(max));
  final threshold = raw.reduce((a,b)=>a+b) * pct;
  var low=center, high=center, included=raw[center];
  var bottom=center, top=center;
  while (100*included < threshold) {
    final l = low == 0 ? -1 : raw[low-1];
    final h = high == raw.length-1 ? -1 : raw[high+1];
    final higher = h > l || h == l && high-center <= center-low;
    final value = higher ? h : l;
    if (value < 0 || (included+value)*100 > threshold) break;
    if (higher) {
      high++;
      if (value > 0) top = high;
    } else {
      low--;
      if (value > 0) bottom = low;
    }
    included += value;
  }
  return (bottom+1,top+1,included);
}

void main() {
  test('sparse volume walk matches 1200 independent dense grid cases', () {
    final random = Random(41);
    final scale = BigInt.parse('99999999999999999999999999999999999999999');
    for (var trial = 0; trial < 200; trial++) {
      final values = List.generate(30, (_) => max(0, random.nextInt(7)-3));
      values[16] = 4;
      final p = _profile(values, size: scale);
      for (final pct in [1,50,68,70,90,100]) {
        final (low, high, units) = _oracle(values, pct);
        final area = footprintValueArea(p, bandWidth: 1, percent: pct);
        expect((area.low,area.high,area.included),(low,high,BigInt.from(units)*scale),
            reason: 'trial $trial at $pct');
      }
    }
  });

  test('POC is mandatory, volume overshoot stops expansion, tied sides prefer upper price', () {
    final p = _profile([3,4,3], pitch: 10);
    final a = footprintValueArea(p, bandWidth: 10);
    expect((a.low, a.high, a.included), (20,39,BigInt.from(7)));
    final below = footprintValueArea(p, bandWidth: 10, percent: 69);
    expect((below.low,below.high), (20,29));
    final minimum = footprintValueArea(p, bandWidth: 10, percent: 10);
    expect(minimum.included, BigInt.from(4));
    expect(() => footprintValueArea(p, bandWidth: 11), throwsFormatException);
    expect(() => footprintValueArea(p, bandWidth: 10, percent: 101), throwsRangeError);
  });

  for (final lang in ['en','ar']) {
    testWidgets('fixed profile shows attainable share and reselects target $lang', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400,800));
      addTearDown(()=>tester.binding.setSurfaceSize(null));
      const base=1700000000000;
      final trades = [
        for (final (i,ms,price,qty,sell) in [
          (0,0,'100.01','99',false), (1,1000,'100.01','2',false),
          (2,1100,'100.41','3',true), (3,2000,'100.01','4',false),
          (4,2100,'100.41','5',true), (5,3000,'100.01','999',false),
        ]) {'id': 1000+i, 'time': base+ms, 'price': price, 'qty': qty, 'isBuyerMaker': sell},
      ];
      final data = BinanceTradeRange.admit(symbol: 'BTCUSDT', exchangeInfo: const {
        'symbols': [{'symbol': 'BTCUSDT', 'status': 'TRADING', 'isSpotTradingAllowed': true,
          'filters': [{'filterType': 'PRICE_FILTER', 'tickSize': '0.01000000'}]}],
      }, individualTrades: trades, cutoffUtcMs: base+100000);
      await tester.pumpWidget(MaterialApp(locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Preview34BinanceFootprint(snapshot: data)));
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        final target=find.byKey(Key(key));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tap('footprint-profile-start');
      await tap('preview34-binance-footprint-interval-0');
      await tap('footprint-profile-open');
      final edges = find.byKey(const Key('footprint-area-edges'));
      final prior = tester.widget<Text>(edges).data;
      expect(find.textContaining('57.14%'), findsOneWidget);
      await tap('footprint-area-target');
      await tester.tap(find.text('100%').last);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(edges).data, isNot(prior));
      expect(find.textContaining('100.00%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
