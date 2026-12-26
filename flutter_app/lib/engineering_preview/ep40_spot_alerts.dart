import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chart/chart_price_alerts.dart';
import '../data/market_api.dart';
import '../data/secure_record_queue.dart';
import '../data/tradelab_data.dart';
import 'preview34_closed_candles.dart';
import 'preview_fixture.dart';

/// Reuse the closed-bar crossing engine, keeping its Preview record separate
/// from other hosts and refusing to overwrite a concurrent editor's copy.
ChartAlertBook ep40SpotAlertBook() {
  const key = 'tradelab-preview-spot-close-alerts-v1';
  const storage = FlutterSecureStorage();
  String? seen;
  return ChartAlertBook(
    read: () => SecureRecordQueue.run(key, () async {
      final raw = await storage.read(key: key);
      if (raw != null && raw.length > 65536) {
        throw const FormatException('Oversized alert record');
      }
      seen = raw;
      return raw;
    }),
    write: (value) async {
      await SecureRecordQueue.replace(storage, key, seen, value, () => true);
      seen = value;
    },
  );
}

final class Ep40SpotCloses {
  const Ep40SpotCloses._(this.scope, this.bars);
  final String scope;
  // Use the confirmed UTC close for alert timestamps, not the kline open.
  final List<MarketBar> bars;

  static Ep40SpotCloses? read(TradeSymbol symbol, String interval,
      PreviewFixture? fixture, int now) {
    final minutes = preview34Timeframes[interval];
    if (!symbol.admittedPublicSpotFeed || minutes == null || fixture == null ||
        fixture.symbol != 'BINANCE:${symbol.code}' ||
        fixture.timeframe != (interval == '1D' ? '1D' : '$minutes') ||
        fixture.script != null || fixture.feeds.isNotEmpty ||
        fixture.candles.isEmpty || fixture.candles.length > preview34ClosedCandleLimit) {
      return null;
    }
    final step = minutes * 60000;
    if (fixture.candles.last.closeUtcMs != (now ~/ step) * step) return null;
    final closes = <MarketBar>[];
    for (final row in fixture.candles) {
      if (!row.confirmed || row.openUtcMs <= 0 ||
          row.closeUtcMs - row.openUtcMs != step ||
          closes.isNotEmpty && row.openUtcMs != closes.last.timestamp ||
          row.candle.low <= 0) {
        return null;
      }
      try {
        row.toPineBar(); // Reject missing volume and malformed OHLC.
      } on FormatException {
        return null;
      }
      closes.add(MarketBar(row.closeUtcMs, row.candle));
    }
    return Ep40SpotCloses._('${fixture.symbol}:$interval', List.unmodifiable(closes));
  }

  ({int paused, List<ChartPriceAlert> fired}) observe(ChartAlertBook book) {
    var paused = 0;
    final prices = {for (final row in bars) row.timestamp: row.candle.close};
    for (final alert in book.forScope(scope)) {
      if (!alert.active || alert.lastTimestamp > bars.last.timestamp) continue;
      // A missing or revised checkpoint cannot prove a crossing. Require a
      // fresh explicit re-arm instead of bridging the two disconnected ends.
      if (prices[alert.lastTimestamp] != alert.lastClose &&
          book.pause(alert.id, scope)) {
        paused++;
      }
    }
    return (paused: paused, fired: book.observe(scope, bars));
  }
}
