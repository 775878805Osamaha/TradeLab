import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_closed_candles.dart';
import 'preview34_history_target.dart';
import 'preview34_ui.dart';
import 'preview_fixture.dart';

export 'preview34_history_target.dart'
    show Preview34HistoryTarget, preview34SupportsHistoryJump;

Future<Preview34HistoryTarget?> showPreview34HistoryJump(
  BuildContext context, {
  required String interval,
  DateTime Function()? clock,
}) {
  var input = '';
  final now = clock ?? DateTime.now;
  return showPreviewPanel<Preview34HistoryTarget>(
    context,
    previewLabel(context, 'الانتقال إلى تاريخ UTC', 'Go to UTC date'),
    StatefulBuilder(builder: (panel, update) {
      final selected = Preview34HistoryTarget.parse(
        input,
        interval: interval,
        nowUtc: now(),
      );
      final locale = previewLabel;
      final normalized = selected == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(selected.openUtcMs, isUtc: true)
              .toIso8601String()
              .substring(0, 16)
              .replaceFirst('T', ' ');
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('preview34-history-date-input'),
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.datetime,
              textInputAction: TextInputAction.go,
              decoration: const InputDecoration(labelText: 'YYYY-MM-DD  HH:mm'),
              onChanged: (value) => update(() => input = value),
              onSubmitted: (_) {
                final valid = Preview34HistoryTarget.parse(
                  input,
                  interval: interval,
                  nowUtc: now(),
                );
                if (valid != null) Navigator.pop(panel, valid);
              },
            ),
            PreviewRow(
              key: const Key('preview34-history-date-submit'),
              title: locale(
                  panel, 'فتح نافذة الشموع المغلقة', 'Open closed candles'),
              subtitle: normalized != null
                  ? '$normalized UTC · $interval'
                  : locale(
                      panel,
                      'أدخل تاريخًا سابقًا؛ الوقت اختياري بتوقيت UTC.',
                      'Enter a past date; the UTC time is optional.',
                    ),
              onTap: selected == null
                  ? null
                  : () => Navigator.pop(panel, selected),
            ),
          ],
        ),
      );
    }),
    compact: true,
    fitContent: true,
  );
}

/// A public Binance adaptation, never a local/private import. The owner
/// still fences its symbol/interval/request generation before committing.
Future<PreviewFixture> loadPreview34BinanceHistoryJump(
  TradeSymbol symbol,
  String interval,
  Preview34ClosedCandles api,
  Preview34HistoryTarget target, {
  PreviewFixture? current,
  DateTime Function()? clock,
}) async {
  final now = (clock ?? DateTime.now)();
  if (!preview34SupportsHistoryJump(symbol, interval) ||
      target.interval != interval ||
      target.closeUtcMs > now.millisecondsSinceEpoch) {
    throw const FormatException('Unverified Preview history target');
  }
  final publicId = 'BINANCE:${symbol.code}';
  final pineTimeframe =
      interval == '1D' ? '1D' : '${target.durationMs ~/ 60000}';

  List<PineChartCandle>? rows;
  // Only the owner-admitted public snapshot may supply a local hit. Do not
  // treat a script or arbitrary fixture sharing the symbol as provider data.
  if (current != null &&
      current.symbol == publicId &&
      current.timeframe == pineTimeframe &&
      current.script == null &&
      current.feeds.isEmpty &&
      current.candles.length <= preview34ClosedCandleLimit) {
    final index = current.candles.indexWhere((bar) =>
        bar.openUtcMs == target.openUtcMs &&
        bar.closeUtcMs == target.closeUtcMs);
    if (index >= 0) {
      rows =
          List<PineChartCandle>.unmodifiable(current.candles.take(index + 1));
    }
  }
  rows ??= List<PineChartCandle>.unmodifiable(
    (await loadPreview34DateJumpRows(
      symbol,
      interval,
      api,
      target,
      nowUtc: now,
    ))
        .map((bar) => PineChartCandle(
            bar.candle, bar.timestamp, bar.timestamp + target.durationMs)),
  );
  if (rows.isEmpty ||
      rows.length > preview34ClosedCandleLimit ||
      rows.last.openUtcMs != target.openUtcMs ||
      rows.last.closeUtcMs != target.closeUtcMs) {
    throw const FormatException('Requested historical cutoff unavailable');
  }
  for (var i = 0; i < rows.length; i++) {
    final bar = rows[i];
    if (!bar.confirmed ||
        bar.openUtcMs % target.durationMs != 0 ||
        bar.closeUtcMs - bar.openUtcMs != target.durationMs ||
        (i > 0 && rows[i - 1].closeUtcMs != bar.openUtcMs)) {
      throw const FormatException('Unverified dated candle prefix');
    }
    bar.toPineBar();
  }
  return PreviewFixture('Binance · شموع تاريخية مغلقة', publicId, pineTimeframe,
      rows, const [], null);
}
