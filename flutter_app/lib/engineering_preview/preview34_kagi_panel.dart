import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/causal_market_event_tape.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_close_kagi.dart';
import 'preview34_ui.dart';
import 'preview34_event_gap_ledger.dart';
import 'preview34_kagi_preferences.dart';
import 'preview34_event_axis_pinch.dart';

class Preview34KagiPanel extends StatefulWidget {
  const Preview34KagiPanel({
    super.key,
    required this.symbol,
    required this.source,
    required this.height,
    this.interval,
    this.preset = preview34DefaultKagiPreset,
    this.savedZoom = Preview34KagiPresets.defaultZoom,
    this.onZoomCommitted,
    this.onPresetCommitted,
    this.witness,
    this.onWitnessCommitted,
    this.canLocateCandle,
    this.onLocateCandle,
  });
  final String symbol;
  final String? interval;
  final List<PineChartCandle> source;
  final double height;
  final Preview34KagiPreset preset;
  final int savedZoom;
  final ValueChanged<int>? onZoomCommitted;
  final ValueChanged<Preview34KagiPreset>? onPresetCommitted;
  final KagiRawWitness? witness;
  final ValueChanged<KagiRawWitness>? onWitnessCommitted;
  final bool Function(PineChartCandle)? canLocateCandle;
  final ValueChanged<PineChartCandle>? onLocateCandle;

  @override
  State<Preview34KagiPanel> createState() => _KagiState();
}

enum _KagiMethod { traditional, atr, percentage }

class _KagiState extends State<Preview34KagiPanel> {
  static const _steps = Preview34KagiPresets.zoomSteps;
  final _scroll = ScrollController();
  final _input = TextEditingController(text: '1');
  double _reversal = 1;
  int? _atrLength;
  int _lastAtrLength = 14;
  int? _percentBps;
  int _lastPercentBps = 100;
  _KagiMethod get _method => _percentBps != null
      ? _KagiMethod.percentage
      : _atrLength != null
          ? _KagiMethod.atr
          : _KagiMethod.traditional;
  String _percentLabel(int bps) => (bps / 100)
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  String get _appliedText => switch (_method) {
        _KagiMethod.traditional => _reversal.toString(),
        _KagiMethod.atr => _atrLength.toString(),
        _KagiMethod.percentage => _percentLabel(_percentBps!),
      };
  var _zoom = Preview34KagiPresets.defaultZoom;
  double _scrollPixels = 0;

  void _moved() {
    if (!mounted ||
        !_scroll.hasClients ||
        (_scrollPixels - _scroll.offset).abs() < .5) return;
    setState(() => _scrollPixels = _scroll.offset);
  }

