import 'dart:collection';

import '../chart/chart_viewport.dart';
import '../data/tradelab_data.dart';
import 'pine_models.dart';
import 'pine_replay_playback.dart';

/// Immutable chart data, sourced exclusively from the caller's revealed prefix.
/// A chart candle deliberately has no time fields: do not infer the session
/// close from a nominal interval, or replace missing volume with zero.
final class PineChartCandle {
  const PineChartCandle(
    this.candle,
    this.openUtcMs,
    this.closeUtcMs, {
    this.confirmed = true,
  });

  final TradeCandle candle;
  final int openUtcMs, closeUtcMs;
  final bool confirmed;

  PineBar toPineBar() {
    final c = candle;
    final volume = c.sourceVolume;
    if (openUtcMs < 0 ||
        closeUtcMs <= openUtcMs ||
        !c.open.isFinite ||
        !c.high.isFinite ||
        !c.low.isFinite ||
        !c.close.isFinite ||
        c.high < c.low ||
        c.open < c.low ||
        c.open > c.high ||
        c.close < c.low ||
        c.close > c.high ||
        volume == null ||
        !volume.isFinite ||
        volume < 0) {
      throw const FormatException('Missing or malformed chart candle');
    }
    return PineBar(
      openUtcMs: openUtcMs,
      closeUtcMs: closeUtcMs,
      open: c.open,
      high: c.high,
      low: c.low,
      close: c.close,
      volume: volume,
      confirmed: confirmed,
    );
  }
}

/// Immutable, validated prefix for multiple projections of one Replay frame.
final class PineChartPrefix extends IterableBase<PineChartCandle> {
  PineChartPrefix._(this._bars, this._indexByTime);

  factory PineChartPrefix.freeze(Iterable<PineChartCandle> revealed) {
    if (revealed is PineChartPrefix) return revealed;
    final bars = List<PineChartCandle>.unmodifiable(revealed);
    return PineChartPrefix._(bars, _index(bars));
  }

  final List<PineChartCandle> _bars;
  // This map is never exposed and is never mutated after creation.
  final Map<int, int> _indexByTime;

  @override
  Iterator<PineChartCandle> get iterator => _bars.iterator;

  static Map<int, int> _index(List<PineChartCandle> bars) {
    final index = <int, int>{};
    for (var i = 0; i < bars.length; i++) {
      final bar = bars[i];
      if (i > 0 &&
              (bars[i - 1].closeUtcMs > bar.openUtcMs ||
                  !bars[i - 1].confirmed) ||
          bar.closeUtcMs <= bar.openUtcMs) {
        throw const FormatException('Chart prefix is out of sequence');
      }
      index[bar.openUtcMs] = i;
    }
    return index;
  }
}

enum PineChartDrawingKind { line, box, label }

/// Pixel-space output with its untouched Pine state. The renderer may choose
/// whether to support a style; it must not interpret a missing style as parity.
final class PineChartDrawing {
  const PineChartDrawing(
    this.id,
    this.kind,
    this.x1,
    this.y1,
    this.x2,
    this.y2,
    this.source,
  );

  final int id;
  final PineChartDrawingKind kind;
  final double x1, y1;
  final double? x2, y2;
  final Map<String, Object?> source;
}

typedef PineChartPlot = ({
  // Preserve the receipt's execution/source index. Only the x coordinate
  // and display index move; consumers of receipts must not reuse the latter.
  int barIndex,
  int displayBarIndex,
  String title,
  int ordinal,
  double x,
  double? y,
  bool confirmed,
  int? argb,
});

typedef PineChartEquity = ({
  int barIndex,
  String equity,
  String netProfit,
  String openProfit,
});

typedef PineChartFill = ({
  int barIndex,
  String orderId,
  String side,
  String action,
  double x,
  double y,
  String price,
  String quantity,
  String fee,
});

/// Opt-in, read-only projection against the production chart's transforms.
/// It has no listeners, widgets, routes or providers on the default chart.
final class PineChartFrame {
  PineChartFrame._(
    List<PineChartDrawing> drawings,
    List<PineChartPlot> plots,
    List<PineChartFill> fills,
    List<Map<String, Object?>> trace,
    List<int> unmappedDrawingIds,
    List<PineChartEquity> equity,
  ) : drawings = List.unmodifiable(drawings),
      plots = List.unmodifiable(plots),
      fills = List.unmodifiable(fills),
      trace = List.unmodifiable(trace),
      unmappedDrawingIds = List.unmodifiable(unmappedDrawingIds),
      equity = List.unmodifiable(equity);

