import 'pine_models.dart';

typedef PineEquityPoint = ({
  int timeUtcMs,
  String equity,
  String netProfit,
  String openProfit,
});

/// Offline broker receipts. The account values remain source decimal text;
/// this is a confirmed candle-close report, not an intrabar drawdown estimate.
final class PineStrategyReport {
  PineStrategyReport._({
    required List<PineEquityPoint> equity,
    required List<Map<String, Object?>> fills,
    required List<Map<String, Object?>> closed,
  }) : equity = List.unmodifiable(equity),
       fills = List.unmodifiable(fills),
       closed = List.unmodifiable(closed);

  final List<PineEquityPoint> equity;
  final List<Map<String, Object?>> fills, closed;

  static PineStrategyReport? fromResult(PineResult result) {
    final points = <PineEquityPoint>[];
    final fills = <Map<String, Object?>>[];
    final closed = <Map<String, Object?>>[];
    for (final event in result.events) {
      final strategy = event['strategy'];
      if (strategy == null) continue;
      final row = strategy as Map<String, Object?>;
      final post = row['post_fill'] as Map<String, Object?>;
      final time = row['time_close'] as int;
      if (points.isNotEmpty && time <= points.last.timeUtcMs) {
        throw const FormatException('Unordered confirmed strategy receipts');
      }
      points.add((
        timeUtcMs: time,
        equity: post['equity'] as String,
        netProfit: post['netprofit'] as String,
        openProfit: post['openprofit'] as String,
      ));
      fills.addAll((post['fills'] as List).cast<Map<String, Object?>>());
      closed.addAll((post['new_closed'] as List).cast<Map<String, Object?>>());
      if (post['closed_count'] != closed.length) {
        throw const FormatException('Strategy receipt prefix is incomplete');
      }
    }
    return points.isEmpty
        ? null
        : PineStrategyReport._(equity: points, fills: fills, closed: closed);
  }
}
