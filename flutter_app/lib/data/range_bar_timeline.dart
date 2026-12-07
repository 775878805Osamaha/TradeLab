import 'package:flutter/foundation.dart';

import 'market_api.dart';
import 'range_bar_builder.dart';
import 'tradelab_data.dart';

/// Maps Range bars back to the exact chronological BID tick that produced
/// them. Chart Replay can retain its last revealed *event* when older ticks
/// are prepended, even though all Range bar indices are rebuilt.
class RangeBarTimeline {
  const RangeBarTimeline._(
      this.bars, this.endTickIndices, this.endTimestamps, this.closedBarCount);

  final List<TradeCandle> bars;

  /// The final displayed candle can be forming, unless the last tick
  /// actually closed a bar. Replay may only consume completed candles.
  final int closedBarCount;

  /// A Replay cutoff may correspond to the latest tick of a range snapshot.
  /// Exclude the last forming bar, even when its endTickIndex is already
  /// known, so Replay does not treat an incomplete bar as confirmed.
  int visibleClosedBarsThroughTick(int lastAllowedTickIndex) {
    final byEvent = visibleBarsThroughTick(lastAllowedTickIndex);
    return byEvent < closedBarCount ? byEvent : closedBarCount;
  }

  final List<int> endTickIndices;

  /// UTC milliseconds of the real BID tick that completed each Range bar.
  /// Distinct closes may share a millisecond but never a BID event.
  final List<int> endTimestamps;

  /// Small pages build immediately. Large archived BID histories are rebuilt
  /// off the UI isolate so dragging, gestures and repainting remain responsive.
  static Future<RangeBarTimeline> buildAsync(
      List<MarketTick> ticks, double priceDistance) async {
    if (ticks.length < 5000 || kIsWeb) {
      return build(ticks, priceDistance);
    }
    return compute<(List<MarketTick>, double), RangeBarTimeline>(
      _buildRangeTimelineWorker,
      (ticks, priceDistance),
      debugLabel: 'tradelab-range-bars',
    );
  }

  static RangeBarTimeline _buildRangeTimelineWorker(
          (List<MarketTick>, double) request) =>
      build(request.$1, request.$2);

  static RangeBarTimeline build(List<MarketTick> ticks, double priceDistance) {
    final builder = RangeBarBuilder(priceDistance);
    final endTickIndices = <int>[];
    final endTimestamps = <int>[];
    int? previousTimestamp;
    for (var index = 0; index < ticks.length; index++) {
      final tick = ticks[index];
      if (tick.timestamp < 0 ||
          (previousTimestamp != null && tick.timestamp < previousTimestamp)) {
        throw const MarketDataException(
            'ترتيب تيكات BID غير صالح لشموع المدى.');
      }
      previousTimestamp = tick.timestamp;
      final closedBefore = builder.closedCount;
      try {
        builder.appendBidTick(tick.bid);
      } on RangeBarCapacityException {
        throw const MarketDataException(
          'عدد شموع المدى يتجاوز الحد الآمن. اختر مدى أكبر.',
        );
      } on ArgumentError {
        throw const MarketDataException(
            'سعر BID خارج دقة شموع المدى المدعومة.');
      }
      for (var n = closedBefore; n < builder.closedCount; n++) {
        endTickIndices.add(index);
        endTimestamps.add(ticks[index].timestamp);
      }
    }
    final bars = builder.snapshot();
    // Append the forming snapshot only when at least one later quote exists.
    if (bars.length > endTickIndices.length && ticks.isNotEmpty) {
      endTickIndices.add(ticks.length - 1);
      endTimestamps.add(ticks.last.timestamp);
    }
    if (bars.length != endTickIndices.length ||
        bars.length != endTimestamps.length) {
      throw StateError('Range bar/tick timeline mismatch');
    }
    return RangeBarTimeline._(
        bars, endTickIndices, endTimestamps, builder.closedCount);
  }

  /// Remap an old drawing anchor by the *source BID tick* rather than by
  /// subtracting bar counts. Prepending ticks can change every Range close.
  /// Returns null when no bar existed yet at that market event, avoiding a
  /// misleading drawing anchored to later (possibly hidden Replay) ticks.
  int? rebaseOldBarIndex({
    required List<int> oldEndTickIndices,
    required int oldIndex,
    required int prependedTicks,
    required double anchorPrice,
  }) {
    if (oldIndex < 0 ||
        oldIndex >= oldEndTickIndices.length ||
        prependedTicks < 0) return null;
    final sourceTick = oldEndTickIndices[oldIndex] + prependedTicks;
    final through = visibleBarsThroughTick(sourceTick);
    if (through == 0) return null;
    // Prefer bars closed by that exact BID event and closest to the drawing
    // price if a forming snapshot shares the source event.
    var first = through - 1;
    while (first > 0 && endTickIndices[first - 1] == sourceTick) {
      first--;
    }
    if (endTickIndices[first] != sourceTick) return through - 1;
    var nearest = first;
    var distance = double.infinity;
    for (var i = first; i < through; i++) {
      final candle = bars[i];
      final delta = anchorPrice < candle.low
          ? candle.low - anchorPrice
          : anchorPrice > candle.high
              ? anchorPrice - candle.high
              : 0.0;
      if (delta < distance) {
        distance = delta;
        nearest = i;
      }
    }
    return nearest;
  }

  /// Returns a safe Replay cutoff that never includes a bar created from a
  /// tick after [lastAllowedTickIndex]. Uses upper-bound binary search.
  int visibleBarsThroughTick(int lastAllowedTickIndex) {
    var low = 0;
    var high = endTickIndices.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (endTickIndices[middle] <= lastAllowedTickIndex) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}