  final List<PineChartDrawing> drawings;
  final List<PineChartPlot> plots;
  final List<PineChartFill> fills;
  final List<Map<String, Object?>> trace;
  final List<int> unmappedDrawingIds;
  final List<PineChartEquity> equity;

  static PineChartFrame project({
    required PineResult result,
    required Iterable<PineChartCandle> revealed,
    required ChartViewport viewport,
    required ChartPriceScale priceScale,
    required double plotWidth,
  }) {
    final candles = List<PineChartCandle>.of(revealed);
    final lastBar = candles.length - 1;
    if (lastBar < 0 ||
        result.cursor['bar_index'] != lastBar ||
        result.cursor['confirmed'] != candles[lastBar].confirmed ||
        result.cursor['last_committed_open_ms'] !=
            (candles[lastBar].confirmed
                ? candles[lastBar].openUtcMs
                : lastBar > 0
                ? candles[lastBar - 1].openUtcMs
                : null)) {
      throw const FormatException('Pine result does not describe this prefix');
    }
    if (result.events.length != result.cursor['updates']) {
      throw const FormatException('Chart projection requires event output');
    }
    return _project(
      candles,
      viewport,
      priceScale,
      plotWidth,
      result.drawings.visible,
      result.drawings.retainedTrace,
      result.events,
    );
  }

  /// Project a persistent worker's current confirmed frame only. This does
  /// not fabricate a batch digest or imply a plot/fill history. Callers pivot
  /// to the historical archive when drawing a complete strategy trajectory.
  static PineChartFrame projectReplayFrame({
    required Map<String, Object?> reply,
    required int expectedGeneration,
    required String scriptKey,
    required Iterable<PineChartCandle> revealed,
    required ChartViewport viewport,
    required ChartPriceScale priceScale,
    required double plotWidth,
  }) {
    if (reply['version'] != 1 ||
        reply['ok'] != true ||
        reply['generation'] != expectedGeneration) {
      throw const FormatException('Invalid Replay response envelope');
    }
    return _currentReplay(
      cursor: reply['cursor'],
      frame: reply['frame'],
      drawings: reply['drawings'],
      scriptKey: scriptKey,
      revealed: revealed,
      viewport: viewport,
      priceScale: priceScale,
      plotWidth: plotWidth,
    );
  }

  static PineChartFrame _currentReplay({
    required Object? cursor,
    required Object? frame,
    required Object? drawings,
    required String scriptKey,
    required Iterable<PineChartCandle> revealed,
    required ChartViewport viewport,
    required ChartPriceScale priceScale,
    required double plotWidth,
  }) {
    final prepared = revealed is PineChartPrefix ? revealed : null;
    final candles = prepared?._bars ?? List<PineChartCandle>.of(revealed);
    if (cursor != candles.length ||
        candles.isEmpty ||
        !candles.last.confirmed ||
        frame is! Map<String, Object?> ||
        frame['cursor'] != candles.length ||
        frame['time_close'] != candles.last.closeUtcMs ||
        frame['scripts'] is! List<Object?> ||
        drawings is! Map<String, Object?>) {
      throw const FormatException(
        'Replay response does not describe this prefix',
      );
    }
    final scripts = (frame['scripts'] as List<Object?>)
        .whereType<List<Object?>>()
        .where((row) => row.length == 3 && row[0] == scriptKey);
    final items = drawings[scriptKey];
    if (scripts.length != 1 || items is! List<Object?>) {
      throw const FormatException('No unique matching Replay script');
    }
    final script = scripts.single;
    return _project(
      candles,
      viewport,
      priceScale,
      plotWidth,
      items.map(PineDrawing.fromWire),
      const [],
      [
        <String, Object?>{
          'time': candles.last.openUtcMs,
          'time_close': frame['time_close'],
          'tick': script[1],
          'strategy': script[2],
        },
      ],
      currentOnly: true,
      preparedIndex: prepared?._indexByTime,
    );
  }

  /// Accept only a frame already validated/frozen by the playback lane.
  static PineChartFrame projectPlayback({
    required PineReplayPlaybackFrame playback,
    required String scriptKey,
    required Iterable<PineChartCandle> revealed,
    required ChartViewport viewport,
    required ChartPriceScale priceScale,
    required double plotWidth,
  }) => _currentReplay(
    cursor: playback.cursor,
    frame: playback.frame,
    drawings: playback.drawings,
    scriptKey: scriptKey,
    revealed: revealed,
    viewport: viewport,
    priceScale: priceScale,
    plotWidth: plotWidth,
  );

