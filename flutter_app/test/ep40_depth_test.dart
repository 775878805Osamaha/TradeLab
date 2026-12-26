import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_depth.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';

const _btc = TradeSymbol('BTCUSDT', 'BTC', InstrumentKind.crypto, TradeSource.binance);
const _broker = TradeSymbol('BTCUSDT', 'BTC', InstrumentKind.crypto, TradeSource.ctrader);
const _eth = TradeSymbol('ETHUSDT', 'ETH', InstrumentKind.crypto, TradeSource.binance);
final _samples = (jsonDecode(File('test/fixtures/spot_depth_btcusdt.json')
    .readAsStringSync())['snapshots'] as List).cast<Map<String, dynamic>>();

String _frame(Map<String, dynamic> data, {String symbol = 'btcusdt'}) =>
    jsonEncode({'stream': '$symbol@depth20', 'data': data});

class _DepthSocket implements PreviewTickerSocket {
  final events = StreamController<Object?>.broadcast();
  @override
  Stream<Object?> get messages => events.stream;
  @override
  Future<void> close() => events.close();
}

Finder _field(String name) => find.byKey(Key('depth-$name'));
String _value(WidgetTester tester, String name) =>
    tester.widget<Text>(_field(name)).data!;

Future<void> _emit(WidgetTester tester, _DepthSocket socket, String frame) async {
  socket.events.add(frame);
  await tester.idle();
  await tester.pump();
}

Widget _route(String locale, PreviewTickerOpener open,
    {ValueNotifier<TradeSymbol>? market}) {
  Widget depth(TradeSymbol symbol) =>
      Preview34SpotDepth(symbol: symbol, current: () => true, open: open);
  return MaterialApp(
    locale: Locale(locale),
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: market == null
        ? depth(_btc)
        : ValueListenableBuilder<TradeSymbol>(
            valueListenable: market,
            builder: (_, symbol, __) => depth(symbol),
          ),
  );
}

