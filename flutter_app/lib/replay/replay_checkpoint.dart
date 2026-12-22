import 'dart:convert';

import '../data/market_api.dart';
import 'replay_playback_speed.dart';

/// A small local checkpoint, not a trade ledger. Resolve it only against
/// freshly loaded broker-verified bars, never by the old list index.
class ReplayCheckpoint {
  ReplayCheckpoint.capture(this.scope, MarketBar bar, this.speed)
      : timestamp = bar.timestamp,
        _prices = [bar.candle.open, bar.candle.high, bar.candle.low, bar.candle.close];

  const ReplayCheckpoint._(this.scope, this.timestamp, this._prices, this.speed);

  final String scope;
  final int timestamp;
  final List<num> _prices;
  final ReplayPlaybackSpeed speed;

  String encode() => jsonEncode({
    'v': 1, 'scope': scope, 'timestamp': timestamp,
    'ohlc': _prices, 'speed': speed.name,
  });

  static ReplayCheckpoint? tryRead(String? value) {
    if (value == null || value.length > 2048) return null;
    try {
      final map = jsonDecode(value);
      if (map is! Map<String, dynamic> || map.length != 5 || map['v'] is! int || map['v'] != 1) return null;
      final scope = map['scope'];
      final timestamp = map['timestamp'];
      final prices = map['ohlc'];
      if (scope is! String || scope.isEmpty || timestamp is! int ||
          timestamp <= 0 || prices is! List || prices.length != 4 ||
          prices.any((p) => p is! num || !p.isFinite)) return null;
      final speed = ReplayPlaybackSpeed.values.byName(map['speed'] as String);
      return ReplayCheckpoint._(scope, timestamp, prices.cast<num>(), speed);
    } catch (_) {
      return null;
    }
  }

  int? cutoffIn(String currentScope, List<MarketBar> bars) {
    if (scope != currentScope) return null;
    var lower = 0, upper = bars.length;
    while (lower < upper) {
      final middle = (lower + upper) ~/ 2;
      if (bars[middle].timestamp < timestamp) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    // A resume point must leave at least one verified, unrevealed bar.
    if (lower + 1 >= bars.length || bars[lower].timestamp != timestamp) return null;
    final c = bars[lower].candle;
    if (c.open != _prices[0] || c.high != _prices[1] ||
        c.low != _prices[2] || c.close != _prices[3]) return null;
    return lower + 1;
  }
}
