import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_wire.dart';

// The opt-in Linux runner may have an operator-configured HTTPS proxy.
// Honor it without changing production transport or TLS verification.
class _EnvironmentProxy extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = HttpClient.findProxyFromEnvironment;
}

Future<void> _publicNetwork(Future<void> Function() body) =>
    HttpOverrides.runZoned(body,
        createHttpClient: _EnvironmentProxy().createHttpClient);

void main() {
  const btc = TradeSymbol(
      'BTCUSDT', 'BTCUSDT', InstrumentKind.crypto, TradeSource.binance,
      spotCatalogAdmitted: true);
  const sol = TradeSymbol(
      'SOLUSDT', 'SOLUSDT', InstrumentKind.crypto, TradeSource.binance,
      spotCatalogAdmitted: true);
  test(
      'opt-in: platform TLS socket receives two qualified Binance Spot tickers',
      () => _publicNetwork(() async {
            final plan = Preview34TickerPlan([btc, sol]);
            final closed = Completer<void>();
            final socket = await openPreviewTickerSocket(plan, closed.future);
            final wire = Preview34TickerWire(plan);
            final symbols = <String>{};
            try {
              await socket.messages.firstWhere((raw) {
                final quote =
                    wire.decode(raw, DateTime.now().millisecondsSinceEpoch);
                if (quote != null) symbols.add(quote.symbol);
                return symbols.length == 2;
              }).timeout(const Duration(seconds: 8));
              expect(symbols, {'BTCUSDT', 'SOLUSDT'});
            } finally {
              closed.complete();
              await socket
                  .close()
                  .timeout(const Duration(seconds: 2), onTimeout: () {});
            }
          }),
      skip: !const bool.fromEnvironment('TRADELAB_PUBLIC_TICKER_WITNESS'));
  test(
      'opt-in: official catalog, REST and ticker publish the same admitted pair',
      () => _publicNetwork(() async {
            final catalog = PreviewSpotCatalog();
            final rest = PreviewSpotStats();
            final cancelled = Completer<void>();
            PreviewTickerSocket? socket;
            try {
              final selected = await catalog.loadExact('SOLUSDT');
              expect(selected, isNotNull);
              final admitted = selected!;
              expect(admitted.admittedPublicSpotFeed, isTrue);
              final snapshot =
                  (await rest.loadVisible([admitted])).values.single;
              expect(snapshot.symbol, admitted.code);
              expect(snapshot.book, isNotNull);
              expect(snapshot.rollingWindow, isNotNull);
              expect(snapshot.freshAt(DateTime.now().millisecondsSinceEpoch),
                  isTrue);

              final plan = Preview34TickerPlan([admitted]);
              socket = await openPreviewTickerSocket(plan, cancelled.future);
              final wire = Preview34TickerWire(plan);
              final stat = await socket.messages
                  .map((packet) => wire.decode(
                      packet, DateTime.now().millisecondsSinceEpoch))
                  .firstWhere((quote) => quote != null && quote.book != null)
                  .timeout(const Duration(seconds: 8));
              expect(stat!.symbol, snapshot.symbol);
              expect(stat.rollingWindow, isNotNull);
              expect(stat.last, greaterThan(0));
              expect(stat.book!.bid, isNotEmpty);
              expect(stat.book!.ask, isNotEmpty);
              print('Binance Spot public witness: '
                  'symbol=${admitted.code} REST_at_ms=${snapshot.closeTime} '
                  'WSS_at_ms=${stat.closeTime} price=${stat.rollingWindow!.last} '
                  'bid=${stat.book!.bid} ask=${stat.book!.ask} spread=${stat.book!.spread} '
                  'base_volume=${stat.rollingWindow!.baseVolume} '
                  'quote_volume=${stat.rollingWindow!.quoteVolume} change_24h=${stat.changePercent}');
            } finally {
              cancelled.complete();
              catalog.close();
              rest.close();
              await socket
                  ?.close()
                  .timeout(const Duration(seconds: 2), onTimeout: () {});
            }
          }),
      skip: !const bool.fromEnvironment('TRADELAB_PUBLIC_TICKER_WITNESS'),
      timeout: const Timeout(Duration(seconds: 50)));
}
