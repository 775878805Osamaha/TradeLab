import 'dart:convert';

import 'chart_annotations.dart';
import 'chart_price_rectangle.dart';
import 'chart_short_position.dart';

typedef ChartHorizontalLevel = ({double price, bool hidden});

typedef ChartDrawingSnapshot = (List<ChartHorizontalLevel>, List<ChartPattern>,
    List<ChartShortPosition>, List<ChartPriceRectangle>);

/// Local drawing snapshots are not market data or orders. A saved endpoint
/// uses an exact source timestamp rather than a volatile array index.
abstract final class ChartDrawingWorkspace {
  static const maxObjects = 500;

  static String storageKey({required String provider, required String symbol,
      required String timeframe, String? account}) {
    if (provider == 'ctrader' && (account == null || account.isEmpty)) {
      throw ArgumentError('Missing account scope');
    }
    final scope = jsonEncode([provider, provider == 'ctrader' ? account : null,
      symbol, timeframe]);
    return 'tradelab-drawing-workspace-v1-${base64Url.encode(utf8.encode(scope))}';
  }

  static int count(ChartDrawingSnapshot value) =>
      value.$1.length + value.$2.length + value.$3.length + value.$4.length;

  static ChartDrawingSnapshot shifted(ChartDrawingSnapshot value, int earlier) => (
    List<ChartHorizontalLevel>.of(value.$1),
    value.$2.map((p) => p.shifted(earlier)).toList(),
    value.$3.map((p) => p.shifted(earlier)).toList(),
    value.$4.map((p) => p.shifted(earlier)).toList(),
  );

  /// Rebuild a complete snapshot against a new Range event mapping. A
  /// partially mapped snapshot is not safe for undo/redo.
  static ChartDrawingSnapshot? remap(ChartDrawingSnapshot value,
      int? Function(ChartAnchor) resolve) {
    final patterns = <ChartPattern>[];
    final positions = <ChartShortPosition>[];
    final rectangles = <ChartPriceRectangle>[];
    for (final p in value.$2) {
      final first = resolve(p.start), last = resolve(p.end);
      final offset = p.offsetAnchor == null ? null : resolve(p.offsetAnchor!);
      if (first == null || last == null || (p.offsetAnchor != null && offset == null)) return null;
      if (first < 0 || last < 0 || (offset != null && offset < 0)) return null;
      patterns.add(p.reanchored(first, last, offsetIndex: offset));
    }
    for (final p in value.$3) {
      final first = resolve(ChartAnchor(p.startIndex, p.entry));
      final last = resolve(ChartAnchor(p.endIndex, p.entry));
      if (first == null || last == null || first < 0 || last < 0) return null;
      positions.add(p.reanchored(first, last));
    }
    for (final p in value.$4) {
      final first = resolve(ChartAnchor(p.startIndex, p.upper));
      final last = resolve(ChartAnchor(p.endIndex, p.upper));
      if (first == null || last == null || first == last || first < 0 || last < 0) return null;
      rectangles.add(p.reanchored(first, last));
    }
    return (List<ChartHorizontalLevel>.of(value.$1), patterns, positions, rectangles);
  }

  /// Keep only the contiguous tail of undo/redo snapshots that can still
  /// be mapped completely. Do not skip an ambiguous intermediate edit.
  static List<ChartDrawingSnapshot> remapStack(List<ChartDrawingSnapshot> stack,
      int? Function(ChartAnchor) resolve) {
    final result = <ChartDrawingSnapshot>[];
    for (final snapshot in stack.reversed) {
      final mapped = remap(snapshot, resolve);
      if (mapped == null) break;
      result.add(mapped);
    }
    return result.reversed.toList();
  }

  static Map<int, int> _index(List<int> timestamps) {
    final result = <int, int>{};
    for (var i = 0; i < timestamps.length; i++) {
      final time = timestamps[i];
      if (time <= 0 || i > 0 && time <= timestamps[i - 1]) {
        throw const FormatException('Ambiguous source timestamp order');
      }
      result[time] = i;
    }
    return result;
  }

