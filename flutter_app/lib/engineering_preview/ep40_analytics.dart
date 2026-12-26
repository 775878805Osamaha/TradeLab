import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chart/chart_price_text_formatter.dart';
import '../data/tradelab_data.dart';
import '../pine_runtime/pine_viewport_gesture_pane.dart';
import 'ep40_market.dart';
import 'preview34_ui.dart';

enum Ep40Anchor { high, low, peakTicks, utcOpen, priorUtcOpen }

enum Ep40StudyStatus { ready, history, invalid, gap, ticks }

/// Latest snapshot as of a selected close. An extreme may move at a later
/// close. Never project that new selection back into an earlier snapshot.
final class Ep40AnchorStudy {
  const Ep40AnchorStudy._(
    this.status, {
    this.startMs,
    this.asOfMs,
    this.closes = const [],
    this.fit,
  });

  final Ep40StudyStatus status;
  final int? startMs, asOfMs;
  final List<double> closes;
  final PineAnchoredVwapFit? fit;
  double? get value => fit?.value;

  /// [through] is inclusive. Rows after that index are never inspected.
  /// UTC anchors require the exact midnight bucket and a complete grid.
  static Ep40AnchorStudy compute(
    List<Ep40Candle> history,
    String period,
    Ep40Anchor mode, {
    required int through,
    required int nowUtcMs,
    int lookback = 20,
    bool closeOnly = false,
  }) {
    const invalid = Ep40AnchorStudy._(Ep40StudyStatus.invalid);
    const short = Ep40AnchorStudy._(Ep40StudyStatus.history);
    const missing = Ep40AnchorStudy._(Ep40StudyStatus.ticks);
    final minutes = ep40PeriodMinutes[period];
    if (minutes == null || lookback < 2 || lookback > 500) return invalid;
    if (through < 0 || through >= history.length) return short;
    final width = minutes * Duration.millisecondsPerMinute;
    const day = Duration.millisecondsPerDay;
    final last = history[through].timestamp;
    if (last <= 0 ||
        last > 8640000000000000 - width ||
        last % width != 0 ||
        last > nowUtcMs - width) {
      return invalid;
    }
    final timed = mode == Ep40Anchor.utcOpen || mode == Ep40Anchor.priorUtcOpen;
    final midnight = last - last % day -
        (mode == Ep40Anchor.priorUtcOpen ? day : 0);
    final count = timed ? (last - midnight) ~/ width + 1 : lookback;
    final first = through + 1 - count;
    if (first < 0 || count > PineAnchoredVwapFit.maxSamples) return short;
    var chosen = first;
    final times = <int>[];
    final rows = <TradeCandle>[];
    for (var i = first; i <= through; i++) {
      final item = history[i];
      if (!item.valid || item.timestamp % width != 0) return invalid;
      if (item.timestamp != last - (through - i) * width) {
        return const Ep40AnchorStudy._(Ep40StudyStatus.gap);
      }
      final ticks = item.ticks;
      if (mode == Ep40Anchor.peakTicks && ticks == null) return missing;
      final best = history[chosen];
      // Equal extrema deliberately select the most recent closed bar.
      final select = switch (mode) {
        Ep40Anchor.high => item.high >= best.high,
        Ep40Anchor.low => item.low <= best.low,
        Ep40Anchor.peakTicks => ticks! >= best.ticks!,
        Ep40Anchor.utcOpen || Ep40Anchor.priorUtcOpen => false,
      };
      if (select) chosen = i;
      times.add(item.timestamp);
      rows.add(TradeCandle(item.open, item.high, item.low, item.close,
          sourceVolume: ticks?.toDouble()));
    }
    final anchor = (openUtcMs: history[chosen].timestamp, price: history[chosen].close);
    final drawing = PineWitnessTrend(
      anchor,
      anchor,
      kind: PineWitnessDrawingKind.anchoredVwap,
      anchoredVwapSource: closeOnly
          ? PineAnchoredVwapSource.close
          : PineAnchoredVwapSource.hlc3,
    );
    // Reuse Pine's compensated accumulator and gap handling. cTrader volume
    // is a count of price ticks. No order size or trade volume is inferred.
    final fit = PineAnchoredVwapFit.compute(drawing, times, rows, intervalMs: width);
    if (fit == null) return invalid;
    if (fit.status == PineAnchoredVwapStatus.noTrades ||
        fit.status == PineAnchoredVwapStatus.missingVolume) {
      return missing;
    }
    if (fit.status != PineAnchoredVwapStatus.complete ||
        fit.end != rows.length - 1 ||
        fit.value == null ||
        !fit.value!.isFinite ||
        fit.value! <= 0) {
      return invalid;
    }
    return Ep40AnchorStudy._(
      Ep40StudyStatus.ready,
      startMs: anchor.openUtcMs,
      asOfMs: last + width,
      closes: List.unmodifiable(rows.map((bar) => bar.close)),
      fit: fit,
    );
  }
}

