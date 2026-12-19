import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_wire.dart';

void main() {
  const btc = TradeSymbol(
      'BTCUSDT', 'BTCUSDT', InstrumentKind.crypto, TradeSource.binance,
      spotCatalogAdmitted: true);
  const sol = TradeSymbol(
      'SOLUSDT', 'SOLUSDT', InstrumentKind.crypto, TradeSource.binance,
      spotCatalogAdmitted: true);
  test(
      'opt-in: platform TLS socket receives two qualified Binance Spot tickers',
      () async {
    final plan = Preview34TickerPlan([btc, sol]);
    final closed = Completer<void>();
    final socket = await openPreviewTickerSocket(plan, closed.future);
    final wire = Preview34TickerWire(plan);
    final symbols = <String>{};
    try {
      await socket.messages.firstWhere((raw) {
        final quote = wire.decode(raw, DateTime.now().millisecondsSinceEpoch);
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
  }, skip: !const bool.fromEnvironment('TRADELAB_PUBLIC_TICKER_WITNESS'));
}
