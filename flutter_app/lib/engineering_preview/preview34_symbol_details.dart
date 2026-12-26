import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_ui.dart';

/// Immutable read-only snapshot of the chart's admitted raw candle. No
/// requests, forming quotes, synthetic prices or daily stats are inferred.
class Preview34SymbolDetails extends StatelessWidget {
  const Preview34SymbolDetails({
    super.key,
    required this.symbol,
    required this.interval,
    required this.closed,
    required this.replay,
    required this.syntheticDisplay,
    this.canLocate,
  });

  final TradeSymbol symbol;
  final String interval;
  final PineChartCandle? closed;
  final bool replay;
  final bool syntheticDisplay;
  final bool Function()? canLocate;

  static String _number(double value) {
    final text = value.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  static String _utc(int ms) {
    final date = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    final iso = date.toIso8601String();
    return '${iso.substring(0, 10)} ${iso.substring(11, 19)} UTC';
  }

  PineChartCandle? get _admitted {
    final bar = closed;
    if (bar == null ||
        !bar.confirmed ||
        bar.openUtcMs < 0 ||
        bar.closeUtcMs <= bar.openUtcMs ||
        bar.closeUtcMs > 253402300799999) {
      return null;
    }
    final c = bar.candle;
    final volume = c.sourceVolume;
    if (!c.open.isFinite ||
        !c.high.isFinite ||
        !c.low.isFinite ||
        !c.close.isFinite ||
        (symbol.source == TradeSource.binance && c.low <= 0) ||
        c.high < c.low ||
        c.open < c.low ||
        c.open > c.high ||
        c.close < c.low ||
        c.close > c.high ||
        (volume != null && (!volume.isFinite || volume < 0))) {
      return null;
    }
    return bar;
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final spot = symbol.source == TradeSource.binance;
    final admitted = _admitted;
    final candle = admitted?.candle;
    // Compute only from the same admitted close. Partial candles, 24h
    // tickers and synthetic display values are deliberately excluded.
    final change = candle != null && candle.open > 0
        ? (candle.close - candle.open) / candle.open * 100 : null;
    final span = candle == null ? null : candle.high - candle.low;
    final position = candle != null && span != null && span.isFinite && span > 0
        ? (candle.close - candle.low) / span * 100 : null;
    String percent(double n) {
      if (n == 0) return '0%';
      if (n.abs() < .01) return '${n.toStringAsExponential(2)}%';
      return '${n.toStringAsFixed(2)}%';
    }
    final venue = spot ? 'Binance Spot' : 'cTrader';
    final volume = candle?.sourceVolume;
    Widget row(String label, String value, {String? key, bool ltr = true}) =>
        _SymbolDetailRow(label, value, valueKey: key, ltr: ltr);
    final compact = MediaQuery.sizeOf(context).width < 280 ||
        MediaQuery.textScalerOf(context).scale(16) > 23;
    final range = admitted == null || candle == null
        ? null
        : _CandleRangeInspector(
            key: ValueKey((
              symbol.source,
              symbol.code,
              interval,
              admitted.openUtcMs,
              admitted.closeUtcMs,
              candle.open,
              candle.high,
              candle.low,
              candle.close
            )),
            candle: candle,
            compact: compact,
          );
    final provenance = Text(
      syntheticDisplay
          ? l('الأسعار أدناه أصلية؛ ليست أسعار Heikin Ashi المحسوبة.',
              'Raw market prices below, not calculated Heikin Ashi prices.')
          : l('لقطة من الشارت، وليست تسعيرًا مباشرًا.',
              'Chart snapshot, not a live quote.'),
      style: TextStyle(color: p.muted, fontSize: 12, height: 1.34),
    );
    return Scaffold(
      key: const Key('preview34-symbol-details-route'),
      backgroundColor: p.surface,
      body: SafeArea(
        child: Column(
          children: [
            PreviewChromeBar(
              titleControl: Row(
                children: [
                  PreviewAction(
                    key: const Key('preview34-symbol-details-back'),
                    label: l('رجوع إلى الشارت', 'Back to chart'),
                    icon: Icons.arrow_back,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: PreviewHeading(
                      size: PreviewHeadingSize.panel,
                      title: l('تفاصيل الرمز', 'Symbol details'),
                    ),
                  ),
                ],
              ),
              title: l('تفاصيل الرمز', 'Symbol details'),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 24),
                children: [
                  Text(
                    symbol.code,
                    key: const Key('preview34-symbol-details-identity'),
                    textDirection: TextDirection.ltr,
                    textAlign: Directionality.of(context) == TextDirection.rtl
                        ? TextAlign.right
                        : TextAlign.left,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 25,
                      fontWeight: FontWeight.w700,
                      height: 1.16,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (compact && range != null) ...[
                    range,
                    provenance,
                    const SizedBox(height: 7),
                  ],
                  if (candle != null)
                    row(l('الإغلاق الأصلي', 'Raw market close'),
                        _number(candle.close),
                        key: 'preview34-symbol-details-raw-close'),
                  row(l('المصدر', 'Source'), venue),
                  row(l('الفريم', 'Timeframe'), interval),
                  if (symbol.brokerCategory case final category?)
                    row(l('فئة الوسيط', 'Broker category'), category,
                        ltr: false),
                    if (canLocate != null)
                      PreviewRow(
                        key: const Key('preview34-symbol-details-locate'),
                        title: l('حدّد هذه الشمعة على الشارت',
                            'Locate this candle on chart'),
                        subtitle: l('موضع الشمعة المغلقة نفسها، دون طلب بيانات.',
                            'This exact closed candle, with no data request.'),
                        onTap: () {
                          if (canLocate?.call() != true) {
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              SnackBar(content: Text(l(
                                'تغيّر الشارت؛ لم تُحدّد أي شمعة أخرى.',
                                'The chart changed; no other candle was selected.'))),
                            );
                            return;
                          }
                          Navigator.of(context).pop(true);
                        },
                      ),
                  const SizedBox(height: 18),
                  PreviewHeading(
                      title: replay
                          ? l('آخر شمعة كشفها Replay',
                              'Last revealed Replay candle')
                          : l('آخر شمعة مغلقة في الشارت',
                              'Last closed chart candle')),
                  const SizedBox(height: 7),
                  if (!compact || range == null) provenance,
                  const SizedBox(height: 9),
                  if (admitted case final bar? when candle != null) ...[
                    if (!compact) range!,
                    row(l('وقت الفتح', 'Opened'), _utc(bar.openUtcMs)),
                    row(l('وقت الإغلاق', 'Closed'), _utc(bar.closeUtcMs),
                        key: 'preview34-symbol-details-closed'),
                    row(l('الفتح', 'Open'), _number(candle.open)),
                    row(l('الأعلى', 'High'), _number(candle.high)),
                    row(l('الأدنى', 'Low'), _number(candle.low)),
                    row(
                        spot
                            ? l('حجم الأصل الأساسي', 'Base asset volume')
                            : l('عدد نبضات الوسيط', 'Broker tick count'),
                        volume == null
                            ? l('غير متاح', 'Unavailable')
                            : _number(volume),
                        ltr: volume != null,
                        key: 'preview34-symbol-details-volume'),
                    if (change != null && change.isFinite)
                      row(l('تغيّر الشمعة من الفتح', 'Candle change from open'),
                          percent(change), key: 'ep40-symbol-change'),
                    if (position != null && position.isFinite)
                      row(l('موقع الإغلاق من أدنى سعر إلى أعلاه',
                          'Close within low–high range'),
                          percent(position), key: 'ep40-symbol-position'),
                  ] else
                    Text(
                      l('لا توجد شمعة مؤكدة لهذا السياق.',
                          'No confirmed candle in this context.'),
                      key: const Key('preview34-symbol-details-unavailable'),
                      style: TextStyle(color: p.muted, fontSize: 14),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _CandlePoint { open, high, low, close }

class _CandleRangeInspector extends StatefulWidget {
  const _CandleRangeInspector(
      {super.key, required this.candle, required this.compact});
  final TradeCandle candle;
  final bool compact;

  @override
  State<_CandleRangeInspector> createState() => _CandleRangeState();
}

class _CandleRangeState extends State<_CandleRangeInspector> {
  var _selected = _CandlePoint.close;

  double _value(_CandlePoint point) => switch (point) {
        _CandlePoint.open => widget.candle.open,
        _CandlePoint.high => widget.candle.high,
        _CandlePoint.low => widget.candle.low,
        _CandlePoint.close => widget.candle.close,
      };

  String _label(BuildContext context, _CandlePoint point) => switch (point) {
        _CandlePoint.open => previewLabel(context, 'فتح', 'Open'),
        _CandlePoint.high => previewLabel(context, 'أعلى', 'High'),
        _CandlePoint.low => previewLabel(context, 'أدنى', 'Low'),
        _CandlePoint.close => previewLabel(context, 'إغلاق', 'Close'),
      };

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final candle = widget.candle;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final flat = candle.high == candle.low;
    final body = candle.close == candle.open
        ? p.muted
        : candle.close > candle.open
            ? (dark ? const Color(0xff57d1a9) : const Color(0xff00775f))
            : (dark ? const Color(0xffff8e95) : const Color(0xffb72336));
    String l(String ar, String en) => previewLabel(context, ar, en);
    String number(double v) => Preview34SymbolDetails._number(v);
    final activePrice = number(_value(_selected));
    final controls = Wrap(
      spacing: 5,
      children: [
        for (final point in _CandlePoint.values)
          PreviewTapRegion(
            key: Key('preview34-symbol-range-${point.name}'),
            label: _label(context, point),
            value: number(_value(point)),
            selected: _selected == point,
            onTap: () => setState(() => _selected = point),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(_label(context, point),
                        style: TextStyle(
                            color: _selected == point ? p.accent : p.ink,
                            fontWeight: _selected == point
                                ? FontWeight.w700
                                : FontWeight.w500,
                            fontSize: 11)),
                    const SizedBox(height: 4),
                    SizedBox(
                        width: 18,
                        height: 2,
                        child: ColoredBox(
                            color: _selected == point
                                ? p.accent
                                : Colors.transparent)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    return Container(
      key: const Key('preview34-symbol-range'),
      padding: const EdgeInsets.all(11),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: p.layer,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l('نطاق الشمعة', 'Candle range'),
              style: TextStyle(
                  color: p.ink, fontWeight: FontWeight.w700, fontSize: 13)),
          if (widget.compact) controls,
          const SizedBox(height: 3),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(_label(context, _selected),
                  style: TextStyle(color: p.muted, fontSize: 12)),
              Text(activePrice,
                  key: const Key('preview34-symbol-range-value'),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                      color: p.ink,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
          const SizedBox(height: 3),
          ExcludeSemantics(
            child: SizedBox(
              width: double.infinity,
              height: 32,
              child: CustomPaint(
                key: const Key('preview34-symbol-range-rail'),
                painter: _RawCandleRail(candle, _value(_selected), p, body),
              ),
            ),
          ),
          if (flat)
            Text(l('سعر واحد لجميع القيم', 'All four prices are equal'),
                style: TextStyle(color: p.muted, fontSize: 12))
          else
            Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                        child: Text(number(candle.low),
                            softWrap: true,
                            style: TextStyle(color: p.muted, fontSize: 11))),
                    const SizedBox(width: 8),
                    Flexible(
                        child: Text(number(candle.high),
                            textAlign: TextAlign.end,
                            softWrap: true,
                            style: TextStyle(color: p.muted, fontSize: 11))),
                  ],
                )),
          const SizedBox(height: 6),
          if (!widget.compact) controls,
        ],
      ),
    );
  }
}

class _RawCandleRail extends CustomPainter {
  const _RawCandleRail(this.candle, this.selected, this.palette, this.body);

  final TradeCandle candle;
  final double selected;
  final PreviewPalette palette;
  final Color body;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 7.0;
    if (size.width < 2 * inset) return;
    final low = candle.low, high = candle.high;
    final extent = high - low;
    double x(double price) {
      if (high == low) return size.width / 2;
      final fraction = extent.isFinite
          ? (price - low) / extent
          : (price / 2 - low / 2) / (high / 2 - low / 2);
      return inset + (size.width - 2 * inset) * fraction.clamp(0.0, 1.0);
    }

    final center = size.height / 2;
    final stroke = Paint()..strokeCap = StrokeCap.round;
    if (high != low) {
      canvas.drawLine(
          Offset(x(low), center),
          Offset(x(high), center),
          stroke
            ..color = palette.muted
            ..strokeWidth = 2);
      canvas.drawLine(
          Offset(x(candle.open), center),
          Offset(x(candle.close), center),
          stroke
            ..color = body
            ..strokeWidth = 6);
    }
    final point = Offset(x(selected), center);
    canvas.drawCircle(point, 6, Paint()..color = palette.accent);
    canvas.drawCircle(point, 3, Paint()..color = palette.layer);
  }

  @override
  bool shouldRepaint(_RawCandleRail old) =>
      old.candle != candle ||
      old.selected != selected ||
      old.palette != palette ||
      old.body != body;
}

class _SymbolDetailRow extends StatelessWidget {
  const _SymbolDetailRow(this.label, this.value,
      {required this.valueKey, required this.ltr});
  final String label, value;
  final String? valueKey;
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line, width: .65)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
                child: Text(label,
                    style:
                        TextStyle(color: p.muted, fontSize: 12, height: 1.25))),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  value,
                  key: valueKey == null ? null : Key(valueKey!),
                  textDirection: ltr ? TextDirection.ltr : null,
                  textAlign: Directionality.of(context) == TextDirection.rtl
                      ? TextAlign.left
                      : TextAlign.right,
                  style: TextStyle(
                      color: p.ink,
                      fontSize: 13,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
