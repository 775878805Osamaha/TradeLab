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
  return showPreviewPanel<Preview34HistoryTarget>(
    context,
    previewLabel(context, 'الانتقال إلى تاريخ UTC', 'Go to UTC date'),
    _Preview34HistoryDateForm(interval: interval, now: clock ?? DateTime.now),
    compact: true,
    fitContent: true,
  );
}

class _Preview34HistoryDateForm extends StatefulWidget {
  const _Preview34HistoryDateForm({required this.interval, required this.now});

  final String interval;
  final DateTime Function() now;

  @override
  State<_Preview34HistoryDateForm> createState() =>
      _Preview34HistoryDateFormState();
}

class _Preview34HistoryDateFormState extends State<_Preview34HistoryDateForm> {
  final _input = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _selectPreset(int days) {
    final value = preview34HistoryPreset(
      interval: widget.interval,
      nowUtc: widget.now(),
      daysAgo: days,
    );
    if (value == null) return;
    FocusScope.of(context).unfocus();
    _input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {});
  }

  void _submit() {
    if (_submitting || ModalRoute.of(context)?.isCurrent != true) return;
    final target = Preview34HistoryTarget.parse(
      _input.text,
      interval: widget.interval,
      nowUtc: widget.now(),
    );
    if (target == null) {
      setState(() {});
      return;
    }
    _submitting = true;
    Navigator.pop(context, target);
  }

  @override
  Widget build(BuildContext context) {
    final validation = Preview34HistoryTarget.validate(
      _input.text,
      interval: widget.interval,
      nowUtc: widget.now(),
    );
    final selected = validation.target;
    final palette = PreviewPalette.of(context);
    String label(String ar, String en) => previewLabel(context, ar, en);
    final guidance = switch (validation.issue) {
      Preview34HistoryInputIssue.format => label(
          'استخدم الصيغة المبينة. الوقت اختياري وبتوقيت UTC.',
          'Use the format shown. Time is optional and in UTC.'),
      Preview34HistoryInputIssue.calendar => label(
          'هذا التاريخ أو الوقت غير صالح.', 'This date or time is not valid.'),
      Preview34HistoryInputIssue.openOrFuture =>
        label('هذه الشمعة لم تُغلق بعد.', 'This candle has not closed yet.'),
      Preview34HistoryInputIssue.unsupported => label(
          'هذا الإطار الزمني غير مدعوم.', 'This timeframe is not supported.'),
      _ => label('الوقت اختياري وبتوقيت UTC.', 'Time is optional and in UTC.'),
    };

    Widget preset(int days, String name) => IntrinsicWidth(
          child: PreviewAction(
            key: ValueKey('preview34-history-date-preset-$days'),
            label: name,
            showLabel: true,
            selected: preview34HistoryPreset(
                  interval: widget.interval,
                  nowUtc: widget.now(),
                  daysAgo: days,
                ) ==
                _input.text,
            onPressed: preview34Timeframes.containsKey(widget.interval)
                ? () => _selectPreset(days)
                : null,
          ),
        );

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label('اختصارات التاريخ', 'Date shortcuts'),
              style: TextStyle(color: palette.muted)),
          Wrap(children: [
            preset(0, label('آخر شمعة مغلقة', 'Latest closed')),
            preset(1, label('قبل يوم', '1 day ago')),
            preset(7, label('قبل أسبوع', '7 days ago')),
            preset(30, label('قبل 30 يومًا', '30 days ago')),
          ]),
          TextField(
            key: const Key('preview34-history-date-input'),
            controller: _input,
            textDirection: TextDirection.ltr,
            // Some mobile datetime keyboards lack whitespace or ':'.
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            enableSuggestions: false,
            smartDashesType: SmartDashesType.disabled,
            decoration: InputDecoration(
              label: const Directionality(
                textDirection: TextDirection.ltr,
                child: Text('YYYY-MM-DD HH:mm'),
              ),
              helperText: selected == null ? guidance : null,
              helperMaxLines: 2,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  "${label('إغلاق الشمعة', 'Candle closes')}: \u2066${preview34HistoryUtcMinute(selected.closeUtcMs)} UTC\u2069",
                  key: const Key('preview34-history-date-closes'),
                  style: TextStyle(color: palette.muted),
                ),
              ),
            ),
          PreviewRow(
            key: const Key('preview34-history-date-submit'),
            title: label('فتح نافذة الشموع المغلقة', 'Open closed candles'),
            subtitle: selected == null
                ? null
                : '${preview34HistoryUtcMinute(selected.openUtcMs)} UTC · ${widget.interval}',
            onTap: selected == null ? null : _submit,
          ),
        ],
      ),
    );
  }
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