  PineCloseKagi? _projection;
  MarketEventAddress? _selected;
  KagiRawWitness? _inspected;
  List<KagiRetainedLeg> _legs = const [];
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _restorePreset();
    _scroll.addListener(_moved);
  }

  void _restorePreset() {
    final preset = widget.preset;
    _inspected = widget.witness;
    final savedZoom = widget.savedZoom;
    _zoom = savedZoom >= 0 && savedZoom < _steps.length
        ? savedZoom
        : Preview34KagiPresets.defaultZoom;
    _reversal = preset.absolute;
    _lastAtrLength = preset.atrLength;
    _atrLength = preset.causalAtr ? preset.atrLength : null;
    _lastPercentBps = preset.percentBps;
    _percentBps = preset.causalPercentage ? preset.percentBps : null;
    _input.text = _appliedText;
    _apply(_reversal, atrLength: _atrLength, percentBps: _percentBps);
  }

  void _savePreset() => widget.onPresetCommitted?.call(
        (
          causalAtr: _atrLength != null,
          causalPercentage: _percentBps != null,
          absolute: _reversal,
          atrLength: _lastAtrLength,
          percentBps: _lastPercentBps
        ),
      );

  @override
  void didUpdateWidget(covariant Preview34KagiPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newScope = widget.symbol != oldWidget.symbol ||
        widget.interval != oldWidget.interval;
    if (newScope || !identical(widget.source, oldWidget.source)) {
      _selected = null;
      _projection = null;
      _legs = const [];
      if (newScope) {
        _restorePreset();
      } else {
        _apply(_reversal, atrLength: _atrLength, percentBps: _percentBps);
      }
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_moved);
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  bool _apply(double reversal, {int? atrLength, int? percentBps}) {
    try {
      final view = percentBps != null
          ? PineCloseKagi.fromCausalPercentage(
              widget.source, widget.source.length, basisPoints: percentBps)
          : atrLength == null
              ? PineCloseKagi.fromRevealed(widget.source, widget.source.length,
                  reversal: reversal)
              : PineCloseKagi.fromCausalAtr(widget.source, widget.source.length,
                  length: atrLength);
      final tape = view.tape;
      _legs = view.retainedLegs(revealedSourceCount: tape.source.length);
      final pinned = _inspected;
      _selected = pinned == null
          ? tape.addressAt(tape.events.length - 1,
              revealedSourceCount: tape.source.length)
          : view.addressForWitness(pinned);
      final restored = _selected;
      final event = restored == null
          ? null
          : tape.resolve(restored, revealedSourceCount: tape.source.length);
      if (event != null &&
          _legs.isNotEmpty &&
          event.eventIndex < _legs.first.first) _selected = null;
      _projection = view;
      _reversal = reversal;
      _atrLength = atrLength;
      if (atrLength != null) _lastAtrLength = atrLength;
      _percentBps = percentBps;
      if (percentBps != null) _lastPercentBps = percentBps;
      _invalid = false;
      if (event != null && pinned != null) {
        final leg = _legFor(event.eventIndex);
        if (leg >= 0) _center(leg);
      }
      return true;
    } on FormatException {
      _invalid = true;
      return false;
    } on RangeError {
      _invalid = true;
      return false;
    }
  }

  double? _enteredReversal() {
    final localized = String.fromCharCodes(_input.text.trim().runes.map((rune) {
      if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 0x30;
      if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 0x30;
      return rune == 0x066b ? 0x2e : rune;
    }));
    return double.tryParse(localized);
  }

  int _legFor(int eventIndex) => _legs
      .indexWhere((leg) => eventIndex >= leg.first && eventIndex <= leg.last);

  void _inspect(int eventIndex) {
    final tape = _projection?.tape;
    if (tape == null || _legFor(eventIndex) < 0) return;
    final exact =
        tape.addressAt(eventIndex, revealedSourceCount: tape.source.length);
    if (exact == null) return;
    final witness = PineCloseKagi.rawWitness(tape.source[exact.sourceOrdinal]);
    setState(() {
      _selected = exact;
      _inspected = witness;
    });
    widget.onWitnessCommitted?.call(witness);
  }

  void _moveLeg(List<KagiRetainedLeg> observed, int current, int next) {
    if (!identical(observed, _legs) || next < 0 || next >= observed.length) {
      return;
    }
    final leg = observed[next];
    // Arrive at the nearest chronological boundary, not the moving tip of a
    // future portion of that leg. Source resolution remains _inspect's job.
    _inspect(next < current ? leg.last : leg.first);
    _center(next);
  }

  void _center(int selected) {
    final zoom = _zoom, legs = _legs;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _zoom != zoom ||
          !identical(legs, _legs) ||
          legs.isEmpty) return;
      final viewport = _scroll.position.viewportDimension;
      final step = math.max(_steps[zoom], viewport / legs.length);
      _scroll.jumpTo(((legs.length - selected - .5) * step - viewport / 2)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  void _applyZoom(int next) {
    if (next < 0 || next >= _steps.length || next == _zoom) return;
    setState(() => _zoom = next);
    widget.onZoomCommitted?.call(next);
  }

  void _changeZoom(int n, int selected) {
    _applyZoom(n);
    _center(selected);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final data = _projection;
    final address = _selected;
    final selection = data == null || address == null
        ? null
        : data.tape
            .resolve(address, revealedSourceCount: data.tape.source.length);
    final selected = selection == null ? -1 : _legFor(selection.eventIndex);
    final retainedLegs = _legs;
    final original = selection?.market;
    final height =
        math.max(210.0, widget.height - (_atrLength == null ? 83 : 107));

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.symbol,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
        Text(
            l('كاغي · إغلاقات مؤكدة فقط، والفجوات تقطع الخط.',
                'Kagi · confirmed closes only. Gaps break the path.'),
            style: TextStyle(color: p.muted, fontSize: 12)),
        Preview34EventGapLedger(
          key: ValueKey(('kagi-gaps', widget.symbol, widget.source)),
          kind: 'kagi',
          ledger: data?.gapLedger,
        ),
        const SizedBox(height: 6),
        Row(children: [
          for (final (method, key, ar, en) in const [
            (_KagiMethod.traditional, 'traditional', 'تقليدي', 'Traditional'),
            (_KagiMethod.atr, 'atr', 'ATR سببي', 'Causal ATR'),
            (_KagiMethod.percentage, 'percentage', '٪ سببية', 'Causal %'),
          ])
            Expanded(
                child: PreviewAction(
              key: Key('preview34-kagi-$key'),
              label: l(ar, en),
              showLabel: true,
              size: 48,
              horizontalPadding: 4,
              selected: method == _method,
              onPressed: () {
                if (method == _method) return;
                setState(() {
                  if (_apply(_reversal,
                      atrLength:
                          method == _KagiMethod.atr ? _lastAtrLength : null,
                      percentBps: method == _KagiMethod.percentage
                          ? _lastPercentBps
                          : null)) {
                    _input.text = _appliedText;
                    _savePreset();
                  }
                });
                FocusScope.of(context).unfocus();
              },
            )),
        ]),
        Text(
          switch (_method) {
            _KagiMethod.traditional =>
              l('الانعكاس المعتمد: $_reversal', 'Applied reversal: $_reversal'),
            _KagiMethod.atr => l('فترة ATR المعتمدة: $_atrLength',
                'Applied ATR length: $_atrLength'),
            _KagiMethod.percentage => l(
                'النسبة السببية المعتمدة: $_appliedText٪',
                'Applied causal reversal: $_appliedText%'),
          },
          key: const Key('preview34-kagi-applied-setting'),
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
        if (_percentBps != null)
          Text(
              l('من الإغلاق المؤكد السابق؛ الإغلاقات اللاحقة لا تعيد رسمه. ليس LTP في TradingView.',
                  'Uses the previous confirmed close; later closes do not repaint it. Not TradingView LTP.'),
              key: const Key('preview34-kagi-percentage-scope'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        if (_atrLength != null)
          Text(
              l('عتبة ATR من الشموع الأصلية السابقة فقط؛ تبدأ التهيئة من جديد بعد الفجوة.',
                  'ATR comes from earlier closed raw candles only; gaps restart warmup.'),
              key: const Key('preview34-kagi-atr-scope'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: TextField(
            key: const Key('preview34-kagi-reversal'),
            controller: _input,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                isDense: true,
                labelText: switch (_method) {
                  _KagiMethod.traditional =>
                    l('مقدار الانعكاس السعري', 'Absolute reversal'),
                  _KagiMethod.atr => l('فترة ATR', 'ATR length'),
                  _KagiMethod.percentage =>
                    l('نسبة الانعكاس ٪', 'Reversal percent'),
                }),
          )),
          PreviewAction(
            key: const Key('preview34-kagi-apply'),
            label: l('تطبيق', 'Apply'),
            showLabel: true,
            onPressed: () {
              final value = _enteredReversal();
              setState(() {
                if (value == null || !value.isFinite) {
                  _invalid = true;
                  return;
                }
                final usingAtr = _atrLength != null;
                if (usingAtr &&
                    (!value.isFinite ||
                        value.truncateToDouble() != value ||
                        value < 2 ||
                        value > 100)) {
                  _invalid = true;
                  return;
                }
                final usingPercent = _percentBps != null;
                final bps = usingPercent && value >= .01 && value <= 100
                    ? (value * 100).round()
                    : null;
                if (usingPercent && (bps == null || bps / 100 != value)) {
                  _invalid = true;
                  return;
                }
                if (_apply(usingAtr || usingPercent ? _reversal : value,
                    atrLength: usingAtr ? value.toInt() : null,
                    percentBps: bps)) {
                  final standard = _appliedText;
                  _input.value = TextEditingValue(
                      text: standard,
                      selection:
                          TextSelection.collapsed(offset: standard.length));
                  _savePreset();
                  final address = _selected;
                  final tape = _projection!.tape;
                  final found = address == null
                      ? null
                      : tape.resolve(address,
                          revealedSourceCount: tape.source.length);
                  if (found != null) _center(_legFor(found.eventIndex));
                }
              });
              FocusScope.of(context).unfocus();
            },
          ),
        ]),
        if (_invalid)
          Text(
              _percentBps != null
                  ? l('أدخل نسبة من 0.01 إلى 100 بمنزلتين عشريتين على الأكثر.',
                      'Enter 0.01–100 percent with at most two decimals.')
                  : _atrLength == null
                      ? l('السعر غير صالح أو تعذر التحقق من النافذة التاريخية.',
                          'Invalid price precision or unverifiable historical window.')
                      : l('يجب أن تكون فترة ATR عددًا صحيحًا بين 2 و100.',
                          'ATR length must be a whole number from 2 to 100.'),
              key: const Key('preview34-kagi-invalid')),
        if (_legs.isEmpty && data != null)
          Text(l('لم يكتمل أي ضلع ضمن النافذة.',
              'No qualifying leg in this window.')),
        if (_legs.isNotEmpty) ...[
          Row(children: [
            for (final (delta, glyph, ar, en) in const [
              (-1, '-', 'تصغير', 'Zoom out'),
              (1, '+', 'تكبير', 'Zoom in'),
            ])
              SizedBox(
                  width: 45,
                  child: PreviewAction(
                    key: Key('preview34-kagi-zoom-$delta'),
                    label: l(ar, en),
                    visibleLabel: glyph,
                    showLabel: true,
                    onPressed:
                        _zoom + delta >= 0 && _zoom + delta < _steps.length
                            ? () => _changeZoom(_zoom + delta,
                                selected >= 0 ? selected : _legs.length - 1)
                            : null,
                  )),
            Expanded(
                child: Text(
                    switch (_method) {
                      _KagiMethod.traditional => l(
                          'انعكاس $_reversal · ${_legs.length} ضلع',
                          'Reversal $_reversal · ${_legs.length} legs'),
                      _KagiMethod.atr => l(
                          'ATR $_atrLength · ${_legs.length} ضلع',
                          'ATR $_atrLength · ${_legs.length} legs'),
                      _KagiMethod.percentage => l(
                          '$_appliedText٪ سببية · ${_legs.length} ضلع',
                          'Causal $_appliedText% · ${_legs.length} legs'),
                    },
                    key: const Key('preview34-kagi-leg-count'),
                    style: TextStyle(color: p.muted, fontSize: 12))),
          ]),
          SizedBox(
            height: height,
            child: LayoutBuilder(builder: (context, bounds) {
              const axisWidth = 64.0;
              final viewport = math.max(1.0, bounds.maxWidth - axisWidth);
              final step = math.max(_steps[_zoom], viewport / _legs.length);
              final total = step * _legs.length;
              final left = (total - viewport - _scrollPixels)
                  .clamp(0.0, math.max(0.0, total - viewport));
              final first = (left / step).floor().clamp(0, _legs.length - 1);
              final end = ((left + viewport) / step)
                  .ceil()
                  .clamp(first + 1, _legs.length);
              // Keep one further leg's incoming connector when it reaches
              // this viewport. Do not include its offscreen vertical extent.
              final connectorAhead = end < _legs.length &&
                  _legs[end - 1].tip.segment == _legs[end].tip.segment &&
                  (end - .5) * step < left + viewport;
              var low = double.infinity, high = double.negativeInfinity;
              for (var i = first; i < end; i++) {
                final point = _legs[i].tip;
                low = math.min(low, math.min(point.origin, point.tip));
                high = math.max(high, math.max(point.origin, point.tip));
              }
              if (connectorAhead) {
                low = math.min(low, _legs[end].tip.origin);
                high = math.max(high, _legs[end].tip.origin);
              }
              final middle = low + (high - low) / 2;
              double y(double value) =>
                  18 + (height - 54) * (high - value) / (high - low);
              return Directionality(
                textDirection: TextDirection.ltr,
                child: Row(children: [
                  Expanded(
                      child: Preview34EventAxisPinch(
                          controller: _scroll,
                          eventCount: _legs.length,
                          projection: _legs,
                          zoom: _zoom,
                          steps: _steps,
                          onZoom: _applyZoom,
                          builder: (_, physics, suppressTap) =>
                              SingleChildScrollView(
                                physics: physics,
                                key: const Key('preview34-kagi-event-scroll'),
                                reverse: true,
                                scrollDirection: Axis.horizontal,
                                controller: _scroll,
                                child: GestureDetector(
                                  onTapUp: (tap) {
                                    if (suppressTap()) return;
                                    final i =
                                        (tap.localPosition.dx / step).floor();
                                    if (i < 0 || i >= _legs.length) return;
                                    _inspect(_legs[i].last);
                                  },
                                  child: CustomPaint(
                                    key: const Key('preview34-kagi-plot'),
                                    size: Size(total, height),
                                    painter: _KagiPainter(
                                        _legs,
                                        selected,
                                        selection?.display.tip,
                                        step,
                                        y,
                                        p.accent,
                                        p.line,
                                        p.muted,
                                        first,
                                        end,
                                        connectorAhead),
                                  ),
                                ),
                              ))),
                  SizedBox(
                    key: const Key('preview34-kagi-axis'),
                    height: height,
                    width: axisWidth,
                    child: Stack(children: [
                      for (final (name, value) in [
                        ('high', high),
                        ('mid', middle),
                        ('low', low),
                      ])
                        Positioned(
                            top: y(value) - 7,
                            left: 4,
                            right: 0,
                            child: Text(value.toStringAsPrecision(7),
                                key: Key('preview34-kagi-axis-$name'),
                                maxLines: 1,
                                textDirection: TextDirection.ltr,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    TextStyle(color: p.muted, fontSize: 10))),
                    ]),
                  ),
                ]),
              );
            }),
          ),
          const SizedBox(height: 6),
          if (selection == null || selected < 0) ...[
            Text(
              l('الإغلاق المحدد ليس نقطة كاغي معروضة في هذه النافذة والإعداد.',
                  'The inspected close is not a displayed Kagi point in this window and setting.'),
              key: const Key('preview34-kagi-inspection-unavailable'),
            ),
            if (_inspected != null)
              PreviewAction(
                key: const Key('preview34-kagi-select-latest-witness'),
                label:
                    l('اعرض أحدث نقطة مثبتة', 'Select latest witnessed point'),
                showLabel: true,
                onPressed: () {
                  _inspect(_legs.last.last);
                  _center(_legs.length - 1);
                },
              ),
          ],
        ],
        if (selection != null && selected >= 0) ...[
          Row(
            children: [
              for (final (delta, ar, en, icon) in const [
                (-1, 'آخر إغلاق في الضلع السابق', 'Last close in previous leg',
                    Icons.skip_previous),
                (1, 'أول إغلاق في الضلع التالي', 'First close in next leg',
                    Icons.skip_next),
              ])
                SizedBox(
                  width: 44,
                  child: PreviewAction(
                    key: Key('preview34-kagi-step-leg-$delta'),
                    label: l(ar, en),
                    icon: icon,
                    onPressed: selected + delta >= 0 &&
                            selected + delta < retainedLegs.length
                        ? () => _moveLeg(retainedLegs, selected, selected + delta)
                        : null,
                  ),
                ),
              Expanded(
                child: Text(
                  l('ضلع ${selected + 1} من ${retainedLegs.length}',
                      'Leg ${selected + 1} of ${retainedLegs.length}'),
                  key: const Key('preview34-kagi-leg-position'),
                ),
              ),
            ],
          ),
          Row(
            children: [
              for (final (delta, ar, en, glyph) in const [
                (-1, 'الإغلاق السابق في الضلع', 'Previous close in leg', '‹'),
                (1, 'الإغلاق التالي في الضلع', 'Next close in leg', '›'),
              ])
                SizedBox(
                  width: 45,
                  child: PreviewAction(
                    key: Key('preview34-kagi-inspect-$delta'),
                    label: l(ar, en),
                    visibleLabel: glyph,
                    showLabel: true,
                    onPressed: selection.eventIndex + delta >=
                                _legs[selected].first &&
                            selection.eventIndex + delta <= _legs[selected].last
                        ? () => _inspect(selection.eventIndex + delta)
                        : null,
                  ),
                ),
              Expanded(
                child: Text(
                    l(
                      'نقطة ${selection.eventIndex - _legs[selected].first + 1} من ${_legs[selected].last - _legs[selected].first + 1}',
                      'Point ${selection.eventIndex - _legs[selected].first + 1} of ${_legs[selected].last - _legs[selected].first + 1}',
                    ),
                    key: const Key('preview34-kagi-inspection-position')),
              ),
            ],
          ),
          Text(
              l(
                'الضلع المحسوب: من \u2066${selection.display.origin}\u2069 '
                'إلى \u2066${selection.display.tip}\u2069',
                'Synthetic leg through this point: ${selection.display.origin} to ${selection.display.tip}',
              ),
              key: const Key('preview34-kagi-synthetic-leg')),
          Text(
              l('إغلاق السوق الأصلي: ${selection.market.candle.close}',
                  'Original market close: ${selection.market.candle.close}'),
              key: const Key('preview34-kagi-market')),
          Text(
              DateTime.fromMillisecondsSinceEpoch(selection.market.closeUtcMs,
                      isUtc: true)
                  .toIso8601String(),
              textDirection: TextDirection.ltr,
              key: const Key('preview34-kagi-source-time'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          if (original != null &&
              original.confirmed &&
              widget.onLocateCandle != null &&
              widget.canLocateCandle?.call(original) == true)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('preview34-kagi-locate-candle'),
                onPressed: () => widget.onLocateCandle!(original),
                icon: const Icon(Icons.my_location),
                label: Text(
                  l('حدّدها على شارت الشموع', 'Locate on candle chart'),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: p.ink,
                  minimumSize: const Size(44, 44),
                ),
              ),
            ),
        ],
      ]),
    );
  }
}

