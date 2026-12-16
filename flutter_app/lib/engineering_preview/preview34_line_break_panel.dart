import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/confirmed_line_break.dart';
import '../data/causal_market_event_tape.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_close_kagi.dart';
import '../pine_runtime/pine_close_line_break.dart';
import 'preview34_ui.dart';
import 'preview34_event_gap_ledger.dart';
import 'preview34_event_witness_navigation.dart';
import 'preview34_event_axis_pinch.dart';
import 'preview34_kagi_panel.dart';
import 'preview34_kagi_preferences.dart';
import 'preview34_line_break_preferences.dart';
import 'preview34_point_figure_panel.dart';
import 'preview34_point_figure_preferences.dart';

enum Preview34HistoricalEventKind { lineBreak, kagi, pointAndFigure }

/// Isolated chart mode: no source-time gestures, Pine or trading actions.
class Preview34HistoricalEventRoute extends StatelessWidget {
  const Preview34HistoricalEventRoute({
    super.key,
    required this.symbol,
    required this.interval,
    required this.source,
    this.kind = Preview34HistoricalEventKind.lineBreak,
    this.kagiPreset = preview34DefaultKagiPreset,
    this.kagiSavedZoom = Preview34KagiPresets.defaultZoom,
    this.onKagiZoomCommitted,
    this.onKagiPresetCommitted,
    this.kagiWitness,
    this.onKagiWitnessCommitted,
    this.lineBreakPreset = preview34DefaultLineBreakPreset,
    this.onLineBreakPresetCommitted,
    this.pointFigurePreset = preview34DefaultPointFigurePreset,
    this.onPointFigurePresetCommitted,
    this.inlineExit,
    this.canLocateCandle,
    this.onLocateCandle,
  });

