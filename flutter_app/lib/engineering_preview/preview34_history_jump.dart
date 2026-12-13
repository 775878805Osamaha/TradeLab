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
  final _hours = TextEditingController();
  final _minutes = TextEditingController();
  String? _timeError;

  void _setDraft(String value) {
    _input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {});
  }

  DateTime? _draft() {
    final target = Preview34HistoryTarget.parse(
      _input.text,
      interval: '1m',
      nowUtc: widget.now(),
    );
    return target == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            target.openUtcMs,
            isUtc: true,
          );
  }

  DateTime? _latest() {
    final target = Preview34HistoryTarget.parse(
      preview34HistoryPreset(interval: widget.interval, nowUtc: widget.now()) ??
          '',
      interval: widget.interval,
      nowUtc: widget.now(),
    );
    return target == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            target.openUtcMs,
            isUtc: true,
          );
  }

  Future<void> _chooseDate() async {
    final latest = _latest();
    if (latest == null) return;
    final draft = _draft() ?? latest;
    final chosen = await showPreviewPanel<DateTime>(
      context,
      previewLabel(context, 'اختيار التاريخ · UTC', 'Choose date · UTC'),
      _Preview34DateCalendar(draft: draft, latest: latest),
      compact: true,
      fitContent: true,
    );
    if (!mounted || chosen == null) return;
    final sameTime = DateTime.utc(
        chosen.year, chosen.month, chosen.day, draft.hour, draft.minute);
    final value = preview34HistoryUtcMinute(sameTime.millisecondsSinceEpoch);
    final valid = Preview34HistoryTarget.parse(
          value,
          interval: widget.interval,
          nowUtc: widget.now(),
        ) !=
        null;
    _setDraft(valid
        ? value
        : preview34HistoryUtcMinute(chosen.millisecondsSinceEpoch));
  }

  Future<void> _chooseTime() async {
    final draft = _draft() ?? _latest();
    if (draft == null) return;
    _hours.text = draft.hour.toString().padLeft(2, '0');
    _minutes.text = draft.minute.toString().padLeft(2, '0');
    _timeError = null;
    final chosen = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'اختيار الوقت · UTC', 'Choose time · UTC'),
      StatefulBuilder(builder: (panel, refresh) {
        String label(String ar, String en) => previewLabel(panel, ar, en);
        void accept() {
          final date = preview34HistoryUtcMinute(draft.millisecondsSinceEpoch)
              .substring(0, 10);
          final value =
              '$date ${_hours.text.trim().padLeft(2, '0')}:${_minutes.text.trim().padLeft(2, '0')}';
          if (_hours.text.trim().isEmpty ||
              _minutes.text.trim().isEmpty ||
              Preview34HistoryTarget.parse(value,
                      interval: widget.interval, nowUtc: widget.now()) ==
                  null) {
            refresh(() => _timeError = label(
                  'أدخل وقتًا صالحًا لشمعة مغلقة.',
                  'Enter a valid time for a closed candle.',
                ));
            return;
          }
          if (ModalRoute.of(panel)?.isCurrent == true)
            Navigator.pop(panel, value);
        }

        Widget digits(TextEditingController controller, String name, Key key) =>
            Expanded(
                child: TextField(
              key: key,
              controller: controller,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              maxLength: 2,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => accept(),
              decoration: InputDecoration(labelText: name, counterText: ''),
            ));

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                digits(_hours, label('الساعة (0–23)', 'Hour (0–23)'),
                    const Key('preview34-history-calendar-hour')),
                const SizedBox(width: 12),
                digits(_minutes, label('الدقيقة (0–59)', 'Minute (0–59)'),
                    const Key('preview34-history-calendar-minute')),
              ]),
              if (_timeError != null)
                Semantics(liveRegion: true, child: Text(_timeError!)),
              PreviewRow(
                key: const Key('preview34-history-calendar-time-accept'),
                title: label('استخدم هذا الوقت', 'Use this time'),
                onTap: accept,
              ),
            ],
          ),
        );
      }),
      compact: true,
      fitContent: true,
    );
    if (mounted && chosen != null) _setDraft(chosen);
  }

  @override
  void dispose() {
    _input.dispose();
    _hours.dispose();
    _minutes.dispose();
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
    _setDraft(value);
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
          Wrap(spacing: 8, children: [
            IntrinsicWidth(
                child: PreviewAction(
              key: const Key('preview34-history-calendar'),
              icon: Icons.calendar_today_outlined,
              label: label('التقويم', 'Calendar'),
              showLabel: true,
              onPressed: _latest() == null ? null : _chooseDate,
            )),
            IntrinsicWidth(
                child: PreviewAction(
              key: const Key('preview34-history-choose-time'),
              label: label('ضبط الوقت', 'Set time'),
              showLabel: true,
              onPressed: _latest() == null ? null : _chooseTime,
            )),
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

class _Preview34DateCalendar extends StatefulWidget {
  const _Preview34DateCalendar({required this.draft, required this.latest});

  final DateTime draft, latest;

  @override
  State<_Preview34DateCalendar> createState() => _Preview34DateCalendarState();
}

class _Preview34DateCalendarState extends State<_Preview34DateCalendar> {
  late DateTime _month;

  @override
  void initState() {
    super.initState();
    final initial =
        widget.draft.isAfter(widget.latest) ? widget.latest : widget.draft;
    _month = DateTime.utc(initial.year, initial.month);
  }

  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    final palette = PreviewPalette.of(context);
    final current = _month;
    final rows = <Widget>[];
    final start = (current.weekday % 7 - local.firstDayOfWeekIndex + 7) % 7;
    final count = DateTime.utc(current.year, current.month + 1, 0).day;
    final latestMonth = DateTime.utc(widget.latest.year, widget.latest.month);
    Widget change(int months, String ar, String en, String visible) {
      final target = DateTime.utc(current.year, current.month + months);
      return PreviewAction(
        key: ValueKey('preview34-calendar-month-$months'),
        label: previewLabel(context, ar, en),
        visibleLabel: visible,
        showLabel: true,
        onPressed: target.year > 1970 && !target.isAfter(latestMonth)
            ? () => setState(() => _month = target)
            : null,
      );
    }

    rows.add(Row(children: [
      for (var i = 0; i < 7; i++)
        Expanded(
            child: Center(
                child: Text(
          local.narrowWeekdays[(i + local.firstDayOfWeekIndex) % 7],
          style: TextStyle(color: palette.muted),
        ))),
    ]));
    for (var row = 0; row < (start + count + 6) ~/ 7; row++) {
      rows.add(Row(children: [
        for (var column = 0; column < 7; column++)
          Expanded(child: day(row * 7 + column + 1 - start, count, local)),
      ]));
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 10, 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          change(-1, 'الشهر السابق', 'Previous month',
              Directionality.of(context) == TextDirection.rtl ? '›' : '‹'),
          Expanded(
              child: Semantics(
            liveRegion: true,
            child: Text(local.formatMonthYear(current),
                key: const Key('preview34-calendar-month-label'),
                textAlign: TextAlign.center),
          )),
          change(1, 'الشهر التالي', 'Next month',
              Directionality.of(context) == TextDirection.rtl ? '‹' : '›'),
        ]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          change(-12, 'السنة السابقة', 'Previous year',
              previewLabel(context, '−١ سنة', '−1 yr')),
          change(12, 'السنة التالية', 'Next year',
              previewLabel(context, '+١ سنة', '+1 yr')),
        ]),
        ...rows,
      ]),
    );
  }

  Widget day(int number, int count, MaterialLocalizations local) {
    if (number < 1 || number > count) return const SizedBox(height: 44);
    final date = DateTime.utc(_month.year, _month.month, number);
    final selected = date.year == widget.draft.year &&
        date.month == widget.draft.month &&
        date.day == widget.draft.day;
    return PreviewAction(
      key: ValueKey(
          'preview34-calendar-day-${date.year}-${date.month}-${date.day}'),
      label: local.formatFullDate(date),
      visibleLabel: local.formatDecimal(number),
      showLabel: true,
      selected: selected,
      horizontalPadding: 0,
      onPressed: date.isAfter(widget.latest)
          ? null
          : () {
              if (ModalRoute.of(context)?.isCurrent == true)
                Navigator.pop(context, date);
            },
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