/// Receives a single authenticated symbol's closed broker history only.
class Ep40Analytics extends StatefulWidget {
  const Ep40Analytics({
    super.key,
    required this.history,
    required this.period,
    required this.arabic,
  });
  final List<Ep40Candle> history;
  final String period;
  final bool arabic;

  @override
  State<Ep40Analytics> createState() => _Ep40AnalyticsState();
}

class _Ep40AnalyticsState extends State<Ep40Analytics> {
  Ep40Anchor _mode = Ep40Anchor.high;
  int _lookback = 20;
  bool _close = false;
  int? _pinned;

  @override
  void didUpdateWidget(Ep40Analytics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.period != oldWidget.period) _pinned = null;
  }

  String tr(String en, String ar) => widget.arabic ? ar : en;

  String _name(Ep40Anchor anchor) => switch (anchor) {
        Ep40Anchor.high => tr('Highest high', 'أعلى قمة'),
        Ep40Anchor.low => tr('Lowest low', 'أدنى قاع'),
        Ep40Anchor.peakTicks => tr('Most ticks', 'أكثر التحديثات'),
        Ep40Anchor.utcOpen => tr('Day open', 'بداية اليوم'),
        Ep40Anchor.priorUtcOpen => tr('Prior day open', 'بداية اليوم السابق'),
      };

  String _time(int time) => DateTime.fromMillisecondsSinceEpoch(time, isUtc: true)
      .toIso8601String().substring(0, 16).replaceFirst('T', ' ');

  String _price(double n) => ChartPriceTextFormatter.syntheticPrice(
      double.parse(n.toStringAsPrecision(9)));

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final rows = widget.history;
    final index = _pinned == null
        ? rows.length - 1
        : rows.lastIndexWhere((bar) => bar.timestamp == _pinned);
    final study = Ep40AnchorStudy.compute(
      rows,
      widget.period,
      _mode,
      through: index,
      nowUtcMs: DateTime.now().millisecondsSinceEpoch,
      lookback: _lookback,
      closeOnly: _close,
    );
    final timed = _mode == Ep40Anchor.utcOpen || _mode == Ep40Anchor.priorUtcOpen;
    final fit = study.fit;
    final title = tr('Auto anchor · tick VWAP', 'ارتكاز تلقائي · متوسط مرجّح بالتحديثات');
    return Directionality(
      textDirection: widget.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: Column(
        key: const Key('ep40-analytics'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PreviewHeading(
            title: title,
            subtitle: tr(
              'Closed bars only. Weights are broker tick counts. Day boundaries use UTC.',
              'شموع مغلقة فقط. الوزن بعدد تحديثات سعر الوسيط. بداية اليوم بتوقيت UTC.',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            for (final mode in Ep40Anchor.values)
              ChoiceChip(
                key: Key('ep40-anchor-${mode.name}'),
                label: Text(_name(mode)),
                selected: mode == _mode,
                onSelected: (_) => setState(() => _mode = mode),
              ),
          ]),
          Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (!timed) ...[
              Text(tr('Bars', 'الشموع')),
              for (final n in [20, 50, 100])
                ChoiceChip(
                  key: Key('ep40-bars-$n'),
                  label: Text('$n'),
                  selected: n == _lookback,
                  onSelected: (_) => setState(() => _lookback = n),
                ),
            ],
            for (final close in [false, true])
              ChoiceChip(
                key: Key(close ? 'ep40-close-source' : 'ep40-hlc3-source'),
                label: Text(close ? tr('Close', 'الإغلاق') : 'HLC3'),
                selected: _close == close,
                onSelected: (_) => setState(() => _close = close),
              ),
          ]),
          const SizedBox(height: 8),
          if (fit == null)
            Text(switch (study.status) {
              Ep40StudyStatus.history => tr('More closed history needed', 'يلزم سجل أطول من الشموع المغلقة'),
              Ep40StudyStatus.gap => tr('Gap in the selected window', 'فجوة في الفترة المحددة'),
              Ep40StudyStatus.ticks => tr('Tick counts unavailable or zero', 'عدد التحديثات غير متاح أو يساوي صفراً'),
              _ => tr('Unconfirmed candles', 'شموع غير مؤكدة'),
            }, key: const Key('ep40-anchor-unavailable'))
          else ...[
            Wrap(spacing: 14, runSpacing: 4, children: [
              Text('VWAP  ${_price(fit.value!)}',
                  key: const Key('ep40-anchor-value'),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: p.accent, fontWeight: FontWeight.w700)),
              Text('${tr('Close', 'الإغلاق')}  ${_price(study.closes.last)}',
                  style: TextStyle(color: p.muted)),
            ]),
            const SizedBox(height: 10),
            RepaintBoundary(
              child: CustomPaint(
                painter: _AnchorPlot(study, p),
                child: const SizedBox(height: 90, width: double.infinity),
              ),
            ),
            const SizedBox(height: 8),
            Text('${tr('Anchor', 'الارتكاز')}  ${_time(study.startMs!)} UTC'),
            Text('${tr('As of', 'حتى إغلاق')}  ${_time(study.asOfMs!)} UTC',
                key: const Key('ep40-as-of')),
          ],
          if (rows.length > 1 && index >= 0)
            Slider(
              key: const Key('ep40-replay-close'),
              label: '${index + 1} / ${rows.length}',
              semanticFormatterCallback: (n) => '${n.round() + 1} / ${rows.length}',
              value: index.toDouble(),
              max: (rows.length - 1).toDouble(),
              divisions: rows.length - 1,
              onChanged: (value) => setState(() {
                final next = value.round();
                _pinned = next == rows.length - 1 ? null : rows[next].timestamp;
              }),
            ),
          if (_pinned != null)
            TextButton(
              key: const Key('ep40-replay-latest'),
              onPressed: () => setState(() => _pinned = null),
              child: Text(tr('Return to latest close', 'العودة لآخر إغلاق')),
            )
          else if (rows.length > 1)
            Text(tr('Slide to replay anchor selection at an earlier close.',
                'حرّك المؤشر لمراجعة اختيار نقطة الارتكاز عند إغلاق سابق.'),
                style: TextStyle(color: p.muted)),
        ],
      ),
    );
  }
}

