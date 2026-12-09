import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/binance_calendar.dart';
import 'chart_time_gap.dart';

/// The clock labels the current Binance UTC interval, not a live price.
@immutable
class ChartBarCloseWindow {
  const ChartBarCloseWindow._(this.startMs, this.endMs, this.verifiedMs);
  final int startMs;
  final int endMs;
  final int verifiedMs;

  static const int freshnessMs = 70000;

  static ChartBarCloseWindow? binance({
    required String timeframe,
    required int lastClosedOpenMs,
    required int verifiedMs,
  }) {
    if (lastClosedOpenMs <= 0 || verifiedMs <= 0) return null;
    final span = ChartTimeGap.nominalMs(timeframe);
    int? end(int start) => span != null
        ? (start % span == 0 ? start + span : null)
        : BinanceCalendar.closeExclusive(start, timeframe);
    final start = end(lastClosedOpenMs);
    final finish = start == null ? null : end(start);
    if (start == null || finish == null) return null;
    if (verifiedMs < start || verifiedMs >= finish) return null;
    return ChartBarCloseWindow._(start, finish, verifiedMs);
  }

  String? labelAt(int nowMs) {
    final expires = math.min(verifiedMs + freshnessMs, endMs);
    if (nowMs < verifiedMs || nowMs >= expires || nowMs < startMs) return null;
    final total = (endMs - nowMs + 999) ~/ 1000;
    String two(int value) => value.toString().padLeft(2, '0');
    final days = total ~/ 86400;
    final hours = (total ~/ 3600) % 24;
    final minutes = (total ~/ 60) % 60;
    if (days > 0) return '${days}d ${two(hours)}h';
    if (hours > 0) return '${two(hours)}:${two(minutes)}:${two(total % 60)}';
    return '${two(minutes)}:${two(total % 60)}';
  }
}

/// Ticks only while an eligible countdown is visible. Repaint listeners do
/// not rebuild the chart widget or request any candles. Time is recomputed
/// from the source clock on each tick, not by decrementing a counter.
class ChartBarCloseClock extends ChangeNotifier {
  ChartBarCloseClock(this._nowMs);
  final int Function() _nowMs;
  ChartBarCloseWindow? _window;
  Timer? _timer;
  String? label;

  bool configure(ChartBarCloseWindow? next) {
    _window = next;
    label = next?.labelAt(_nowMs());
    if (label == null) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        final nextLabel = _window?.labelAt(_nowMs());
        if (label != nextLabel) {
          label = nextLabel;
          notifyListeners();
        }
        if (nextLabel == null) {
          _timer?.cancel();
          _timer = null;
        }
      });
    }
    return label != null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