  static PineChartFrame _project(
    List<PineChartCandle> candles,
    ChartViewport viewport,
    ChartPriceScale priceScale,
    double plotWidth,
    Iterable<PineDrawing> visible,
    List<Map<String, Object?>> trace,
    List<Map<String, Object?>> events, {
    bool currentOnly = false,
    Map<int, int>? preparedIndex,
  }) {
    if (candles.isEmpty ||
        !plotWidth.isFinite ||
        plotWidth <= 0 ||
        !viewport.barWidth.isFinite ||
        viewport.barWidth <= 0 ||
        !viewport.scrollBars.isFinite ||
        !viewport.rightMarginBars.isFinite ||
        !priceScale.height.isFinite ||
        priceScale.height <= 0 ||
        !priceScale.minimum.isFinite ||
        !priceScale.maximum.isFinite ||
        priceScale.maximum <= priceScale.minimum) {
      throw const FormatException('Invalid Pine chart projection bounds');
    }
    final indexByTime = preparedIndex ?? PineChartPrefix._index(candles);
    // Same-bar realtime updates all map to one revealed candle slot.
    final lastBar = candles.length - 1;
    double x(int i) => viewport.chartX(
      index: i,
      candleCount: candles.length,
      plotWidth: plotWidth,
    );
    final y = priceScale.prepareYForFrame();
    double? px(Object? coord, Object? xloc) {
      if (coord is! int) return null;
      final i = switch (xloc) {
        'xloc.bar_time' => indexByTime[coord],
        'xloc.bar_index' => coord,
        _ => null,
      };
      // bar_index is an explicit coordinate (including deliberate future
      // projection); unknown bar_time must never snap to a different candle.
      return i == null ? null : x(i);
    }

    double? priceY(Object? v) {
      if (v is! num || !v.isFinite) return null;
      if (priceScale.usesLogarithmic && v <= 0) return null;
      final coord = y(v.toDouble());
      return coord.isFinite ? coord : null;
    }

    final drawings = <PineChartDrawing>[];
    final unmapped = <int>[];
    // Use the authoritative visible set, not the retained trace. History may be
    // truncated, or contain snapshots superseded by a delete or rollback.
    for (final drawing in visible) {
      final v = drawing.values;
      final id = v['id'] as int;
      final (kind, x1Key, y1Key, x2Key, y2Key) = switch (drawing.kind) {
        'line' => (PineChartDrawingKind.line, 'x1', 'y1', 'x2', 'y2'),
        'box' => (PineChartDrawingKind.box, 'left', 'top', 'right', 'bottom'),
        'label' => (PineChartDrawingKind.label, 'x', 'y', null, null),
        _ => throw FormatException('Unsupported drawing: ${drawing.kind}'),
      };
      final a = px(v[x1Key], drawing.xloc);
      final b = priceY(v[y1Key]);
      final c = x2Key == null ? null : px(v[x2Key], drawing.xloc);
      final d = y2Key == null ? null : priceY(v[y2Key]);
      if (a == null ||
          b == null ||
          (x2Key != null && (c == null || d == null)) ||
          kind == PineChartDrawingKind.label && v['yloc'] != 'yloc.price') {
        unmapped.add(id);
        continue;
      }
      drawings.add(PineChartDrawing(id, kind, a, b, c, d, v));
    }
    final plots = <PineChartPlot>[];
    final offsets = <(String, int), int>{};
    final varyingOffsets = <(String, int)>{};
    final fills = <PineChartFill>[];
    final equity = <PineChartEquity>[];
    var priorConfirmed = true;
    var hasFinal = false;
    var previousEventIndex = currentOnly ? lastBar - 1 : -1;
    for (var n = 0; n < events.length; n++) {
      final event = events[n];
      final tick = event['tick'] as Map<String, Object?>;
      final i = tick['bar_index'] as int;
      if (i < 0 ||
          i > lastBar ||
          i != (priorConfirmed ? previousEventIndex + 1 : previousEventIndex) ||
          candles[i].openUtcMs != event['time'] ||
          candles[i].closeUtcMs != event['time_close']) {
        throw const FormatException('Pine event is outside its chart context');
      }
      previousEventIndex = i;
      final isConfirmed = tick['confirmed'] as bool;
      priorConfirmed = isConfirmed;
      hasFinal = isConfirmed;
      // Use only the latest full plot snapshot for a given candle. Merely
      // replacing points by title would leave stale conditional plots visible.
      if (!isConfirmed && n + 1 < events.length) continue;
      final occurrences = <String, int>{};
      final pairs = (tick['plots'] as List<Object?>).cast<List<Object?>>();
      final styles = _plotStyles(pairs, tick['visuals']);
      for (var position = 0; position < pairs.length; position++) {
        final pair = pairs[position];
        final title = pair[0] as String;
        final ordinal = occurrences.update(
          title,
          (n) => n + 1,
          ifAbsent: () => 0,
        );
        final style = styles[position];
        final offset = style.offset;
        if (offset == null) continue;
        final key = (title, ordinal);
        if (offsets.putIfAbsent(key, () => offset) != offset) {
          varyingOffsets.add(key);
          continue;
        }
        final target = i + offset;
        // Plot offsets may use already-revealed slots only. Unlike Pine
        // drawing coordinates, they never reserve a future candle here.
        if (target < 0 || target > lastBar) continue;
        plots.add((
          barIndex: i,
          displayBarIndex: target,
          title: title,
          ordinal: ordinal,
          x: x(target),
          y: priceY(pair[1]),
          confirmed: isConfirmed,
          argb: style.argb,
        ));
      }
      final strategy = event['strategy'] as Map<String, Object?>?;
      final post = strategy?['post_fill'] as Map<String, Object?>?;
      if (post == null) continue;
      equity.add((
        barIndex: i,
        equity: post['equity'] as String,
        netProfit: post['netprofit'] as String,
        openProfit: post['openprofit'] as String,
      ));
      for (final raw in post['fills'] as List<Object?>) {
        final fill = raw as Map<String, Object?>;
        // A receipt is incremental since the prior post-fill snapshot.
        // Use the fill bar, not the order submission bar, as the marker.
        if (fill['filled_bar'] != i) continue;
        final price = fill['price'] as String;
        final fy = priceY(double.tryParse(price));
        if (fy == null) continue;
        fills.add((
          barIndex: i,
          orderId: fill['order_id'] as String,
          action: fill['action'] as String,
          side: fill['side'] as String,
          price: price,
          quantity: fill['quantity'] as String,
          fee: fill['fee'] as String,
          x: x(i),
          y: fy,
        ));
      }
    }
    if (previousEventIndex != lastBar ||
        hasFinal != candles[lastBar].confirmed) {
      throw const FormatException('Pine events do not reach the chart edge');
    }
    if (varyingOffsets.isNotEmpty) {
      // Pine plot() requires a simple offset. A changing receipt is outside
      // this projection contract; do not overwrite a valid earlier point at
      // the same destination or connect different source occurrences.
      plots.removeWhere((p) => varyingOffsets.contains((p.title, p.ordinal)));
    }
    return PineChartFrame._(drawings, plots, fills, trace, unmapped, equity);
  }
}