  final String symbol, interval;
  final Preview34HistoricalEventKind kind;
  final Preview34KagiPreset kagiPreset;
  final int kagiSavedZoom;
  final ValueChanged<int>? onKagiZoomCommitted;
  final ValueChanged<Preview34KagiPreset>? onKagiPresetCommitted;
  final KagiRawWitness? kagiWitness;
  final ValueChanged<KagiRawWitness>? onKagiWitnessCommitted;
  final Preview34LineBreakPreset lineBreakPreset;
  final ValueChanged<Preview34LineBreakPreset>? onLineBreakPresetCommitted;
  final Preview34PointFigurePreset pointFigurePreset;
  final ValueChanged<Preview34PointFigurePreset>? onPointFigurePresetCommitted;
  final VoidCallback? inlineExit;
  final bool Function(PineChartCandle)? canLocateCandle;
  final ValueChanged<PineChartCandle>? onLocateCandle;
  final List<PineChartCandle> source;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final (id, title) = switch (kind) {
      Preview34HistoricalEventKind.lineBreak => (
          'line-break',
          l('كسر الخط · $interval', 'Line Break · $interval'),
        ),
      Preview34HistoricalEventKind.kagi => (
          'kagi',
          l('كاغي · $interval', 'Kagi · $interval'),
        ),
      Preview34HistoricalEventKind.pointAndFigure => (
          'point-figure',
          l('النقطة والشكل · $interval', 'Point & Figure · $interval'),
        ),
    };
    final layout = LayoutBuilder(
      builder: (context, box) {
        return Column(
          children: [
            Row(
              children: [
                SizedBox(
                  width: 52,
                  child: PreviewAction(
                    key: Key('preview34-$id-exit'),
                    label: l('عودة للشارت', 'Back to chart'),
                    icon: Icons.arrow_back,
                    onPressed: inlineExit ?? () => Navigator.pop(context),
                  ),
                ),
                Expanded(
                  child: Text(
                    title,
                    key: Key('preview34-$id-mode'),
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (kind == Preview34HistoricalEventKind.pointAndFigure)
                      Preview34PointFigurePanel(
                        symbol: symbol,
                        source: source,
                        height: math.max(235, box.maxHeight - 386),
                        preset: pointFigurePreset,
                        onPresetCommitted: onPointFigurePresetCommitted,
                        canLocateCandle: canLocateCandle,
                        onLocateCandle: onLocateCandle,
                      )
                    else if (kind == Preview34HistoricalEventKind.kagi)
                      Preview34KagiPanel(
                        symbol: symbol,
                        interval: interval,
                        preset: kagiPreset,
                        savedZoom: kagiSavedZoom,
                        onZoomCommitted: onKagiZoomCommitted,
                        onPresetCommitted: onKagiPresetCommitted,
                        witness: kagiWitness,
                        onWitnessCommitted: onKagiWitnessCommitted,
                        canLocateCandle: canLocateCandle,
                        onLocateCandle: onLocateCandle,
                        source: source,
                        height: math.max(235, box.maxHeight - 360),
                      )
                    else
                      Preview34LineBreakPanel(
                        symbol: symbol,
                        source: source,
                        plotHeight: math.max(235, box.maxHeight - 368),
                        preset: lineBreakPreset,
                        onPresetCommitted: onLineBreakPresetCommitted,
                        canLocateCandle: canLocateCandle,
                        onLocateCandle: onLocateCandle,
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Text(
                        l(
                          'نافذة تاريخية مغلقة للعرض فقط. لا تتوفر أوامر التداول أو Pine أو الرسومات أو Replay هنا.',
                          'Read-only closed history. Orders, Pine, drawings and Replay are unavailable here.',
                        ),
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
    if (inlineExit != null) return layout;
    return Scaffold(body: SafeArea(child: layout));
  }
}

/// Separate event-axis preview. Its indices never enter strategy, trade,
/// drawing or Replay controls belonging to the source-time chart.
class Preview34LineBreakPanel extends StatefulWidget {
  const Preview34LineBreakPanel({
    super.key,
    required this.symbol,
    required this.source,
    this.revealedSourceCount,
    this.plotHeight = 235,
    this.preset = preview34DefaultLineBreakPreset,
    this.onPresetCommitted,
    this.canLocateCandle,
    this.onLocateCandle,
  });
  final String symbol;
  final List<PineChartCandle> source;
  final int? revealedSourceCount;
  final double plotHeight;
  final Preview34LineBreakPreset preset;
  final ValueChanged<Preview34LineBreakPreset>? onPresetCommitted;
  final bool Function(PineChartCandle)? canLocateCandle;
  final ValueChanged<PineChartCandle>? onLocateCandle;

  @override
  State<Preview34LineBreakPanel> createState() => _LineBreakPanelState();
}

class _LineBreakPanelState extends State<Preview34LineBreakPanel> {
  static const _visibleBudget = 480;
  static const _zoomSteps = Preview34LineBreakPresets.zoomSteps;
  final _scroll = ScrollController();
  late int _zoom;
  double _pixels = 0;

  void _moved() {
    if (!mounted ||
        !_scroll.hasClients ||
        (_pixels - _scroll.offset).abs() < .5) return;
    setState(() => _pixels = _scroll.offset);
  }

  @override
  void dispose() {
    _scroll.removeListener(_moved);
    _scroll.dispose();
    super.dispose();
  }

  void _setZoom(int next, int selectedIndex) {
    _changeZoom(next);
    _center(selectedIndex);
  }

  void _changeZoom(int next) {
    if (next == _zoom) return;
    setState(() => _zoom = next);
    _remember();
  }

  void _remember() {
    if (_model != null) {
      widget.onPresetCommitted?.call((lookback: _lookback, zoom: _zoom));
    }
  }

  void _center(int selectedIndex) {
    final next = _zoom, lookback = _lookback, shown = _shown;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _zoom != next ||
          _lookback != lookback ||
          !identical(_shown, shown)) return;
      final pos = _scroll.position;
      if (_shown.isEmpty) return;
      final step = math.max(
        _zoomSteps[next],
        pos.viewportDimension / _shown.length,
      );
      final fromLatest = (_shown.length - selectedIndex - .5) * step;
      final offset = (fromLatest - pos.viewportDimension / 2).clamp(
        0.0,
        pos.maxScrollExtent,
      );
      _scroll.jumpTo(offset);
    });
  }

  late int _lookback;
  int _firstEvent = 0;
  bool _followRevealedTail = true;
  bool _showOriginalCandle = false;
  MarketEventAddress? _selected, _inspected;
  PineCloseLineBreak? _model;
  List<PriceBreakLine> _shown = const [];

  @override
  void initState() {
    super.initState();
    final preset = widget.preset;
    _lookback = Preview34LineBreakPresets.lookbacks.contains(preset.lookback)
        ? preset.lookback
        : preview34DefaultLineBreakPreset.lookback;
    _zoom = preset.zoom.clamp(0, _zoomSteps.length - 1);
    _project();
    _scroll.addListener(_moved);
  }

  @override
  void didUpdateWidget(covariant Preview34LineBreakPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source) ||
        oldWidget.symbol != widget.symbol ||
        oldWidget.revealedSourceCount != widget.revealedSourceCount) {
      if (!identical(oldWidget.source, widget.source) ||
          oldWidget.symbol != widget.symbol) {
        _inspected = _selected = null;
        _followRevealedTail = true;
        _showOriginalCandle = false;
      } else if ((widget.revealedSourceCount ?? widget.source.length) <
          (oldWidget.revealedSourceCount ?? oldWidget.source.length)) {
        // Rewind leaves the inspector on the last valid witness instead of
        // jumping on resume. A fresh untouched view still follows new bars.
        _followRevealedTail = false;
      }
      _project();
    }
  }

  void _project() {
    final previous = _inspected ?? (_followRevealedTail ? null : _selected);
    _selected = null;
    try {
      final revealed = widget.revealedSourceCount ?? widget.source.length;
      final model = PineCloseLineBreak.fromRevealed(
        widget.source,
        revealed,
        linesToCompare: _lookback,
        maxLines: math.max(1, revealed),
      );
      _model = model;
      final tape = model.tape;
      final visible = tape.visibleCount(revealed);
      _firstEvent = math.max(0, visible - _visibleBudget);
      _shown = tape.events.sublist(_firstEvent, visible);
      if (previous != null) {
        final exact = tape.addressForSource(
          sourceOrdinal: previous.sourceOrdinal,
          sourceUtcMs: previous.sourceUtcMs,
          intraSourceOrdinal: previous.intraSourceOrdinal,
          revealedSourceCount: revealed,
        );
        final resolved = exact == null
            ? null
            : tape.resolve(exact, revealedSourceCount: revealed);
        if (resolved != null && resolved.eventIndex >= _firstEvent) {
          _selected = exact;
        }
      }
      if (_inspected == null && _selected == null) {
        _selected = tape.addressAt(visible - 1, revealedSourceCount: revealed);
      }
    } on FormatException {
      _model = null;
      _shown = const [];
    } on RangeError {
      _model = null;
      _shown = const [];
    }
  }

  void _inspect(int visibleIndex, {bool center = false}) {
    final tape = _model?.tape;
    if (tape == null || visibleIndex < 0 || visibleIndex >= _shown.length) {
      return;
    }
    final exact = tape.addressAt(
      _firstEvent + visibleIndex,
      revealedSourceCount: tape.source.length,
    );
    if (exact == null) return;
    setState(() => _inspected = _selected = exact);
    if (center) _center(visibleIndex);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final model = _model;
    final address = _selected;
    final tape = model?.tape;
    final resolved = tape == null || address == null
        ? null
        : tape.resolve(address, revealedSourceCount: tape.source.length);
    final selection = resolved?.display;
    final source = resolved?.market;
    final selectedIndex =
        resolved == null ? -1 : resolved.eventIndex - _firstEvent;
    final height = widget.plotHeight;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.symbol,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              color: p.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            l(
              'خطوط محسوبة من الإغلاقات المؤكدة، لا أسعار تنفيذ. يبدأ الحساب من جديد عند الفجوات.',
              'Synthetic lines from confirmed closes, not execution prices. Gaps restart the calculation.',
            ),
            style: TextStyle(color: p.muted, fontSize: 13),
          ),
          Preview34EventGapLedger(
            key: ValueKey(('line-break-gaps', widget.symbol, widget.source)),
            kind: 'line-break',
            ledger: model?.gapLedger,
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 4,
            children: [
              for (final n in Preview34LineBreakPresets.lookbacks)
                SizedBox(
                  width: 67,
                  child: PreviewAction(
                    key: Key('preview34-line-break-lookback-$n'),
                    label: l(
                      n == 1 ? 'خط واحد' : '$n خطوط',
                      n == 1 ? '1 line' : '$n lines',
                    ),
                    showLabel: true,
                    selected: _lookback == n,
                    onPressed: () => setState(() {
                      _lookback = n;
                      _project();
                      _remember();
                      final exact = _selected;
                      final tape = _model?.tape;
                      if (_inspected != null && exact != null && tape != null) {
                        final restored = tape.resolve(
                          exact,
                          revealedSourceCount: tape.source.length,
                        );
                        if (restored != null)
                          _center(restored.eventIndex - _firstEvent);
                      }
                    }),
                  ),
                ),
            ],
          ),
          if (_shown.isEmpty)
            Text(
              model == null
                  ? l('تعذر التحقق من النافذة.', 'Window verification failed.')
                  : l(
                      'لم يتجاوز السعر حدود أي خط.',
                      'No line breaks in this confirmed window.',
                    ),
            )
          else ...[
            Row(
              children: [
                for (final (delta, glyph, ar, en) in const [
                  (-1, '-', 'تصغير الخطوط', 'Zoom out'),
                  (1, '+', 'تكبير الخطوط', 'Zoom in'),
                ])
                  SizedBox(
                    width: 48,
                    child: PreviewAction(
                      key: Key('preview34-line-break-zoom-$delta'),
                      visibleLabel: glyph,
                      showLabel: true,
                      label: l(ar, en),
                      onPressed: _zoom + delta >= 0 &&
                              _zoom + delta < _zoomSteps.length
                          ? () => _setZoom(
                                _zoom + delta,
                                selectedIndex >= 0
                                    ? selectedIndex
                                    : _shown.length - 1,
                              )
                          : null,
                    ),
                  ),
                Expanded(
                  child: Text(
                    l('تكبير محور الأحداث', 'Event-axis zoom'),
                    style: TextStyle(color: p.muted),
                  ),
                ),
              ],
            ),
            Text(
              l(
                'عرض ${_shown.length} من ${model!.lines.length} خطًا',
                'Showing ${_shown.length} of ${model.lines.length} lines',
              ),
              style: TextStyle(color: p.muted),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: height,
              child: LayoutBuilder(
                builder: (context, bounds) {
                  const axisWidth = 65.0;
                  final viewport = math.max(1.0, bounds.maxWidth - axisWidth);
                  final step = math.max(
                    _zoomSteps[_zoom],
                    viewport / _shown.length,
                  );
                  final total = _shown.length * step;
                  final left = (total - viewport - _pixels).clamp(
                    0.0,
                    math.max(0.0, total - viewport),
                  );
                  final first = (left / step).floor().clamp(
                        0,
                        _shown.length - 1,
                      );
                  final end = ((left + viewport) / step).ceil().clamp(
                        first + 1,
                        _shown.length,
                      );
                  var low = _shown[first].low, high = _shown[first].high;
                  for (var i = first + 1; i < end; i++) {
                    low = math.min(low, _shown[i].low);
                    high = math.max(high, _shown[i].high);
                  }
                  final middle = low + (high - low) / 2;
                  double y(double value) =>
                      18 + (height - 54) * (high - value) / (high - low);
                  return Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      children: [
                        Expanded(
                          child: Preview34EventAxisPinch(
                            controller: _scroll,
                            eventCount: _shown.length,
                            projection: _shown,
                            zoom: _zoom,
                            steps: _zoomSteps,
                            onZoom: _changeZoom,
                            builder: (_, physics, suppressTap) =>
                                SingleChildScrollView(
                              physics: physics,
                              key: const Key(
                                'preview34-line-break-event-scroll',
                              ),
                              controller: _scroll,
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: GestureDetector(
                                onTapUp: (event) {
                                  if (suppressTap()) return;
                                  final offset =
                                      (event.localPosition.dx / step).floor();
                                  _inspect(offset);
                                },
                                child: CustomPaint(
                                  key: const Key(
                                    'preview34-line-break-event-plot',
                                  ),
                                  size: Size(total, height),
                                  painter: _Lines(
                                    _shown,
                                    selectedIndex,
                                    step,
                                    y,
                                    p.accent,
                                    p.line,
                                    p.muted,
                                    first,
                                    end,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          key: const Key('preview34-line-break-visible-axis'),
                          height: height,
                          width: axisWidth,
                          child: Stack(
                            children: [
                              for (final (name, value) in [
                                ('high', high),
                                ('mid', middle),
                                ('low', low),
                              ])
                                Positioned(
                                  top: y(value) - 7,
                                  left: 4,
                                  right: 0,
                                  height: 14,
                                  child: Text(
                                    value.toStringAsPrecision(7),
                                    key: Key('preview34-line-break-axis-$name'),
                                    textDirection: TextDirection.ltr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: p.muted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            if (selection == null)
              Text(
                l(
                  'لم يُنتج الإغلاق المحدد خطًا في الإعداد الحالي.',
                  'The inspected close has no line in this setting.',
                ),
                key: const Key('preview34-line-break-inspection-unavailable'),
              )
            else ...[
              Text(
                l(
                  'الخط المحسوب: من \u2066${selection.open}\u2069 '
                  'إلى \u2066${selection.close}\u2069',
                  'Synthetic line: ${selection.open} to ${selection.close}',
                ),
                key: const Key('preview34-line-break-selection'),
                style: TextStyle(color: p.ink),
              ),
              Text(
                l(
                  'إغلاق السوق الأصلي: ${source!.candle.close}',
                  'Original market close: ${source.candle.close}',
                ),
                key: const Key('preview34-line-break-market-close'),
              ),
              Text(
                DateTime.fromMillisecondsSinceEpoch(
                  source.closeUtcMs,
                  isUtc: true,
                ).toIso8601String(),
                textDirection: TextDirection.ltr,
                key: const Key('preview34-line-break-source-time'),
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ],
            if (source != null && source.confirmed) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('preview34-line-break-source-details'),
                  onPressed: () => setState(
                    () => _showOriginalCandle = !_showOriginalCandle,
                  ),
                  icon: Icon(
                    _showOriginalCandle ? Icons.expand_less : Icons.expand_more,
                  ),
                  label: Text(
                    _showOriginalCandle
                        ? l('طي شمعة السوق الأصلية', 'Hide original candle')
                        : l('عرض شمعة السوق الأصلية', 'Inspect original candle'),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: p.ink,
                    minimumSize: const Size(44, 44),
                  ),
                ),
              ),
              if (_showOriginalCandle)
                _OriginalLineBreakCandle(candle: source),
              if (widget.onLocateCandle != null &&
                  widget.canLocateCandle?.call(source) == true)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const Key('preview34-line-break-locate-candle'),
                    onPressed: () => widget.onLocateCandle!(source),
                    icon: const Icon(Icons.my_location),
                    label: Text(l('حدّدها على شارت الشموع',
                        'Locate on candle chart')),
                    style: TextButton.styleFrom(
                      foregroundColor: p.ink,
                      minimumSize: const Size(44, 44),
                    ),
                  ),
                ),
            ],
            Preview34EventWitnessNavigation(
              prefix: 'preview34-line-break',
              previous: selectedIndex > 0
                  ? () => _inspect(selectedIndex - 1, center: true)
                  : null,
              next: selectedIndex >= 0 && selectedIndex + 1 < _shown.length
                  ? () => _inspect(selectedIndex + 1, center: true)
                  : null,
              latest: () => _inspect(_shown.length - 1, center: true),
            ),
          ],
        ],
      ),
    );
  }
}

/// The exact confirmed market candle that caused the selected synthetic line.
class _OriginalLineBreakCandle extends StatelessWidget {
  const _OriginalLineBreakCandle({required this.candle});

  final PineChartCandle candle;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String utc(int millis) =>
        DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
            .toIso8601String();
    final prices = candle.candle;
    final fields = [
      ('open', l('الافتتاح', 'Open'), prices.open),
      ('high', l('الأعلى', 'High'), prices.high),
      ('low', l('الأدنى', 'Low'), prices.low),
      ('close', l('الإغلاق', 'Close'), prices.close),
    ];
    final p = PreviewPalette.of(context);
    return Column(
      key: const Key('preview34-line-break-original-candle'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l('افتتاح الشمعة المؤكدة (UTC)', 'Confirmed candle open (UTC)'),
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
        Text(
          utc(candle.openUtcMs),
          key: const Key('preview34-line-break-source-open-time'),
          textDirection: TextDirection.ltr,
          style: TextStyle(color: p.ink, fontSize: 12),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final (id, label, price) in fields)
                Text(
                  '$label: \u2066$price\u2069',
                  key: Key('preview34-line-break-original-$id'),
                  style: TextStyle(color: p.ink, fontSize: 12),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Lines extends CustomPainter {
  const _Lines(
    this.lines,
    this.index,
    this.step,
    this.y,
    this.accent,
    this.grid,
    this.label,
    this.first,
    this.end,
  );
  final List<PriceBreakLine> lines;
  final int index, first, end;
  final double step;
  final double Function(double) y;
  final Color accent, grid, label;

  @override
  void paint(Canvas canvas, Size size) {
    for (final offset in [18.0, (size.height - 18) / 2, size.height - 36]) {
      canvas.drawLine(
        Offset(0, offset),
        Offset(size.width, offset),
        Paint()..color = grid,
      );
    }
    if (index >= first && index < end) {
      final x = (index + .5) * step;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height - 20),
        Paint()..color = accent,
      );
      final selectedY = y(lines[index].close);
      canvas.drawLine(
        Offset(0, selectedY),
        Offset(size.width, selectedY),
        Paint()..color = accent.withValues(alpha: .45),
      );
    }
    for (var i = first; i < end; i++) {
      final line = lines[i];
      if (i > 0 && lines[i - 1].segment != line.segment) {
        final x = i * step;
        final stroke = Paint()..color = label.withValues(alpha: .65);
        for (var y = 0.0; y < size.height - 20; y += 7) {
          canvas.drawLine(
            Offset(x, y),
            Offset(x, math.min(y + 4, size.height - 20)),
            stroke,
          );
        }
      }
      final inset = math.max(4.0, step * .2);
      final left = i * step + inset;
      canvas.drawRect(
        Rect.fromLTRB(
          left,
          y(line.high),
          left + step - 2 * inset,
          math.max(y(line.high) + 1, y(line.low)),
        ),
        Paint()
          ..color =
              line.rising ? const Color(0xff089981) : const Color(0xfff23645),
      );
      if ((lines.length - i - 1) % (60 / step).ceil() == 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(
          line.sourceCloseUtcMs,
          isUtc: true,
        );
        String two(int v) => v.toString().padLeft(2, '0');
        final text = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: '${two(date.hour)}:${two(date.minute)}',
            style: TextStyle(
              color: label,
              fontSize: 10,
              fontFamily: 'sans-serif',
            ),
          ),
        )..layout();
        text.paint(
          canvas,
          Offset(
            math.max(0, math.min(left, size.width - text.width)),
            size.height - 18,
          ),
        );
        text.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Lines old) =>
      first != old.first ||
      end != old.end ||
      old.lines != lines ||
      old.index != index ||
      old.step != step ||
      old.y != y ||
      old.accent != accent ||
      old.grid != grid ||
      old.label != label;
}