class _KagiPainter extends CustomPainter {
  const _KagiPainter(
      this.legs,
      this.selected,
      this.inspectedPrice,
      this.step,
      this.y,
      this.accent,
      this.grid,
      this.labels,
      this.first,
      this.end,
      this.connectorAhead);
  final List<KagiRetainedLeg> legs;
  final int selected, first, end;
  final bool connectorAhead;
  final double? inspectedPrice;
  final double step;
  final double Function(double) y;
  final Color accent, grid, labels;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = grid;
    for (final mark in [18.0, (size.height - 18) / 2, size.height - 36]) {
      canvas.drawLine(Offset(0, mark), Offset(size.width, mark), paint);
    }
    final price = inspectedPrice;
    if (selected >= first && selected < end && price != null) {
      final xx = (selected + .5) * step;
      final yy = y(price);
      paint.color = accent.withValues(alpha: .55);
      canvas.drawLine(Offset(xx, 0), Offset(xx, size.height - 23), paint);
      canvas.drawLine(Offset(0, yy), Offset(size.width, yy), paint);
    }
    for (var i = first; i < end + (connectorAhead ? 1 : 0); i++) {
      final leg = legs[i];
      final x = (i + .5) * step;
      final tip = leg.tip;
      final color = tip.tip > tip.origin
          ? const Color(0xff089981)
          : const Color(0xfff23645);
      paint
        ..strokeWidth = 2.5
        ..color = color;
      if (i > 0 && legs[i - 1].tip.segment == tip.segment) {
        canvas.drawLine(
            Offset(x - step, y(tip.origin)), Offset(x, y(tip.origin)), paint);
      } else if (i > 0) {
        paint
          ..color = labels
          ..strokeWidth = 1;
        for (var dash = 18.0; dash < size.height - 36; dash += 8) {
          canvas.drawLine(Offset(x - step / 2, dash),
              Offset(x - step / 2, dash + 3), paint);
        }
        paint
          ..strokeWidth = 2.5
          ..color = color;
      }
      if (i == end) break; // just the intersecting connector
      canvas.drawLine(Offset(x, y(tip.origin)), Offset(x, y(tip.tip)), paint);
      if ((legs.length - i - 1) % (58 / step).ceil() == 0) {
        final time =
            DateTime.fromMillisecondsSinceEpoch(tip.sourceUtcMs, isUtc: true);
        String two(int v) => v.toString().padLeft(2, '0');
        final label = TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
                text: '${two(time.hour)}:${two(time.minute)}',
                style: TextStyle(
                    color: labels, fontSize: 10, fontFamily: 'sans-serif')))
          ..layout();
        label.paint(
            canvas,
            Offset(
                (x - label.width / 2)
                    .clamp(0.0, math.max(0, size.width - label.width)),
                size.height - 19));
        label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KagiPainter old) =>
      first != old.first ||
      end != old.end ||
      connectorAhead != old.connectorAhead ||
      legs != old.legs ||
      selected != old.selected ||
      inspectedPrice != old.inspectedPrice ||
      step != old.step ||
      y != old.y ||
      accent != old.accent ||
      grid != old.grid ||
      labels != old.labels;
}