const pinePreviewDefaultPlotArgb = 0xff00897b;

/// This renderer supports a bounded subset, not future projection parity.
const pinePreviewMaximumPlotOffset = 500;

typedef _PlotStyle = ({int? argb, int? offset});

/// The receipt has ordered value pairs and sparse style rows, with no
/// occurrence IDs. Earliest/latest monotone alignments establish which row
/// can safely own color and offset. Known nonzero/malformed offsets cannot
/// silently fall back to an unshifted value on indistinguishable duplicates.
List<_PlotStyle> _plotStyles(List<List<Object?>> pairs, Object? rawVisuals) {
  const base = (argb: pinePreviewDefaultPlotArgb, offset: 0);
  final result = List<_PlotStyle>.filled(pairs.length, base);
  if (rawVisuals is! List<Object?> || rawVisuals.isEmpty) return result;
  final styled = <Map<String, Object?>>[];
  for (final row in rawVisuals) {
    if (row is! List<Object?> ||
        row.length != 2 ||
        row.first != 'plot' ||
        row.last is! List<Object?>) {
      continue;
    }
    final fields = <String, Object?>{};
    for (final field in row.last as List<Object?>) {
      if (field is List<Object?> &&
          field.length == 2 &&
          field.first is String) {
        fields[field.first as String] = field.last;
      }
    }
    styled.add(fields);
  }
  Object? title(Map<String, Object?> fields) => fields['title'] ?? 'Plot';
  bool effectiveOffset(Map<String, Object?> fields) =>
      fields.containsKey('offset') &&
      (fields['offset'] is! int || fields['offset'] != 0);

  List<_PlotStyle> unresolved() {
    // Malformed style placement cannot be guessed by numeric equality. Hide
    // only potentially affected series; untouched legacy plots remain valid.
    final unsafe = {
      for (final row in styled)
        if (effectiveOffset(row)) title(row),
    };
    for (var i = 0; i < pairs.length; i++) {
      if (unsafe.contains(pairs[i][0])) {
        result[i] = (argb: pinePreviewDefaultPlotArgb, offset: null);
      }
    }
    return result;
  }

  bool matches(int pair, int visual) =>
      styled[visual].containsKey('series') &&
      pairs[pair][0] == title(styled[visual]) &&
      pairs[pair][1] == styled[visual]['series'];
  final first = <int>[];
  var position = 0;
  for (var j = 0; j < styled.length; j++) {
    while (position < pairs.length && !matches(position, j)) {
      position++;
    }
    if (position == pairs.length) return unresolved();
    first.add(position++);
  }
  final last = List<int>.filled(styled.length, 0);
  position = pairs.length - 1;
  for (var j = styled.length - 1; j >= 0; j--) {
    while (position >= 0 && !matches(position, j)) {
      position--;
    }
    if (position < 0) return unresolved();
    last[j] = position--;
  }

  // Union ambiguity windows per title/value. One pass through occurrences
  // handles even many equal-valued duplicates without a quadratic search.
  final unsafe = <(Object?, Object?), List<(int, int)>>{};
  for (var j = 0; j < styled.length; j++) {
    final visual = styled[j];
    if (first[j] != last[j]) {
      if (!effectiveOffset(visual)) continue;
      final key = (title(visual), visual['series']);
      final intervals = unsafe.putIfAbsent(key, () => []);
      if (intervals.isNotEmpty && first[j] <= intervals.last.$2 + 1) {
        intervals[intervals.length - 1] = (intervals.last.$1, last[j]);
      } else {
        intervals.add((first[j], last[j]));
      }
      continue;
    }

    final source = visual['color'];
    // Explicit na suppresses a segment. Missing color keeps legacy styling.
    final color = visual.containsKey('color') && source == null
        ? null
        : pinePreviewArgb(source) ?? pinePreviewDefaultPlotArgb;
    final offset = visual.containsKey('offset') ? visual['offset'] : 0;
    result[first[j]] = (
      argb: color,
      offset:
          offset is int &&
              offset >= -pinePreviewMaximumPlotOffset &&
              offset <= pinePreviewMaximumPlotOffset
          ? offset
          : null,
    );
  }

  if (unsafe.isNotEmpty) {
    final cursors = <(Object?, Object?), int>{};
    for (var i = 0; i < pairs.length; i++) {
      final key = (pairs[i][0], pairs[i][1]);
      final intervals = unsafe[key];
      if (intervals == null) continue;
      var j = cursors[key] ?? 0;
      while (j < intervals.length && i > intervals[j].$2) {
        j++;
      }
      cursors[key] = j;
      if (j < intervals.length && i >= intervals[j].$1) {
        result[i] = (argb: result[i].argb, offset: null);
      }
    }
  }
  return result;
}

