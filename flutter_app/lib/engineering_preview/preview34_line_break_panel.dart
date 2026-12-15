import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/confirmed_line_break.dart';
import '../data/causal_market_event_tape.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_close_line_break.dart';
import 'preview34_ui.dart';

/// Separate event-axis preview. Its indices never enter strategy, trade,
/// drawing or Replay controls belonging to the source-time chart.
class Preview34LineBreakPanel extends StatefulWidget {
  const Preview34LineBreakPanel(
      {super.key,
      required this.symbol,
      required this.source,
      this.revealedSourceCount});
  final String symbol;
  final List<PineChartCandle> source;
  final int? revealedSourceCount;

  @override
  State<Preview34LineBreakPanel> createState() => _LineBreakPanelState();
}

class _LineBreakPanelState extends State<Preview34LineBreakPanel> {
  static const _visibleBudget = 480;
  static const _height = 235.0;
  static const _step = 21.0;
  int _lookback = 3, _firstEvent = 0;
  MarketEventAddress? _selected;
  PineCloseLineBreak? _model;
  List<PriceBreakLine> _shown = const [];

  @override
  void initState() {
    super.initState();
    _project();
  }

  @override
  void didUpdateWidget(covariant Preview34LineBreakPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source) ||
        oldWidget.symbol != widget.symbol ||
        oldWidget.revealedSourceCount != widget.revealedSourceCount) {
      if (!identical(oldWidget.source, widget.source) ||
          oldWidget.symbol != widget.symbol) {
        _selected = null;
      }
      _project();
    }
  }

  void _project() {
    final previous = _selected;
    _selected = null;
    try {
      final revealed = widget.revealedSourceCount ?? widget.source.length;
      final model = PineCloseLineBreak.fromRevealed(widget.source, revealed,
          linesToCompare: _lookback, maxLines: math.max(1, revealed));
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
            revealedSourceCount: revealed);
        final resolved = exact == null
            ? null
            : tape.resolve(exact, revealedSourceCount: revealed);
        if (resolved != null && resolved.eventIndex >= _firstEvent)
          _selected = exact;
      }
      _selected ??= tape.addressAt(visible - 1, revealedSourceCount: revealed);
    } on FormatException {
      _model = null;
      _shown = const [];
    } on RangeError {
      _model = null;
      _shown = const [];
    }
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
        resolved == null ? 0 : resolved.eventIndex - _firstEvent;
    final low =
        _shown.fold(double.infinity, (n, line) => math.min(n, line.low));
    final high = _shown.fold(
        double.negativeInfinity, (n, line) => math.max(n, line.high));
    double y(double value) =>
        18 + (_height - 54) * (high - value) / (high - low);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.symbol,
            textDirection: TextDirection.ltr,
            style: TextStyle(
                color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
        Text(
            l('خطوط محسوبة من أسعار الإغلاق المؤكدة، وليست أسعار تنفيذ.',
                'Synthetic lines from confirmed closes, not execution prices.'),
            style: TextStyle(color: p.muted, fontSize: 13)),
        const SizedBox(height: 5),
        Wrap(spacing: 4, children: [
          for (final n in const [1, 2, 3, 5])
            SizedBox(
                width: 67,
                child: PreviewAction(
                    key: Key('preview34-line-break-lookback-$n'),
                    label: l(n == 1 ? 'خط واحد' : '$n خطوط',
                        n == 1 ? '1 line' : '$n lines'),
                    showLabel: true,
                    selected: _lookback == n,
                    onPressed: () => setState(() {
                          _lookback = n;
                          _project();
                        }))),
        ]),
        if (selection == null)
          Text(model == null
              ? l('تعذر التحقق من النافذة.', 'Window verification failed.')
              : l('لم يتجاوز السعر حدود أي خط.',
                  'No line breaks in this confirmed window.'))
        else ...[
          Text(
              l('عرض ${_shown.length} من ${model!.lines.length} خطًا',
                  'Showing ${_shown.length} of ${model.lines.length} lines'),
              style: TextStyle(color: p.muted)),
          const SizedBox(height: 6),
          SizedBox(
            height: _height,
            child: Row(children: [
              Expanded(child: LayoutBuilder(builder: (context, box) {
                final step = math.max(_step, box.maxWidth / _shown.length);
                return Directionality(
                  textDirection: TextDirection.ltr,
                  child: SingleChildScrollView(
                    key: const Key('preview34-line-break-event-scroll'),
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: GestureDetector(
                      onTapDown: (event) => setState(() {
                        final offset = (event.localPosition.dx / step).floor();
                        if (offset >= 0 && offset < _shown.length) {
                          _selected = model.tape.addressAt(
                              _firstEvent + offset,
                              revealedSourceCount: model.tape.source.length);
                        }
                      }),
                      child: CustomPaint(
                        key: const Key('preview34-line-break-event-plot'),
                        size: Size(_shown.length * step, _height),
                        painter: _Lines(_shown, selectedIndex, step, y,
                            p.accent, p.line, p.muted),
                      ),
                    ),
                  ),
                );
              })),
              SizedBox(
                  width: 55,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (final v in [high, (low + high) / 2, low])
                        Text(v.toStringAsPrecision(6),
                            textDirection: TextDirection.ltr,
                            style: TextStyle(fontSize: 10, color: p.muted)),
                    ],
                  )),
            ]),
          ),
          const SizedBox(height: 6),
          Text(
              l('الخط المحسوب: ${selection.open} ← ${selection.close}',
                  'Synthetic line: ${selection.open} to ${selection.close}'),
              key: const Key('preview34-line-break-selection'),
              style: TextStyle(color: p.ink)),
          Text(
              l('إغلاق السوق الأصلي: ${source!.candle.close}',
                  'Original market close: ${source.candle.close}'),
              key: const Key('preview34-line-break-market-close')),
          Text(
              DateTime.fromMillisecondsSinceEpoch(source.closeUtcMs,
                      isUtc: true)
                  .toIso8601String(),
              textDirection: TextDirection.ltr,
              key: const Key('preview34-line-break-source-time'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        ],
      ]),
    );
  }
}

