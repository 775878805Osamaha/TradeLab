import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/binance_trade_tpo.dart';
import '../data/binance_trade_tpo_rest.dart';
import 'preview34_history_jump.dart' show showPreview34UtcCalendar;
import 'preview34_ui.dart';

typedef Preview34TpoRequest = ({int startUtcMs, int rowTicks});
typedef Preview34TpoLoader = Future<BinanceTpoRestReceipt> Function(
    Preview34TpoRequest request, bool Function() current, Future<void> abort);

/// Source-qualified scope of the pilot. Other symbols/durations stay hidden.
const preview34TpoSymbol = 'ETHUSDT';
const preview34TpoBlockMinutes = 5;
const preview34TpoPeriod = Duration(minutes: preview34TpoBlockMinutes * 2);
const _seedStart = '2025-12-01 10:00';
const _rowHeight = 40.0;
final _firstPilotDate = DateTime.utc(2017);
const _blockMs = preview34TpoBlockMinutes * Duration.millisecondsPerMinute;

String _utc(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
String _shortUtc(int ms) => _utc(ms).substring(11, 16);

int? preview34ParseTpoStart(String input) {
  final value = RegExp(r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$')
      .firstMatch(input.trim());
  if (value == null) return null;
  final year = int.parse(value[1]!), month = int.parse(value[2]!);
  final day = int.parse(value[3]!), hour = int.parse(value[4]!);
  final minute = int.parse(value[5]!);
  final dt = DateTime.utc(year, month, day, hour, minute);
  if (dt.year != year ||
      year < 2017 ||
      dt.month != month ||
      dt.day != day ||
      dt.hour != hour ||
      dt.minute != minute ||
      minute % preview34TpoBlockMinutes != 0) {
    return null;
  }
  return dt.millisecondsSinceEpoch;
}

class Preview34TpoRequestPanel extends StatefulWidget {
  const Preview34TpoRequestPanel({super.key, this.clock});
  final DateTime Function()? clock;

  @override
  State<Preview34TpoRequestPanel> createState() => _RequestState();
}

class _RequestState extends State<Preview34TpoRequestPanel> {
  final _date = TextEditingController(text: _seedStart);
  final _row = TextEditingController(text: '10');
  bool _invalid = false, _submitting = false;

  @override
  void dispose() {
    _date.dispose();
    _row.dispose();
    super.dispose();
  }

  String _ascii(String input) => String.fromCharCodes(input.runes.map((rune) {
        if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 48;
        if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 48;
        return rune;
      }));

  int get _now => (widget.clock ?? DateTime.now)().millisecondsSinceEpoch;
  int? get _draft => preview34ParseTpoStart(_ascii(_date.text));
  int get _latestClosedStart =>
      _now ~/ _blockMs * _blockMs - preview34TpoPeriod.inMilliseconds;

  void _writeUtc(int ms) {
    final value = _utc(ms).substring(0, 16).replaceFirst('T', ' ');
    _date.value = TextEditingValue(
        text: value, selection: TextSelection.collapsed(offset: value.length));
    setState(() => _invalid = false);
  }

  bool _canStart(int utc) =>
      utc >= _firstPilotDate.millisecondsSinceEpoch &&
      utc <= _latestClosedStart;

  Future<void> _chooseDay() async {
    final latest =
        DateTime.fromMillisecondsSinceEpoch(_latestClosedStart, isUtc: true);
    final selected = DateTime.fromMillisecondsSinceEpoch(
        _draft ?? _latestClosedStart,
        isUtc: true);
    final day = await showPreview34UtcCalendar(context,
        draft: selected, earliest: _firstPilotDate, latest: latest);
    if (!mounted || day == null) return;
    // Only replace the calendar day. A too-recent time remains visibly
    // unqualified rather than being silently moved to another time.
    _writeUtc(DateTime.utc(
            day.year, day.month, day.day, selected.hour, selected.minute)
        .millisecondsSinceEpoch);
  }

  Future<void> _chooseTime() async {
    final selected = DateTime.fromMillisecondsSinceEpoch(
        _draft ?? _latestClosedStart,
        isUtc: true);
    var hour = selected.hour, minute = selected.minute;
    final utc = await showPreviewPanel<int>(
        context,
        previewLabel(
            context, 'وقت بداية الفترة · UTC', 'Window start time · UTC'),
        StatefulBuilder(builder: (panel, update) {
      String l(String ar, String en) => previewLabel(panel, ar, en);
      int pick(int h, int m) =>
          DateTime.utc(selected.year, selected.month, selected.day, h, m)
              .millisecondsSinceEpoch;
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_utc(selected.millisecondsSinceEpoch).substring(0, 10),
              textDirection: TextDirection.ltr),
          Text(l('الساعة', 'Hour')),
          Directionality(
              textDirection: TextDirection.ltr,
              child: Wrap(children: [
                for (var h = 0; h < 24; h++)
                  SizedBox(
                      width: 44,
                      child: PreviewAction(
                        key: Key('preview34-tpo-hour-$h'),
                        showLabel: true,
                        horizontalPadding: 3,
                        label: h.toString().padLeft(2, '0'),
                        selected: h == hour,
                        onPressed: _canStart(pick(h, 0))
                            ? () => update(() {
                                  hour = h;
                                  if (!_canStart(pick(hour, minute)))
                                    minute = 0;
                                })
                            : null,
                      )),
              ])),
          Text(l('الدقيقة', 'Minute')),
          Directionality(
              textDirection: TextDirection.ltr,
              child: Wrap(children: [
                for (var m = 0; m < 60; m += preview34TpoBlockMinutes)
                  SizedBox(
                      width: 44,
                      child: PreviewAction(
                        key: Key('preview34-tpo-minute-$m'),
                        showLabel: true,
                        horizontalPadding: 3,
                        label: m.toString().padLeft(2, '0'),
                        selected: m == minute,
                        onPressed: _canStart(pick(hour, m))
                            ? () => update(() => minute = m)
                            : null,
                      )),
              ])),
          PreviewAction(
            key: const Key('preview34-tpo-time-use'),
            label: l('استخدم هذا الوقت', 'Use this time'),
            showLabel: true,
            onPressed: _canStart(pick(hour, minute))
                ? () => Navigator.pop(panel, pick(hour, minute))
                : null,
          ),
        ]),
      );
    }), compact: true, fitContent: true);
    if (mounted && utc != null) _writeUtc(utc);
  }

  void _submit() {
    if (_submitting || ModalRoute.of(context)?.isCurrent != true) return;
    final start = preview34ParseTpoStart(_ascii(_date.text));
    final row = int.tryParse(_ascii(_row.text).trim());
    if (start == null ||
        row == null ||
        row < 1 ||
        row > 100000 ||
        !_canStart(start)) {
      setState(() => _invalid = true);
      return;
    }
    _submitting = true;
    Navigator.pop<Preview34TpoRequest>(
        context, (startUtcMs: start, rowTicks: row));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final draft = _draft;
    final period = preview34TpoPeriod.inMilliseconds;
    Widget quick(String key, String label, VoidCallback? action) => SizedBox(
          width: 137,
          child: PreviewAction(
              key: Key('preview34-tpo-$key'),
              label: label,
              showLabel: true,
              horizontalPadding: 4,
              onPressed: action),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            l('اختبار تاريخي لـ ETHUSDT فقط: فترتان مغلقتان من 5 دقائق.',
                'Historical ETHUSDT pilot: exactly two closed 5-minute blocks.'),
            style: TextStyle(color: p.ink)),
        const SizedBox(height: 8),
        TextField(
            key: const Key('preview34-tpo-start'),
            controller: _date,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                isDense: true,
                labelText: l('بداية UTC', 'Start UTC'),
                hintText: 'YYYY-MM-DD HH:MM'),
            onChanged: (_) => setState(() => _invalid = false)),
        Wrap(spacing: 4, children: [
          quick('calendar', l('التقويم UTC', 'UTC calendar'), _chooseDay),
          quick('choose-time', l('اختيار الوقت', 'Choose time'), _chooseTime),
          quick(
              'previous-window',
              l('الفترة السابقة', 'Previous window'),
              draft != null && _canStart(draft - period)
                  ? () => _writeUtc(draft - period)
                  : null),
          quick(
              'next-window',
              l('الفترة التالية', 'Next window'),
              draft != null && _canStart(draft + period)
                  ? () => _writeUtc(draft + period)
                  : null),
          quick(
              'latest-window',
              l('آخر فترة مغلقة', 'Latest closed window'),
              _canStart(_latestClosedStart)
                  ? () => _writeUtc(_latestClosedStart)
                  : null),
          quick('example-window', l('المثال المتحقق', 'Verified example'),
              () => _writeUtc(preview34ParseTpoStart(_seedStart)!)),
        ]),
        if (draft != null && _canStart(draft)) ...[
          const SizedBox(height: 5),
          Text(l('حدود الفترتين بالتوقيت العالمي', 'UTC window boundaries'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              key: const Key('preview34-tpo-window-review'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (slot, label, utc) in [
                  ('a', 'A', draft),
                  ('b', 'B', draft + _blockMs),
                  ('end', l('النهاية', 'End'), draft + period),
                ])
                  Row(children: [
                    SizedBox(
                        width: 62,
                        child: Text(label,
                            textDirection: slot == 'end'
                                ? Directionality.of(context)
                                : TextDirection.ltr,
                            style: TextStyle(color: p.muted, fontSize: 12))),
                    const SizedBox(width: 8),
                    Text(_utc(utc).substring(0, 16).replaceFirst('T', ' '),
                        key: Key('preview34-tpo-window-$slot'),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(color: p.ink, fontSize: 12)),
                  ]),
              ],
            ),
          ),
        ],
        TextField(
            key: const Key('preview34-tpo-row-ticks'),
            controller: _row,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
                isDense: true,
                labelText: l('حركات السعر لكل صف', 'Exchange ticks per row'))),
        if (_invalid)
          Text(
              l('أدخل بداية UTC عند حدّ 5 دقائق لفترة منتهية وحجم صف موجب.',
                  'Use a closed 5-minute UTC boundary and a positive price row size.'),
              key: const Key('preview34-tpo-invalid'),
              style: TextStyle(color: p.muted)),
        const SizedBox(height: 6),
        PreviewAction(
            key: const Key('preview34-tpo-load'),
            label: l('تحقق واعرض', 'Verify and open'),
            showLabel: true,
            onPressed: _submit),
      ]),
    );
  }
}