class _AnchorPlot extends CustomPainter {
  _AnchorPlot(this.study, this.palette);
  final Ep40AnchorStudy study;
  final PreviewPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 8 || size.height < 8) return;
    final fit = study.fit!;
    final points = [...study.closes, ...fit.prices.whereType<double>()];
    final lo = points.reduce(math.min);
    final hi = points.reduce(math.max);
    final step = (size.width - 8) / math.max(1, study.closes.length - 1);
    Offset at(int i, double v) => Offset(4 + step * i,
        hi == lo ? size.height / 2 : 4 + (size.height - 8) * ((hi - v) / (hi - lo)));
    final pen = Paint()..color = palette.line;
    final x = 4 + step * fit.anchor;
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    void trace(List<double?> values, int offset, Color color, double width) {
      pen
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width;
      final path = Path();
      Offset? last;
      for (var i = 0; i < values.length; i++) {
        final v = values[i];
        if (v == null) continue;
        final point = at(i + offset, v);
        if (last == null) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
        last = point;
      }
      canvas.drawPath(path, pen);
      pen.style = PaintingStyle.fill;
      if (last != null) canvas.drawCircle(last, width + 1, pen);
    }
    trace(study.closes, 0, palette.muted, 1);
    trace(fit.prices, fit.anchor, palette.accent, 2);
  }

  @override
  bool shouldRepaint(_AnchorPlot oldDelegate) =>
      oldDelegate.study != study || oldDelegate.palette != palette;
}