  static String encode(ChartDrawingSnapshot value, List<int> timestamps,
      {required String scope}) {
    _index(timestamps);
    if (timestamps.isEmpty || count(value) > maxObjects) {
      throw const FormatException('Empty source or too many drawings');
    }
    int time(int index) {
      if (index < 0 || index >= timestamps.length) {
        throw const FormatException('Anchor outside confirmed source');
      }
      return timestamps[index];
    }
    List<num> anchor(ChartAnchor a) => [time(a.index), a.price];
    final encoded = jsonEncode({
      'version': 1, 'scope': scope,
      // Keep the v1 numeric list readable by earlier releases.
      'levels': [for (final level in value.$1) level.price],
      if (value.$1.any((level) => level.hidden))
        'hiddenLevels': [
          for (var i = 0; i < value.$1.length; i++)
            if (value.$1[i].hidden) i,
        ],
      'patterns': [
        for (final p in value.$2) {
          'tool': p.tool.name, 'start': anchor(p.start), 'end': anchor(p.end),
          if (p.offsetAnchor != null) 'offset': anchor(p.offsetAnchor!),
          'color': p.colorValue, 'width': p.strokeWidth, 'labels': p.showLabels,
          if(p.strokeStyle!=ChartStrokeStyle.solid)'strokeStyle':p.strokeStyle.name,
          if(p.strokeOpacity!=1)'strokeOpacity':p.strokeOpacity,
          if(p.hidden)'hidden':true,
          if(!p.fibSettings.isDefault)'fib':p.fibSettings.encode(),
          if(!p.pitchforkSettings.isDefault)'fork':p.pitchforkSettings.encode(),
          if(!p.channelSettings.isDefault)'channel':p.channelSettings.encode(),
          if(!p.timeZoneSettings.isDefault)'timeZone':p.timeZoneSettings.encode(),
          if(!p.resistanceSettings.isDefault)'resistance':p.resistanceSettings.encode(),
        },
      ],
      'positions': [
        for (final p in value.$3) {
          'start': time(p.startIndex), 'end': time(p.endIndex),
          'entry': p.entry, 'stop': p.stop, 'target': p.target, 'long': p.isLong,
          if (p.hidden) 'hidden': true,
        },
      ],
      'rectangles': [
        for (final p in value.$4) {
          'start': time(p.startIndex), 'end': time(p.endIndex),
          'upper': p.upper, 'lower': p.lower,
          'border': p.borderColorValue, 'fill': p.fillColorValue, 'width': p.strokeWidth,
          if (p.hidden) 'hidden': true,
        },
      ],
    });
    // Use the same validation path for data written and read from storage.
    decode(encoded, timestamps, scope: scope);
    return encoded;
  }

