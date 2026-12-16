import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_markets_browse.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const _clock = 1764547300000;
const _btc = 'BTCUSDT';
const _eth = 'ETHUSDT';
const _btcTurnover = '100.000000000000000001';
const _ethTurnover = '100.000000000000000002';

Finder _key(String key) => find.byKey(Key('preview34-markets-$key'));

PreviewMarketStat _quote(String symbol, int at, {bool full = true}) {
  final btc = symbol == _btc;
  return PreviewMarketStat.decode(symbol, {
    'symbol': symbol,
    'lastPrice': '10',
    'priceChangePercent': btc ? '1.5' : '-0.5',
    'openTime': at - 86400000,
    'closeTime': at,
    'lowPrice': '9',
    'highPrice': '11',
    'openPrice': '10',
    'volume': btc ? '10.000000000000000001' : '10',
    'quoteVolume': full ? (btc ? _btcTurnover : _ethTurnover) : 'malformed',
    'count': 1,
  }, at);
}

void main() {
  for (final lang in ['ar', 'en']) {
    testWidgets(
      '$lang Markets ranks exact turnover and never ranks stale quotes',
      (t) async {
        t.view.physicalSize = const Size(240, 670);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final quotes = ValueNotifier({
          _btc: _quote(_btc, _clock),
          _eth: _quote(_eth, _clock),
        });
        final chart = <(TradeSource, String)>[];
        var refreshed = 0;
        var now = _clock;
        await t.pumpWidget(MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(lang),
          theme: preview34Theme(
              lang == 'ar' ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: quotes,
              builder: (context, current, _) => Preview34MarketsBrowse(
                quotes: current,
                refreshing: false,
                onRefresh: () => refreshed++,
                onChart: (s) => chart.add((s.source, s.code)),
                clock: () => DateTime.fromMillisecondsSinceEpoch(
                  now, isUtc: true,
                ),
              ),
            ),
          ),
        ));

        Future<void> order(String mode) async {
          await t.tap(_key('sort'));
          await t.pumpAndSettle();
          final option = _key('sort-$mode');
          await t.ensureVisible(option);
          expect(option.hitTestable(), findsOneWidget);
          await t.tap(option);
          await t.pumpAndSettle();
        }

        final list = _key('browse-scroll');
        final scrolling = find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        );
        List<Key> rankedRows() => (t.widget<ListView>(list).childrenDelegate
                as SliverChildListDelegate)
            .children
            .map((child) => child.key)
            .whereType<ValueKey<String>>()
            .where((key) => key.value.startsWith('preview34-markets-row-'))
            .toList();
        ValueKey<String> rowKey(String symbol) =>
            ValueKey('preview34-markets-row-$symbol');

        void expectFirst(String first, String second) {
          // At 240dp, the lower card need not be mounted until a real scroll.
          expect(rankedRows(), [rowKey(first), rowKey(second)]);
          expect(_key('row-$first'), findsOneWidget);
          expect(_key('details-$first').hitTestable(), findsOneWidget);
        }

        Future<void> reveal(Finder target, double delta) async {
          await t.scrollUntilVisible(
            target, delta, scrollable: scrolling, maxScrolls: 18,
          );
          await t.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
        }

        await order('changeHigh');
        expectFirst(_btc, _eth);
        await order('changeLow');
        expectFirst(_eth, _btc);
        await order('turnoverHigh');
        expectFirst(_eth, _btc);
        expect(find.text(_ethTurnover), findsOneWidget);
        expect(_key('sorted-by'), findsOneWidget);
        expect(chart, isEmpty);
        expect(refreshed, 0);

        final search = find.descendant(
          of: _key('browse'),
          matching: find.byType(TextField),
        );
        await t.enterText(search, 'BINANCE:ETHUSDT');
        await t.pumpAndSettle();
        await order('turnoverLow');
        expect(find.text('BINANCE:ETHUSDT'), findsOneWidget);
        expect(rankedRows(), [rowKey(_eth)]);
        expect(_key('row-$_btc'), findsNothing);
        await t.enterText(search, '');
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
        expectFirst(_btc, _eth);

        quotes.value = {
          _btc: quotes.value[_btc]!,
          _eth: _quote(_eth, now, full: false),
        };
        await t.pumpAndSettle();
        await order('turnoverHigh');
        expectFirst(_btc, _eth);
        expect(find.text(_ethTurnover), findsNothing);
        await reveal(_key('turnover-unavailable-$_eth'), 180);
        expect(_key('price-$_eth'), findsOneWidget);
        expect(_key('turnover-unavailable-$_eth'), findsOneWidget);

        now += 90001;
        quotes.value = {
          _btc: quotes.value[_btc]!,
          _eth: _quote(_eth, now),
        };
        await t.pumpAndSettle();
        await order('turnoverLow');
        expectFirst(_eth, _btc);
        expect(find.text(_btcTurnover), findsNothing);
        await reveal(_key('unavailable-$_btc'), 180);
        final action = _key('chart-$_eth');
        await reveal(action, -180);
        expect(action.hitTestable(), findsOneWidget);
        await t.tap(action);
        expect(chart, [(TradeSource.binance, _eth)]);
        await t.tap(_key('refresh'));
        expect(refreshed, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        quotes.dispose();
      },
    );
  }
}