void main() {
  for (final code in ['ar', 'en']) {
    testWidgets('$code best prices and visible sizes expire with the heatmap',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 620);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final sockets = <_DepthSocket>[];
      final ar = code == 'ar';
      await t.pumpWidget(_route(code, (plan, _) async {
        expect(plan.depthOnly, isTrue);
        final socket = _DepthSocket();
        sockets.add(socket);
        return socket;
      }));
      await t.pump();
      await _emit(t, sockets.single, _frame(_samples.first));
      expect(_value(t, 'best-bid'), ar ? 'أفضل طلب 45189.28' : 'Best bid 45189.28');
      expect(_value(t, 'best-ask'), ar ? 'أفضل عرض 45189.29' : 'Best ask 45189.29');
      expect(_value(t, 'size-bid'), ar ? 'كمية الطلب الظاهرة 2.77794' : 'Visible bid size 2.77794');
      expect(_value(t, 'size-ask'), ar ? 'كمية العرض الظاهرة 0.27949' : 'Visible ask size 0.27949');
      await t.tap(_field('cumulative'));
      await t.pump();
      expect(_value(t, 'best-bid'), endsWith('45189.28'));
      expect(_value(t, 'size-bid'), endsWith('2.77794'));
      await _emit(t, sockets.single, _frame(_samples.last));
      expect(_value(t, 'samples'), contains(' 2 '));
      expect(_value(t, 'best-bid'), endsWith('45190.07'));
      expect(_value(t, 'best-ask'), endsWith('45190.08'));
      expect(_value(t, 'size-bid'), endsWith('16.89196'));
      expect(_value(t, 'size-ask'), endsWith('0.02995'));
      await t.pump(const Duration(milliseconds: ObservedSpotDepth.maxSilence));
      expect(sockets.single.events.isClosed, isTrue);
      for (final key in ['best-bid', 'best-ask', 'size-bid', 'size-ask', 'samples', 'received']) {
        expect(_field(key), findsNothing);
      }
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(sockets, hasLength(2));
      await _emit(t, sockets.last, _frame(_samples.last));
      expect(_field('best-ask'), findsNothing);
      // Simulated next sequence only. No third live sample is implied.
      await _emit(t, sockets.last, _frame({..._samples.last, 'lastUpdateId': 105799988802}));
      expect(_value(t, 'samples'), contains(' 1 '));
      expect(_value(t, 'best-ask'), endsWith('45190.08'));
      await t.pumpWidget(const SizedBox.shrink());
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('same code on a different venue retires history before rebinding',
      (t) async {
    final market = ValueNotifier(_btc);
    addTearDown(market.dispose);
    final opened = <String>[];
    final sockets = <_DepthSocket>[];
    await t.pumpWidget(_route('en', (plan, _) async {
      opened.add(plan.symbols.keys.single);
      sockets.add(_DepthSocket());
      return sockets.last;
    }, market: market));
    await t.pump();
    await _emit(t, sockets.single, _frame(_samples.first));
    expect(_field('best-bid'), findsOneWidget);
    market.value = _broker;
    await t.pump();
    expect(sockets.single.events.isClosed, isTrue);
    expect(_field('best-bid'), findsNothing);
    expect(_field('samples'), findsNothing);
    expect(find.text('Chart context expired'), findsOneWidget);
    await t.pump(const Duration(seconds: 15));
    expect(opened, ['BTCUSDT']);
    market.value = _btc;
    await t.pump();
    await t.pump();
    await _emit(t, sockets.last, _frame(_samples.first));
    expect(_field('best-bid'), findsNothing);
    await _emit(t, sockets.last, _frame(_samples.last));
    expect(_value(t, 'samples'), contains(' 1 '));
    market.value = _eth;
    await t.pump();
    await t.pump();
    expect(sockets[1].events.isClosed, isTrue);
    expect(_field('best-ask'), findsNothing);
    expect(opened, ['BTCUSDT', 'BTCUSDT', 'ETHUSDT']);
    await _emit(t, sockets.last, _frame({
      'lastUpdateId': 1,
      'bids': [['100', '3']],
      'asks': [['101', '4']],
    }, symbol: 'ethusdt'));
    expect(_value(t, 'samples'), contains(' 1 '));
    expect(_value(t, 'best-ask'), 'Best ask 101');
    expect(_value(t, 'size-ask'), 'Visible ask size 4');
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });

  testWidgets('visible count tracks the last 24 distinct complete snapshots', (t) async {
    final socket = _DepthSocket();
    await t.pumpWidget(_route('en', (plan, _) async => socket));
    await t.pump();
    String event(int id, int price) => _frame({
      'lastUpdateId': id,
      'bids': [['$price', '1']],
      'asks': [['${price + 1}', '2']],
    });
    for (var i = 1; i <= 26; i++) {
      socket.events.add(event(i, 100 + i));
    }
    await _emit(t, socket, event(26, 126));
    expect(_value(t, 'samples'), contains(' 24 '));
    expect(_value(t, 'best-bid'), 'Best bid 126');
    expect(_value(t, 'best-ask'), 'Best ask 127');
    expect(_value(t, 'size-bid'), 'Visible bid size 1');
    expect(_value(t, 'size-ask'), 'Visible ask size 2');
    await _emit(t, socket, event(26, 127));
    expect(socket.events.isClosed, isTrue);
    expect(_field('samples'), findsNothing);
    expect(_field('best-bid'), findsNothing);
    expect(_field('best-ask'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching markets cannot bypass a provider refusal', (t) async {
    final market = ValueNotifier(_btc);
    addTearDown(market.dispose);
    var calls = 0;
    await t.pumpWidget(_route('en', (plan, _) async {
      calls++;
      throw const PreviewSpotFailure(PreviewSpotFailureKind.rateLimit);
    }, market: market));
    await t.pump();
    market.value = _eth;
    await t.pump();
    await t.pump(const Duration(seconds: 20));
    expect(calls, 1);
    expect(_field('retry'), findsOneWidget);
    expect(_field('best-bid'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