class _Lines extends CustomPainter {
  const _Lines(this.lines, this.index, this.step, this.y, this.accent,
      this.grid, this.label);
  final List<PriceBreakLine> lines;
  final int index;
  final double step;
  final double Function(double) y;
  final Color accent, grid, label;

  @override
  void paint(Canvas canvas, Size size) {
    for (final offset in [18.0, 109.0, 199.0]) {
      canvas.drawLine(
          Offset(0, offset), Offset(size.width, offset), Paint()..color = grid);
    }
    final x = (index + .5) * step;
    canvas.drawLine(
        Offset(x, 0), Offset(x, size.height - 20), Paint()..color = accent);
    final selectedY = y(lines[index].close);
    canvas.drawLine(Offset(0, selectedY), Offset(size.width, selectedY),
        Paint()..color = accent.withValues(alpha: .45));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final inset = math.max(4.0, step * .2);
      final left = i * step + inset;
      canvas.drawRect(
          Rect.fromLTRB(left, y(line.high), left + step - 2 * inset,
              math.max(y(line.high) + 1, y(line.low))),
          Paint()
            ..color = line.rising
                ? const Color(0xff089981)
                : const Color(0xfff23645));
      if ((lines.length - i - 1) % 7 == 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(line.sourceCloseUtcMs,
            isUtc: true);
        String two(int v) => v.toString().padLeft(2, '0');
        final text = TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
                text: '${two(date.hour)}:${two(date.minute)}',
                style: TextStyle(
                    color: label, fontSize: 10, fontFamily: 'sans-serif')))
          ..layout();
        text.paint(
            canvas,
            Offset(math.max(0, math.min(left, size.width - text.width)),
                size.height - 18));
        text.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Lines old) =>
      old.lines != lines ||
      old.index != index ||
      old.step != step ||
      old.y != y ||
      old.accent != accent ||
      old.grid != grid ||
      old.label != label;
}
