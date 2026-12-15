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
  });

  final TradeSymbol symbol;
  final String interval;
  final PineChartCandle? closed;
  final bool replay;
  final bool syntheticDisplay;

  static String _number(double value) {
    final text = value.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  static String _utc(int ms) {
    final date = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    final iso = date.toIso8601String();
    return '${iso.substring(0, 10)} ${iso.substring(11, 19)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final spot = symbol.source == TradeSource.binance;
    final candle = closed?.candle;
    final venue = spot ? 'Binance Spot' : 'cTrader';
    final volume = candle?.sourceVolume;
    Widget row(String label, String value, {String? key, bool ltr = true}) =>
        _SymbolDetailRow(label, value, valueKey: key, ltr: ltr);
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
                  if (candle != null)
                    row(l('الإغلاق الأصلي', 'Raw market close'),
                        _number(candle.close),
                        key: 'preview34-symbol-details-raw-close'),
                  row(l('المصدر', 'Source'), venue),
                  row(l('الفريم', 'Timeframe'), interval),
                  if (symbol.brokerCategory case final category?)
                    row(l('فئة الوسيط', 'Broker category'), category,
                        ltr: false),
                  const SizedBox(height: 18),
                  PreviewHeading(
                      title: replay
                          ? l('آخر شمعة كشفها Replay',
                              'Last revealed Replay candle')
                          : l('آخر شمعة مغلقة في الشارت',
                              'Last closed chart candle')),
                  const SizedBox(height: 7),
                  Text(
                    syntheticDisplay
                        ? l('الأسعار أدناه أصلية؛ ليست أسعار Heikin Ashi المحسوبة.',
                            'Raw market prices below, not calculated Heikin Ashi prices.')
                        : l('لقطة من الشارت، وليست تسعيرًا مباشرًا.',
                            'Chart snapshot, not a live quote.'),
                    style:
                        TextStyle(color: p.muted, fontSize: 12, height: 1.34),
                  ),
                  const SizedBox(height: 9),
                  if (closed case final bar? when candle != null) ...[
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
