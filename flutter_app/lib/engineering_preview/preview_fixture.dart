import 'dart:convert';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_chart_session.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_workspace.dart';

/// An explicitly local import is never displayed as a live provider quote.
final class PreviewFixture {
  PreviewFixture(
    this.label,
    this.symbol,
    this.timeframe,
    this.candles,
    this.feeds,
    this.script,
  );

  final String label, symbol, timeframe;
  final List<PineChartCandle> candles;
  final List<PineFeed> feeds;
  final PineWorkspaceScript? script;
  late final previewCandles = List<PineChartCandle>.unmodifiable(
    candles.take(256),
  );
  /// Accept only an original confirmed row mounted by the candle preview,
  /// never a hidden/nearest row or a replacement with the same timestamp.
  bool ownsConfirmedPreviewCandle(PineChartCandle row) {
    if (!row.confirmed) return false;
    var left = 0;
    var right = previewCandles.length;
    while (left < right) {
      final mid = left + ((right - left) >> 1);
      if (previewCandles[mid].openUtcMs < row.openUtcMs) {
        left = mid + 1;
      } else {
        right = mid;
      }
    }
    return left < previewCandles.length && identical(previewCandles[left], row);
  }

  late final previewFeeds = List<PineFeed>.unmodifiable([
    for (final feed in feeds)
      if (feed.bars.any(
        (bar) => bar.closeUtcMs <= previewCandles.last.closeUtcMs,
      ))
        PineFeed(
          symbol: feed.symbol,
          timeframe: feed.timeframe,
          bars: feed.bars.where(
            (bar) => bar.closeUtcMs <= previewCandles.last.closeUtcMs,
          ),
        ),
  ]);

  /// The full local envelope is distinct from the admitted chart prefix.
  /// These are bounded counts only and do not change the runtime request.
  late final PineRunCoverage? ownerCoverage = script == null
      ? null
      : (
          chartRows: candles.length,
          companionRows: feeds.fold<int>(0, (n, feed) => n + feed.bars.length),
        );

  static List<PineChartCandle> _candles(Object? raw, {int limit = 14000}) {
    if (raw is! List || raw.isEmpty || raw.length > limit) {
      throw const FormatException('fixture candle count');
    }
    var prior = -1;
    return List.unmodifiable(
      raw.map((row) {
        if (row is! List ||
            row.length != 7 ||
            row[0] is! int ||
            row[1] is! int ||
            row[0] < prior ||
            row.skip(2).any((x) => x is! num || !x.isFinite)) {
          throw const FormatException('fixture candle shape');
        }
        prior = row[1] as int;
        final candle = PineChartCandle(
          TradeCandle(
            (row[2] as num).toDouble(),
            (row[3] as num).toDouble(),
            (row[4] as num).toDouble(),
            (row[5] as num).toDouble(),
            sourceVolume: (row[6] as num).toDouble(),
          ),
          row[0] as int,
          prior,
        );
        candle.toPineBar();
        return candle;
      }),
    );
  }

  static String _id(Object? raw, RegExp shape) {
    if (raw is! String || !shape.hasMatch(raw)) {
      throw const FormatException('fixture identity');
    }
    return raw;
  }

  static final _symbol = RegExp(r'^[A-Za-z0-9_:./-]{1,45}$');
  static final _timeframe = RegExp(r'^[0-9]{0,5}[smhDWM]?$');

  static PreviewFixture decode(String raw) => fromJson(jsonDecode(raw));

  static PreviewFixture fromJson(Object? data) {
    if (data is! Map<String, Object?> ||
        data.length != 6 ||
        data['schema'] != 1 ||
        data['feeds'] is! List ||
        (data['feeds'] as List).length > 8) {
      throw const FormatException('fixture schema');
    }
    final symbol = _id(data['symbol'], _symbol);
    final timeframe = _id(data['timeframe'], _timeframe);
    if (timeframe.isEmpty) throw const FormatException('fixture timeframe');
    final candles = _candles(data['rows']);
    final script = PineWorkspaceScript.fromJson(data['script']);
    final feeds = <PineFeed>[];
    final used = <(String, String)>{};
    for (final feed in data['feeds'] as List) {
      if (feed is! Map || feed.length != 3)
        throw const FormatException('fixture feed');
      final key = (
        _id(feed['symbol'], _symbol),
        _id(feed['timeframe'], _timeframe),
      );
      if (key.$2.isEmpty || !used.add(key))
        throw const FormatException('fixture feed identity');
      feeds.add(
        PineFeed(
          symbol: key.$1,
          timeframe: key.$2,
          bars: _candles(feed['rows']).map((x) => x.toPineBar()),
        ),
      );
    }
    return PreviewFixture(
      'ملف محلي خاص • تاريخي، ليس سعرًا مباشرًا',
      symbol,
      timeframe,
      candles,
      List.unmodifiable(feeds),
      script,
    );
  }
}
