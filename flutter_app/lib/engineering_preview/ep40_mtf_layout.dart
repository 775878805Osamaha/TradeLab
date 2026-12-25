import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chart/chart_viewport.dart';
import '../data/secure_record_queue.dart';
import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_viewport_gesture_pane.dart' show PineWitnessHorizontalScale;
import '../pine_runtime/pine_workspace_chart.dart';
import 'preview34_chart_style_memory.dart';
import 'preview34_closed_candles.dart';
import 'preview34_ui.dart';
import 'preview_fixture.dart';

const _frames = <int, List<int>>{
  1: [3, 5, 15],
  3: [15, 30, 60],
  5: [15, 30, 60],
  15: [30, 60, 120],
};

/// Aggregate only UTC buckets completely covered by the caller's admitted
/// raw prefix. Never project the final OHLCV onto earlier base closes.
List<PineChartCandle> ep40AggregateCloses(
    List<PineChartCandle> input, int baseMinutes, int higherMinutes) {
  if (_frames[baseMinutes]?.contains(higherMinutes) != true ||
      input.length > preview34ClosedCandleLimit) {
    throw const FormatException('Unsupported chart window');
  }
  final step = baseMinutes * 60000;
  final bucket = higherMinutes * 60000;
  final result = <PineChartCandle>[];
  int? previous, first;
  var open = 0.0, high = 0.0, low = 0.0, volume = 0.0;
  for (final row in input) {
    final c = row.candle;
    if (!row.confirmed || row.openUtcMs < 0 || row.openUtcMs % step != 0 ||
        row.closeUtcMs > 253402300799999 ||
        row.closeUtcMs != row.openUtcMs + step ||
        previous != null && previous != row.openUtcMs ||
        c.low <= 0 || c.high > double.maxFinite / 4) {
      throw const FormatException('Invalid source close');
    }
    row.toPineBar();
    previous = row.closeUtcMs;
    if (row.openUtcMs % bucket == 0) {
      first = row.openUtcMs;
      open = c.open;
      high = c.high;
      low = c.low;
      volume = 0;
    }
    if (first == null) continue;
    high = math.max(high, c.high);
    low = math.min(low, c.low);
    volume += c.sourceVolume!;
    if (!volume.isFinite) throw const FormatException('Invalid aggregate volume');
    if (row.closeUtcMs == first + bucket) {
      result.add(PineChartCandle(TradeCandle(open, high, low, c.close,
          sourceVolume: volume), first, row.closeUtcMs));
      first = null;
    }
  }
  return List.unmodifiable(result);
}

/// Both panes use the same UTC domain, trimmed to complete upper buckets.
/// The upper bar's center coincides with the actual base close that sealed it.
final class Ep40MtfSeries {
  Ep40MtfSeries._(this.base, this.upper, this.ratio)
      : lowerPrices = List.unmodifiable(base.map((row) => row.candle)),
        upperPrices = List.unmodifiable(upper.map((row) => row.candle));

  final List<PineChartCandle> base, upper;
  final List<TradeCandle> lowerPrices, upperPrices;
  final int ratio;

  static Ep40MtfSeries? from(List<PineChartCandle> input, int minutes, int higher) {
    final upper = ep40AggregateCloses(input, minutes, higher);
    if (upper.length < 2) return null;
    final first = input.indexWhere((row) => row.openUtcMs == upper.first.openUtcMs);
    final ratio = higher ~/ minutes;
    final base = List<PineChartCandle>.unmodifiable(
        input.getRange(first, first + upper.length * ratio));
    return Ep40MtfSeries._(base, upper, ratio);
  }

  int? upperIndex(int index) {
    if (index < 0 || index >= base.length || (index + 1) % ratio != 0) return null;
    final i = index ~/ ratio;
    return upper[i].closeUtcMs == base[index].closeUtcMs ? i : null;
  }

  ChartViewport viewport(bool higher, double width, double first, double count) {
    final gap = (ratio - 1) / 2;
    final unit = width / (count + 2 * gap);
    final trailing = base.length - first - count;
    return ChartViewport(
      barWidth: higher ? unit * ratio : unit,
      scrollBars: higher ? trailing / ratio : trailing - gap,
    );
  }
}

final class Ep40MtfLayout extends StatefulWidget {
  const Ep40MtfLayout({super.key, required this.symbol, required this.interval,
    required this.fixture, required this.current, required this.retired});

  final TradeSymbol symbol;
  final String interval;
  final PreviewFixture fixture;
  final bool Function() current;
  final Future<void> retired;

