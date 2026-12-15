import 'dart:math' as math;

import '../chart/candle_prefix.dart';
import '../chart/chart_heikin_ashi_cache.dart';
import '../data/tradelab_data.dart';

/// Identity-verified memo for the workspace's already admitted raw prefix.
///
/// It never extends the visible result on a rewind. A revised bar or a newly
/// prepended history replaces the old suffix, without mutating any previously
/// handed-out painter view. The retained bound does not change the number of
/// bars the chart is able to display; long inputs use an ephemeral projection.
final class PineWorkspaceHeikinAshi {
  static const maxRetainedBars = 4096;
  List<TradeCandle> _raw = [];
  List<TradeCandle> _synthetic = [];
  CandlePrefix? _visible;

  /// Number of recomputed synthetic bars in the latest projection; used to
  /// distinguish actual cache reuse from a fast full recomputation in QA.
  int computedBars = 0;

  void clear() {
    _raw = [];
    _synthetic = [];
    _visible = null;
    computedBars = 0;
  }

  List<TradeCandle> reveal(List<TradeCandle> raw) {
    if (raw.length > maxRetainedBars) {
      clear();
      computedBars = raw.length;
      return ChartHeikinAshiCache().valuesFor(raw, Object());
    }

    var common = 0;
    final overlap = math.min(_raw.length, raw.length);
    while (common < overlap && identical(_raw[common], raw[common])) {
      common++;
    }
    computedBars = raw.length - common;
    if (common < overlap) {
      _raw = _raw.sublist(0, common);
      _synthetic = _synthetic.sublist(0, common);
      _visible = null;
    }

    for (var i = common; i < raw.length; i++) {
      final row = raw[i];
      final close = (row.open + row.high + row.low + row.close) / 4;
      final open = i == 0
          ? (row.open + row.close) / 2
          : (_synthetic.last.open + _synthetic.last.close) / 2;
      _raw.add(row);
      _synthetic.add(TradeCandle(
          open,
          math.max(row.high, math.max(open, close)),
          math.min(row.low, math.min(open, close)),
          close));
    }
    if (_visible?.length != raw.length) {
      _visible = CandlePrefix(_synthetic, raw.length);
    }
    return _visible!;
  }
}