const _pinePreviewPalette = <String, int>{
  'color.aqua': 0xff00bcd4,
  'color.black': 0xff363a45,
  'color.blue': 0xff2196f3,
  'color.fuchsia': 0xffe040fb,
  'color.gray': 0xff787b86,
  'color.green': 0xff4caf50,
  'color.lime': 0xff00e676,
  'color.maroon': 0xff880e4f,
  'color.navy': 0xff311b92,
  'color.olive': 0xff808000,
  'color.orange': 0xffff9800,
  'color.purple': 0xff9c27b0,
  'color.red': 0xfff23645,
  'color.silver': 0xffb2b5be,
  'color.teal': 0xff089981,
  'color.white': 0xffffffff,
  'color.yellow': 0xfffdd835,
};
final _pinePreviewHex = RegExp(r'^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$');

/// Translation of drawing-wire strings or evaluated Pine RGBA into ARGB.
/// The source value remains untouched. Unknown or na colors are not painted.
int? pinePreviewArgb(Object? value) {
  if (value is Map<String, Object?> && value.length == 4) {
    final r = value['r'], g = value['g'], b = value['b'], a = value['a'];
    bool valid(Object? v) => v is int && v >= 0 && v <= 255;
    if (valid(r) && valid(g) && valid(b) && valid(a)) {
      return ((a as int) << 24) |
          ((r as int) << 16) |
          ((g as int) << 8) |
          (b as int);
    }
  }
  if (value is! String) return null;
  if (!_pinePreviewHex.hasMatch(value)) return _pinePreviewPalette[value];
  final hex = int.parse(value.substring(1), radix: 16);
  return value.length == 7
      ? 0xff000000 | hex
      : ((hex & 0xff) << 24) | (hex >> 8);
}