  static bool supports(TradeSymbol symbol, String interval, PreviewFixture? source) {
    final minutes = preview34Timeframes[interval];
    return symbol.admittedPublicSpotFeed && _frames.containsKey(minutes) &&
        source != null && source.symbol == 'BINANCE:${symbol.code}' &&
        source.timeframe == '$minutes' && source.script == null &&
        source.feeds.isEmpty && source.candles.isNotEmpty &&
        source.candles.length <= preview34ClosedCandleLimit;
  }

  @override
  State<Ep40MtfLayout> createState() => _Ep40MtfLayoutState();
}

enum _MtfRange { all, center, latest }

class _Ep40MtfLayoutState extends State<Ep40MtfLayout> {
  static const _storage = FlutterSecureStorage();
  final _available = <int, Ep40MtfSeries>{};
  final _baseScale = ChartPriceScaleMemo(), _higherScale = ChartPriceScaleMemo();
  final _basePinch = PineWitnessHorizontalScale(), _higherPinch = PineWitnessHorizontalScale();
  bool? _gestureOwner;
  bool _columns = false, _ready = false, _saving = false, _retired = false;
  bool _storageOk = true;
  String? _seen;
  late final _scope = Preview34ChartStyles.scope(widget.symbol.code, widget.interval);
  late final _key = 'tradelab-preview-mtf-v1:$_scope';
  int _higher = 0, _index = 0;
  double _first = 0, _span = 0, _start = 0, _startSpan = 0, _focus = 0;
  Ep40MtfSeries get _series => _available[_higher]!;
  bool get _owns => mounted && !_retired && widget.current();

  @override
  void initState() {
    super.initState();
    unawaited(widget.retired.then((_) {
      if (mounted) setState(() => _retired = true);
    }));
    if (!Ep40MtfLayout.supports(widget.symbol, widget.interval, widget.fixture)) return;
    final minutes = preview34Timeframes[widget.interval]!;
    try {
      for (final higher in _frames[minutes]!) {
        final series = Ep40MtfSeries.from(widget.fixture.candles, minutes, higher);
        if (series != null) _available[higher] = series;
      }
    } on FormatException {
      _available.clear();
    }
    if (_available.isNotEmpty) unawaited(_restore());
  }

  double _bounded(double count) => count.clamp(
      math.min(_series.base.length, math.max(8, _series.ratio * 2)),
      _series.base.length).toDouble();

  void _choose(int minutes, double count) {
    _higher = minutes;
    _span = _bounded(count);
    _first = _series.base.length - _span;
    _index = _series.base.length - 1;
  }

  bool get _selectedVisible {
    final x = _series.viewport(false, 1, _first, _span).chartX(
      index: _index, candleCount: _series.base.length, plotWidth: 1,
    );
    return x >= 0 && x < 1;
  }

  void _centerSelection() {
    _first = (_index + .5 - _span / 2)
        .clamp(0, _series.base.length - _span).toDouble();
  }

