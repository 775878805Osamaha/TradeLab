import 'dart:convert';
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
  bool paused = false;
  bool get active => triggeredAt == null && !paused;
  bool get triggered => triggeredAt != null;
}

/// One-shot closed-candle crossing alerts. This engine never places trades.
/// Arming uses the most recent verified close, and only later closes can
/// trigger. History prepends and Replay data cannot trigger an alert.
class ChartAlertBook extends ChangeNotifier {
  ChartAlertBook({Future<String?> Function()? read,
      Future<void> Function(String)? write})
      : _read = read, _write = write, _ready = read == null;
  final Future<String?> Function()? _read;
  final Future<void> Function(String)? _write;
  Future<void> _tail = Future.value();
  bool _ready, _disposed = false, _loading = false;
  bool _storageAvailable = true;
  bool get ready => _ready;
  bool get storageAvailable => _storageAvailable;
  Future<void> get pendingWrites => _tail;
  final List<ChartPriceAlert> _items = [];

  Future<void> restore() async {
    if (_ready || _loading || _disposed) return;
    _loading = true;
    try {
      final raw = await _read!();
      if (_disposed) return;
      if (raw != null) {
        final restored = _decode(raw);
        _items.addAll(restored);
        for (final item in restored) {
          if (item.id > _nextId) _nextId = item.id;
        }
      }
    } catch (_) {
      // Preserve unreadable storage; do not overwrite it with an empty book.
      _storageAvailable = false;
    } finally {
      _loading = false;
      if (!_disposed) {
        _ready = true;
        notifyListeners();
      }
    }
  }

  String _encode() => jsonEncode({
    'version': 1,
    'alerts': [for (final a in _items) {
      'id': a.id, 'scope': a.scope, 'target': a.target,
      'direction': a.direction.name, 'timestamp': a.lastTimestamp,
      'close': a.lastClose, 'paused': a.paused,
      'triggeredAt': a.triggeredAt, 'triggeredPrice': a.triggeredPrice,
    }],
  });

  static List<ChartPriceAlert> _decode(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['version'] != 1 || decoded['alerts'] is! List) {
      throw const FormatException('Invalid alert store');
    }
    final result = <ChartPriceAlert>[];
    final seen = <int>{};
    for (final row in decoded['alerts'] as List) {
      if (row is! Map || result.length >= 100) continue;
      final id = row['id'], scope = row['scope'], target = row['target'];
      final direction = row['direction'], time = row['timestamp'], close = row['close'];
      if (id is! int || id < 1 || seen.contains(id) ||
          scope is! String || scope.isEmpty ||
          target is! num || !target.isFinite || target <= 0 ||
          time is! int || time <= 0 || close is! num || !close.isFinite || close <= 0 ||
          (direction != 'above' && direction != 'below')) continue;
      final fired = row['triggeredAt'], price = row['triggeredPrice'];
      if ((fired == null) != (price == null)) continue;
      if (fired != null && (fired is! int || fired <= 0 || fired != time ||
          price is! num || !price.isFinite || price <= 0)) continue;
      final a = ChartPriceAlert(id: id, scope: scope, target: target.toDouble(),
        direction: direction == 'above' ? ChartAlertDirection.above : ChartAlertDirection.below,
        lastTimestamp: time, lastClose: close.toDouble());
      a.paused = row['paused'] == true && fired == null;
      a.triggeredAt = fired as int?;
      a.triggeredPrice = (price as num?)?.toDouble();
      seen.add(id);
      result.add(a);
    }
    return result;
  }

  void _changed() {
    if (_disposed) return;
    final write = _write;
    if (_storageAvailable && write != null) {
      final snapshot = _encode();
      _tail = _tail.then((_) async {
        try {
          await write(snapshot);
        } catch (_) {
          // Report persistence failure without dropping the active session.
          _storageAvailable = false;
          if (!_disposed) notifyListeners();
        }
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
  int _nextId = 0;
  List<ChartPriceAlert> get items => List.unmodifiable(_items);
  List<ChartPriceAlert> forScope(String scope) =>
      _items.where((a) => a.scope == scope).toList(growable: false);
  bool hasActive(String scope) => _items.any((a) => a.scope == scope && a.active);

  /// Presentation snapshot independent of the mutable alert lifecycle.
  /// Multiple rules at the same price need only one chart guide.
  List<double> levels(String scope) => List.unmodifiable(
    _items.where((a) => a.scope == scope && a.active)
      .map((a) => a.target).toSet().toList()..sort());

  bool arm(String scope, double target, ChartAlertDirection direction, MarketBar baseline) {
    if (!_ready || _disposed || scope.isEmpty || !target.isFinite || target <= 0 ||
        !baseline.candle.close.isFinite || baseline.candle.close <= 0 ||
        baseline.timestamp <= 0 || _items.length >= 100) return false;
    _items.add(ChartPriceAlert(id: ++_nextId, scope: scope, target: target,
      direction: direction, lastTimestamp: baseline.timestamp,
      lastClose: baseline.candle.close));
    _changed();
    return true;
  }

  void remove(int id) {
    if (!_ready || _disposed) return;
    final before = _items.length;
    _items.removeWhere((a) => a.id == id);
    if (_items.length != before) _changed();
  }

  bool pause(int id, String scope) {
    if (!_ready || _disposed) return false;
    for (final a in _items) {
      if (a.id == id && a.scope == scope && a.active) {
        a.paused = true;
        _changed();
        return true;
      }
    }
    return false;
  }

  /// Resume/re-arm from a fresh verified baseline; do not fire for a
  /// crossing that happened while explicitly paused.
  bool rearm(int id, String scope, MarketBar baseline) {
    if (!_ready || _disposed || baseline.timestamp <= 0 ||
        !baseline.candle.close.isFinite || baseline.candle.close <= 0) return false;
    for (final a in _items) {
      if (a.id != id || a.scope != scope || a.active ||
          baseline.timestamp < a.lastTimestamp) continue;
      a.lastTimestamp = baseline.timestamp;
      a.lastClose = baseline.candle.close;
      a.paused = false;
      a.triggeredAt = null;
      a.triggeredPrice = null;
      _changed();
      return true;
    }
    return false;
  }

  List<ChartPriceAlert> observe(String scope, List<MarketBar> verified) {
    final fired = <ChartPriceAlert>[];
    if (!_ready || _disposed) return fired;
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
    if (changed) _changed();
    return fired;
  }
}