  static ChartDrawingSnapshot decode(String raw, List<int> timestamps,
      {required String scope}) {
    final indices = _index(timestamps);
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> || data['version'] != 1 ||
        data['scope'] != scope || timestamps.isEmpty) {
      throw const FormatException('Invalid workspace or different source');
    }
    Never invalid() => throw const FormatException('Invalid drawing workspace');
    double number(Object? n) => n is num && n.isFinite ? n.toDouble() : invalid();
    int color(Object? n) => n is int && n >= 0 && n <= 0xffffffff ? n : invalid();
    bool flag(Object? n) => n is bool ? n : invalid();
    int bar(Object? t) {
      if (t is! int) return invalid();
      final i = indices[t];
      if (i == null) throw MissingDrawingTimestamp(t);
      return i;
    }
    Map<String, dynamic> object(Object? v) => v is Map<String, dynamic> ? v : invalid();
    List<dynamic> list(Object? v) => v is List && v.length <= maxObjects ? v : invalid();
    ChartAnchor anchor(Object? v) {
      if (v is! List || v.length != 2) return invalid();
      return ChartAnchor(bar(v[0]), number(v[1]));
    }
    double width(Object? v) {
      final w = number(v);
      return w >= .5 && w <= 8 ? w : invalid();
    }
    final prices = list(data['levels']).map(number).toList();
    final hiddenLevels = <int>{};
    if (data.containsKey('hiddenLevels')) {
      for (final index in list(data['hiddenLevels'])) {
        if (index is! int || index < 0 || index >= prices.length ||
            !hiddenLevels.add(index)) return invalid();
      }
    }
    final levels = <ChartHorizontalLevel>[
      for (var i = 0; i < prices.length; i++)
        (price: prices[i], hidden: hiddenLevels.contains(i)),
    ];
    final patterns = <ChartPattern>[];
    for (final item in list(data['patterns'])) {
      final p = object(item);
      final tool = ChartDrawingTool.values.where((t) => t.name == p['tool']).firstOrNull;
      if (tool == null) return invalid();
      final start = anchor(p['start']), end = anchor(p['end']);
      final offset = p['offset'] == null ? null : anchor(p['offset']);
      if (tool.threeAnchors != (offset != null) ||
          tool.oneAnchor && (start.index != end.index || start.price != end.price)) return invalid();
      if(p['fib']!=null&&!tool.fibonacciTool)return invalid();
      if(p['fork']!=null&&!tool.pitchforkTool)return invalid();
      if(p['channel']!=null&&!tool.configurableChannel)return invalid();
      if(p['timeZone']!=null&&!tool.timeProjectionTool)return invalid();
      if(p['resistance']!=null&&!tool.resistanceTool)return invalid();
      final hidden=p.containsKey('hidden')?flag(p['hidden']):false;
      final strokeStyle=p.containsKey('strokeStyle')?ChartStrokeStyle.values.where((s)=>s.name==p['strokeStyle']).firstOrNull:ChartStrokeStyle.solid;
      if(strokeStyle==null)return invalid();
      final strokeOpacity=p.containsKey('strokeOpacity')?number(p['strokeOpacity']):1.0;
      if(strokeOpacity<0||strokeOpacity>1)return invalid();
      final resistance=p['resistance']==null?ChartResistanceSettings.standard:ChartResistanceSettings.decode(p['resistance']);
      final zone=p['timeZone']==null?const ChartTimeZoneSettings():ChartTimeZoneSettings.decode(p['timeZone']);
      final channel=p['channel']==null?const ChartChannelSettings():ChartChannelSettings.decode(p['channel']);
      final fork=p['fork']==null?const ChartPitchforkSettings():ChartPitchforkSettings.decode(p['fork']);
      final fib=p['fib']==null?const ChartFibSettings():ChartFibSettings.decode(p['fib']);
      patterns.add(ChartPattern(tool: tool, start: start, end: end,
        offsetAnchor: offset, colorValue: color(p['color']),
        strokeWidth: width(p['width']),strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden, showLabels: flag(p['labels']),fibSettings:fib,pitchforkSettings:fork,channelSettings:channel,timeZoneSettings:zone,resistanceSettings:resistance));
    }
    final positions = <ChartShortPosition>[];
    for (final item in list(data['positions'])) {
      final p = object(item);
      final first = bar(p['start']), last = bar(p['end']);
      final entry = number(p['entry']), stop = number(p['stop']), target = number(p['target']);
      final long = flag(p['long']);
      if (first > last || entry <= 0 || stop <= 0 || target <= 0 ||
          !(long ? stop < entry && entry < target : target < entry && entry < stop)) return invalid();
      positions.add(ChartShortPosition(startIndex: first, endIndex: last,
        entry: entry, stop: stop, target: target, isLong: long,
        hidden: p.containsKey('hidden') ? flag(p['hidden']) : false));
    }
    final rectangles = <ChartPriceRectangle>[];
    for (final item in list(data['rectangles'])) {
      final p = object(item);
      final first = bar(p['start']), last = bar(p['end']);
      final upper = number(p['upper']), lower = number(p['lower']);
      if (first >= last || lower <= 0 || upper <= lower) return invalid();
      rectangles.add(ChartPriceRectangle(startIndex: first, endIndex: last,
        upper: upper, lower: lower, borderColorValue: color(p['border']),
        fillColorValue: color(p['fill']), strokeWidth: width(p['width']),
        hidden: p.containsKey('hidden') ? flag(p['hidden']) : false));
    }
    final result = (levels, patterns, positions, rectangles);
    if (count(result) > maxObjects) return invalid();
    return result;
  }
}

class MissingDrawingTimestamp implements Exception {
  const MissingDrawingTimestamp(this.timestamp);
  final int timestamp;
}
