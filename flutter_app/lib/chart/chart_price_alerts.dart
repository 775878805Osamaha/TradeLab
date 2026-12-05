import 'package:flutter/foundation.dart';
import '../data/market_api.dart';

enum ChartAlertDirection { above, below }

class ChartPriceAlert {
  ChartPriceAlert({required this.id, required this.scope, required this.target,
    required this.direction, required this.lastTimestamp, required this.lastClose});
  final int id;
  final String scope;
  final double target;
  final ChartAlertDirection direction;
  int lastTimestamp;
  double lastClose;
  int? triggeredAt;
  double? triggeredPrice;
  bool get active => triggeredAt == null;
}

/// One-shot closed-candle crossing alerts. This engine never places trades.
/// Arming uses the most recent verified close, and only later closes can
/// trigger. History prepends and Replay data cannot trigger an alert.
class ChartAlertBook extends ChangeNotifier {
  final List<ChartPriceAlert> _items = [];
  int _nextId = 0;
  List<ChartPriceAlert> get items => List.unmodifiable(_items);
  List<ChartPriceAlert> forScope(String scope) =>
      _items.where((a) => a.scope == scope).toList(growable: false);
  bool hasActive(String scope) => _items.any((a) => a.scope == scope && a.active);

  bool arm(String scope, double target, ChartAlertDirection direction, MarketBar baseline) {
    if (scope.isEmpty || !target.isFinite || target <= 0 ||
        !baseline.candle.close.isFinite || baseline.candle.close <= 0 ||
        baseline.timestamp <= 0 || _items.length >= 100) return false;
    _items.add(ChartPriceAlert(id: ++_nextId, scope: scope, target: target,
      direction: direction, lastTimestamp: baseline.timestamp,
      lastClose: baseline.candle.close));
    notifyListeners();
    return true;
  }

  void remove(int id) {
    _items.removeWhere((a) => a.id == id);
    notifyListeners();
  }

  List<ChartPriceAlert> observe(String scope, List<MarketBar> verified) {
    final fired = <ChartPriceAlert>[];
    var changed = false;
    for (final alert in _items.where((a) => a.scope == scope && a.active)) {
      for (final bar in verified) {
        final close = bar.candle.close;
        if (bar.timestamp <= alert.lastTimestamp || !close.isFinite || close <= 0) continue;
        final crossed = alert.direction == ChartAlertDirection.above
          ? alert.lastClose < alert.target && close >= alert.target
          : alert.lastClose > alert.target && close <= alert.target;
        alert.lastTimestamp = bar.timestamp;
        alert.lastClose = close;
        changed = true;
        if (crossed) {
          alert.triggeredAt = bar.timestamp;
          alert.triggeredPrice = close;
          fired.add(alert);
          break;
        }
      }
    }
    if (changed) notifyListeners();
    return fired;
  }
}