  void _changeFrame(int minutes) {
    if (!_owns || _gestureOwner != null || minutes == _higher) return;
    final close = _series.base[_index].closeUtcMs;
    final next = _available[minutes]!;
    final match = next.base.indexWhere((row) => row.closeUtcMs == close);
    setState(() {
      _choose(minutes, _span);
      if (match >= 0) {
        _index = match;
        _centerSelection();
      }
    });
    if (match < 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        previewLabel(context,
          'التحديد خارج الفترة المشتركة. انتقل المؤشر إلى آخر إغلاق مشترك.',
          'Selection outside the shared window. Moved to the last shared close.'),
      )));
    }
  }

  void _range(_MtfRange action) {
    if (!_owns || _gestureOwner != null) return;
    setState(() {
      switch (action) {
        case _MtfRange.all:
          _first = 0;
          _span = _series.base.length.toDouble();
        case _MtfRange.center:
          _centerSelection();
        case _MtfRange.latest:
          _choose(_higher, _span);
      }
    });
  }

  Future<void> _restore() async {
    var minutes = _available.keys.first;
    var span = 36.0;
    try {
      _seen = await SecureRecordQueue.run(_key, () => _storage.read(key: _key))
          .timeout(const Duration(seconds: 2));
      if (_seen != null) {
        if (_seen!.length > 256) throw const FormatException('Size');
        final record = jsonDecode(_seen!);
        if (record is! Map || record.length != 5 || record['v'] is! int ||
            record['v'] != 1 || record['scope'] != _scope ||
            record['minutes'] is! int || record['columns'] is! bool ||
            record['span'] is! int || record['span'] < 1 ||
            record['span'] > preview34ClosedCandleLimit ||
            !_frames[preview34Timeframes[widget.interval]]!.contains(record['minutes'])) {
          throw const FormatException('Layout');
        }
        if (_available.containsKey(record['minutes'])) minutes = record['minutes'] as int;
        span = (record['span'] as int).toDouble();
        _columns = record['columns'] as bool;
      }
    } on Object {
      _storageOk = false;
    }
    if (!_owns) return;
    setState(() {
      _choose(minutes, span);
      _ready = true;
    });
  }

  Future<void> _save() async {
    if (!_owns || !_storageOk || !_ready || _saving) return;
    final record = jsonEncode({'v': 1, 'scope': _scope, 'minutes': _higher,
      'span': _span.round(), 'columns': _columns});
    setState(() => _saving = true);
    try {
      await SecureRecordQueue.replace(_storage, _key, _seen, record, () => _owns);
      _seen = record;
    } on Object {
      _storageOk = false;
    }
    if (!mounted || !_owns) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      _storageOk ? previewLabel(context, 'حُفظ التخطيط', 'Layout saved') :
          previewLabel(context, 'تعذر الحفظ. أعد فتح التخطيط.', 'Save failed. Reopen the layout.'))));
  }

  void _move(int delta) {
    if (!_owns) return;
    setState(() {
      _index = (_index + delta).clamp(0, _series.base.length - 1).toInt();
      if (_index < _first) _first = _index.toDouble();
      if (_index + 1 > _first + _span) _first = _index + 1 - _span;
    });
  }

  Widget _pane(BuildContext context, bool higher) {
    final colors = PreviewPalette.of(context);
    final series = _series;
    final rows = higher ? series.upper : series.base;
    final candles = higher ? series.upperPrices : series.lowerPrices;
    final selected = higher ? series.upperIndex(_index) : _index;
    final candle = selected == null ? null : candles[selected];
    final frame = higher ? '${_higher}m' : widget.interval;
    final id = higher ? 'higher' : 'base';
    final values = !_selectedVisible
        ? previewLabel(context, 'التحديد خارج العرض', 'Selection off screen')
        : candle == null
        ? previewLabel(context, 'لا إغلاق متزامن', 'No matching close')
        : 'O ${candle.open}  H ${candle.high}  L ${candle.low}  C ${candle.close}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Changing the cursor must not resize the price plot when a matching
      // close appears. Long numeric labels remain reachable on narrow panes.
      SingleChildScrollView(scrollDirection: Axis.horizontal,
        child: Text('$frame · $values', key: Key('mtf-$id-values'),
            textDirection: TextDirection.ltr, maxLines: 1,
            strutStyle: const StrutStyle(fontSize: 12, height: 1.6, forceStrutHeight: true),
            style: TextStyle(fontSize: 12, color: colors.ink))),
      Expanded(child: LayoutBuilder(builder: (context, bounds) {
        final width = bounds.maxWidth;
        if (width <= 0 || bounds.maxHeight <= 0) return const SizedBox.shrink();
        final view = series.viewport(higher, width, _first, _span);
        final memo = higher ? _higherScale : _baseScale;
        final scale = memo.valuesFor(candles, view, width, bounds.maxHeight);
        final pinch = higher ? _higherPinch : _basePinch;
        final cursor = selected == null ? null : view.chartX(
            index: selected, candleCount: rows.length, plotWidth: width);
        void inspect(double x) {
          if (!_owns || !identical(series, _series) || _gestureOwner != null) return;
          final hit = view.indexAt(x: x, plotWidth: width, candleCount: rows.length);
          if (hit == null) return;
          final next = higher ? (hit + 1) * series.ratio - 1 : hit;
          if (_index != next) setState(() => _index = next);
        }
        return GestureDetector(
          key: Key('mtf-$id-chart'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => inspect(d.localPosition.dx),
          onLongPressStart: (d) => inspect(d.localPosition.dx),
          onLongPressMoveUpdate: (d) => inspect(d.localPosition.dx),
          onScaleStart: (d) {
            if (!_owns || _gestureOwner != null) return;
            _gestureOwner = higher;
            pinch.rebase();
            pinch.update(d.pointerCount);
            _start = _first;
            _startSpan = _span;
            _focus = d.localFocalPoint.dx / width;
          },
          onScaleUpdate: (d) {
            if (!_owns || !identical(series, _series) || _gestureOwner != higher ||
                !d.localFocalPoint.dx.isFinite) {
              return;
            }
            final zoom = pinch.update(d.pointerCount, trackpadScale: d.horizontalScale);
            final gap = (series.ratio - 1) / 2;
            final anchor = _start + _focus * (_startSpan + 2 * gap);
            final span = _bounded((_startSpan + 2 * gap) / zoom - 2 * gap);
            final first = (anchor - (d.localFocalPoint.dx / width) * (span + 2 * gap))
                .clamp(0, series.base.length - span).toDouble();
            if ((span - _span).abs() < 1e-9 && (first - _first).abs() < 1e-9) return;
            setState(() {
              _span = span;
              _first = first;
            });
          },
          onScaleEnd: (_) {
            if (_gestureOwner == higher) _gestureOwner = null;
          },
          child: Listener(
            onPointerDown: (e) => pinch.track(e.pointer, e.localPosition.dx),
            onPointerMove: (e) => pinch.track(e.pointer, e.localPosition.dx),
            onPointerUp: (e) => pinch.release(e.pointer),
            onPointerCancel: (e) => pinch.release(e.pointer),
            child: Stack(fit: StackFit.expand, children: [
              RepaintBoundary(child: CustomPaint(
                painter: PineWorkspaceCandlePainter(candles, view, scale,
                    const Color(0xff089981), const Color(0xfff23645)))),
              if (cursor != null && cursor >= 0 && cursor < width)
                Positioned(left: cursor, width: 1, top: 0, bottom: 0,
                    child: ColoredBox(key: Key('mtf-$id-cursor'), color: colors.accent)),
            ]),
          ),
        );
      })),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final unavailable = !_owns || _available.isEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(widget.symbol.code, textDirection: TextDirection.ltr),
        actions: [
          if (!unavailable && _ready) ...[
            IconButton(key: const Key('mtf-toggle'),
                tooltip: l('تغيير التقسيم', 'Toggle split'),
                icon: Icon(_columns ? Icons.view_agenda_outlined : Icons.view_column_outlined),
                onPressed: () => setState(() => _columns = !_columns)),
            IconButton(key: const Key('mtf-save'), tooltip: l('حفظ التخطيط', 'Save layout'),
                icon: const Icon(Icons.bookmark_border),
                onPressed: !_storageOk || _saving ? null : _save),
            PopupMenuButton<_MtfRange>(
              key: const Key('mtf-navigation'),
              tooltip: l('نطاق العرض المشترك', 'Shared chart range'),
              icon: const Icon(Icons.zoom_out_map),
              onSelected: _range,
              itemBuilder: (_) => [
                PopupMenuItem(key: const Key('mtf-fit-all'), value: _MtfRange.all,
                    child: Text(l('عرض الفترة كاملة', 'Fit full range'))),
                PopupMenuItem(key: const Key('mtf-center'), value: _MtfRange.center,
                    child: Text(l('توسيط التحديد', 'Center selection'))),
                PopupMenuItem(key: const Key('mtf-latest'), value: _MtfRange.latest,
                    child: Text(l('آخر إغلاق مشترك', 'Last shared close'))),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(child: unavailable
          ? Center(child: Text(l('لا توجد نافذة مغلقة متصلة كافية.', 'No complete shared window.')))
          : !_ready ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, bounds) {
              final columns = _columns || bounds.maxHeight < 350;
              final close = DateTime.fromMillisecondsSinceEpoch(
                  _series.base[_index].closeUtcMs, isUtc: true).toIso8601String();
              return SingleChildScrollView(child: SizedBox(
                height: math.max(340.0, bounds.maxHeight),
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SingleChildScrollView(scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final minutes in _available.keys)
                          PreviewAction(key: ValueKey('mtf-frame-$minutes'),
                            showLabel: true, label: '${minutes}m', selected: _higher == minutes,
                            onPressed: () => _changeFrame(minutes)),
                      ])),
                    Text(l('لقطة ثابتة · الإطار الأكبر مجمّع من شموع مكتملة',
                        'Frozen snapshot · higher frame from complete candles'),
                        style: const TextStyle(fontSize: 11), maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    if (!_storageOk)
                      Text(l('تعذّر استخدام التخزين المحلي', 'Local storage unavailable')),
                    Expanded(child: Flex(
                      key: const Key('mtf-split'),
                      direction: columns ? Axis.horizontal : Axis.vertical,
                      children: [
                        Expanded(child: _pane(context, false)),
                        const SizedBox(width: 8, height: 8),
                        Expanded(child: _pane(context, true)),
                      ],
                    )),
                    Directionality(textDirection: TextDirection.ltr,
                      child: Row(children: [
                        IconButton(key: const Key('mtf-previous'),
                            tooltip: l('الإغلاق السابق', 'Previous close'),
                            onPressed: _index == 0 ? null : () => _move(-1),
                            icon: const Icon(Icons.chevron_left)),
                        Expanded(child: FittedBox(fit: BoxFit.scaleDown,
                          child: Text('${close.substring(0, 16).replaceFirst('T', ' ')} UTC',
                              key: const Key('mtf-close')))),
                        IconButton(key: const Key('mtf-next'),
                            tooltip: l('الإغلاق التالي', 'Next close'),
                            onPressed: _index == _series.base.length - 1 ? null : () => _move(1),
                            icon: const Icon(Icons.chevron_right)),
                      ])),
                  ]),
                ),
              ));
            })),
    );
  }
}