class Preview34TpoPilot extends StatefulWidget {
  const Preview34TpoPilot({super.key, required this.receipt});
  final BinanceTpoRestReceipt receipt;

  @override
  State<Preview34TpoPilot> createState() => _TpoState();
}

class _TpoState extends State<Preview34TpoPilot> {
  final _scroll = ScrollController();
  late final List<List<BinanceTpoCell?>> _rows;
  late BinanceTpoCell _selected;
  BinanceTradeTpo get _profile => widget.receipt.profile;

  @override
  void initState() {
    super.initState();
    final profile = _profile;
    _rows = List.generate(profile.lastRow - profile.firstRow + 1,
        (_) => List<BinanceTpoCell?>.filled(profile.blockCount, null));
    for (final cell in profile.stamps) {
      _rows[profile.lastRow - cell.row][cell.block] = cell;
    }
    _selected = profile.stamps
        .reduce((a, b) => a.witnessOrdinal >= b.witnessOrdinal ? a : b);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _jumpToSelection();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jumpToSelection() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _scroll.jumpTo(((_profile.lastRow - _selected.row + .5) * _rowHeight -
            position.viewportDimension / 2)
        .clamp(0.0, position.maxScrollExtent));
  }

  String _price(int units) {
    const scale = BinanceTpoSpotAdmission.priceScale;
    final main = units ~/ scale;
    final fraction = (units % scale)
        .toString()
        .padLeft(8, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$main' : '$main.$fraction';
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final profile = _profile;
    final witness = profile.witness(_selected);
    final selectedLetter = profile.letter(_selected.block);
    final selectedStart = profile.startUtcMs + _selected.block * _blockMs;
    final selectedTime =
        '${_shortUtc(selectedStart)}–${_shortUtc(selectedStart + _blockMs)} UTC';
    return Scaffold(
        body: SafeArea(child: LayoutBuilder(builder: (context, box) {
      final tableHeight = math.max(162.0, box.maxHeight - 360);
      return Column(children: [
        Row(children: [
          SizedBox(
              width: 52,
              child: PreviewAction(
                  key: const Key('preview34-tpo-exit'),
                  label: l('عودة للشارت', 'Back to chart'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.pop(context))),
          Expanded(
              child: Text(l('فرصة السعر الزمني', 'Time Price Opportunity'),
                  key: const Key('preview34-tpo-mode'),
                  style: TextStyle(
                      color: p.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 17))),
        ]),
        Expanded(
            child: SingleChildScrollView(
                child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('BINANCE:${widget.receipt.symbol}',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
            Text(
                '${_utc(profile.startUtcMs).substring(0, 10)} · ${_shortUtc(profile.startUtcMs)}–${_shortUtc(profile.endUtcMs)} UTC',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.muted, fontSize: 12)),
            Text(
                l('${profile.stamps.length} خلية مثبتة · فترتان من 5 دقائق',
                    '${profile.stamps.length} witnessed cells · two 5-minute blocks'),
                key: const Key('preview34-tpo-coverage'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            Text(
                l('الفراغ يعني عدم رصد صفقة في ذلك النطاق.',
                    'Blank cells mean no trade was observed in that price band.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 10),
            Directionality(
                textDirection: TextDirection.ltr,
                child: Row(children: [
                  Expanded(
                      child: Text(l('نطاق السعر', 'Price band'),
                          style: TextStyle(color: p.muted, fontSize: 12))),
                  for (var block = 0; block < profile.blockCount; block++)
                    Expanded(
                        child: Text(
                            '${profile.letter(block)} · ${_shortUtc(profile.startUtcMs + block * _blockMs)}',
                            key: Key('preview34-tpo-heading-$block'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.muted, fontSize: 12))),
                ])),
            const SizedBox(height: 5),
            SizedBox(
                height: tableHeight,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: ListView.builder(
                    key: const Key('preview34-tpo-rows'),
                    controller: _scroll,
                    itemCount: _rows.length,
                    itemExtent: _rowHeight,
                    itemBuilder: (context, i) {
                      final row = profile.lastRow - i;
                      final price = profile.rowFloorUnits(row);
                      final band =
                          '${_price(price)}–${_price(price + (profile.rowTicks - 1) * profile.tickUnits)}';
                      return DecoratedBox(
                        decoration: BoxDecoration(
                            color: i.isEven ? p.layer : null,
                            border: Border(bottom: BorderSide(color: p.line))),
                        child: Row(children: [
                          Expanded(
                              child: Text(band,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      TextStyle(color: p.ink, fontSize: 11))),
                          for (final (block, cell) in _rows[i].indexed)
                            Expanded(
                                child: cell == null
                                    ? const SizedBox()
                                    : Semantics(
                                        button: true,
                                        selected: cell == _selected,
                                        label: l(
                                          'الفترة ${profile.letter(block)}، نطاق السعر $band',
                                          'Block ${profile.letter(block)}, price band $band',
                                        ),
                                        onTap: () =>
                                            setState(() => _selected = cell),
                                        child: ExcludeSemantics(
                                            child: InkWell(
                                          key: Key(
                                              'preview34-tpo-cell-$row-$block'),
                                          onTap: () =>
                                              setState(() => _selected = cell),
                                          child: Container(
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                  color: p.accent.withValues(
                                                      alpha: cell == _selected
                                                          ? .22
                                                          : .09),
                                                  border: Border(
                                                      left: BorderSide(
                                                          color: p.line))),
                                              child: Text(profile.letter(block),
                                                  style: TextStyle(
                                                      color: p.accent,
                                                      fontWeight:
                                                          FontWeight.w700))),
                                        )))),
                        ]),
                      );
                    },
                  ),
                )),
            const SizedBox(height: 8),
            Text(
                l('الخلية \u2066$selectedLetter\u2069 · سعر الصفقة: \u2066${_price(witness.priceUnits)}\u2069',
                    'Cell $selectedLetter · observed trade price: ${_price(witness.priceUnits)}'),
                key: const Key('preview34-tpo-selection')),
            Text(selectedTime,
                key: const Key('preview34-tpo-selected-block-time'),
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.muted, fontSize: 11)),
            Text(
                l('الصفقات \u2066#${witness.firstTradeId}–${witness.lastTradeId}\u2069 · تجميع \u2066#${witness.aggregateId}\u2069',
                    'Trades #${witness.firstTradeId}–${witness.lastTradeId} · aggregate #${witness.aggregateId}'),
                key: const Key('preview34-tpo-witness'),
                style: TextStyle(color: p.muted, fontSize: 11)),
            Text(_utc(witness.utcMs),
                key: const Key('preview34-tpo-witness-time'),
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.muted, fontSize: 11)),
            const SizedBox(height: 7),
            Text(
                l('عرض تاريخي فقط. لا تداول أو Pine أو Replay.',
                    'Read-only history. No orders, Pine or Replay.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
          ]),
        ))),
      ]);
    })));
  }
}
