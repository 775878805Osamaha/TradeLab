import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/causal_market_event_tape.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_close_point_figure.dart';
import 'preview34_ui.dart';
import 'preview34_point_figure_preferences.dart';
import 'preview34_event_gap_ledger.dart';
import 'preview34_event_witness_navigation.dart';

class Preview34PointFigurePanel extends StatefulWidget {
  const Preview34PointFigurePanel({
    super.key,
    required this.symbol,
    required this.source,
    required this.height,
    this.preset = preview34DefaultPointFigurePreset,
    this.onPresetCommitted,
    this.canLocateCandle,
    this.onLocateCandle,
  });
  final String symbol;
  final List<PineChartCandle> source;
  final double height;
  final Preview34PointFigurePreset preset;
  final ValueChanged<Preview34PointFigurePreset>? onPresetCommitted;
  final bool Function(PineChartCandle)? canLocateCandle;
  final ValueChanged<PineChartCandle>? onLocateCandle;

  @override
  State<Preview34PointFigurePanel> createState() => _PointFigurePanelState();
}

typedef _Mark = ({int column, int box, bool rising, int segment});

class _PointFigurePanelState extends State<Preview34PointFigurePanel> {
  static const _cells = Preview34PointFigurePresets.gridSizes;
  int _zoom = 2;
  double get _cell => _cells[_zoom];
  static const _rulerInset = 5.0;
  static const _minRulerWidth = 61.0;

  // Reserve a stable ruler width even while panning or pinching. Every
  // possible viewport row has at most this many integral and fractional
  // digits. Measured tabular digits keep labels intact across Linux/Android.
  double _rulerWidth(PineClosePointFigure model, double width) {
    final widestPrice = model.exactPriceForBox(_maxBox + _maxRows);
    final wholeDigits = widestPrice.split('.').first.length;
    final fraction = model.exactPriceForBox(1).split('.').skip(1).firstOrNull;
    final decimal = fraction == null ? '' : '.${'8' * fraction.length}';
    final sample = '${'8' * wholeDigits}$decimal';
    final text = _priceLabel(sample, Colors.transparent)..layout();
    final reserved =
        math.max(_minRulerWidth, text.width.ceilToDouble() + 2 * _rulerInset);
    text.dispose();
    return math.min(reserved, math.max(0.0, width - _cells.last));
  }

  static const _axisHeight = 22.0;
  static const _maxColumns = 24, _maxRows = 24;
  final _boxInput = TextEditingController(text: '1');
  final _atrInput = TextEditingController(text: '14');
  bool _wantAtr = false;
  final _reversalInput = TextEditingController(text: '3');
  PineClosePointFigure? _model;
  MarketEventAddress? _selected, _inspected;
  int? _inspectedPriceUnits;
  int _box = 0, _column = -1;
  int _priceCenter = 1, _right = 0;
  int _minBox = 1, _maxBox = 1;
  bool _invalid = false, _restoreFailed = false, _showColumn = false;
  late Preview34PointFigurePreset _committed;
  var _drag = Offset.zero;
  ({double column, double row, double cell, double scale})? _pinch;

  @override
  void initState() {
    super.initState();
    _restore(widget.preset);
  }

  @override
  void didUpdateWidget(covariant Preview34PointFigurePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.symbol != oldWidget.symbol ||
        !identical(widget.source, oldWidget.source)) {
      _model = null;
      _showColumn = false;
      _selected = _inspected = null;
      _inspectedPriceUnits = null;
      _pinch = null;
      _drag = Offset.zero;
      _restore(widget.symbol == oldWidget.symbol ? _committed : widget.preset);
    }
  }

  void _restore(Preview34PointFigurePreset preset) {
    _committed = preset;
    _wantAtr = preset.atr;
    _boxInput.text = preset.box
        .toStringAsFixed(8)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    _atrInput.text = '${preset.atrLength}';
    _reversalInput.text = '${preset.reversal}';
    _zoom = preset.zoom.clamp(0, _cells.length - 1);
    _restoreFailed = !_apply(preset.box, preset.reversal,
        atr: preset.atr, atrLength: preset.atrLength);
    if (_restoreFailed && preset != preview34DefaultPointFigurePreset) {
      // Preview an honest default but do not overwrite the saved setting.
      _apply(1, 3);
    }
  }

  void _rememberZoom() {
    if (_restoreFailed || _model == null) return;
    _save((
      atr: _committed.atr,
      box: _committed.box,
      atrLength: _committed.atrLength,
      reversal: _committed.reversal,
      zoom: _zoom,
    ));
  }

  void _save(Preview34PointFigurePreset value) {
    _committed = value;
    widget.onPresetCommitted?.call(value);
  }

  void _applyDraft() {
    final box = double.tryParse(_plain(_boxInput.text.trim()));
    final atrLength = int.tryParse(_plain(_atrInput.text.trim()));
    final reversal = int.tryParse(_plain(_reversalInput.text.trim()));
    if (!_apply(box, reversal, atr: _wantAtr, atrLength: atrLength)) return;
    _restoreFailed = false;
    _save((
      atr: _wantAtr,
      box: _wantAtr ? _committed.box : box!,
      atrLength: _wantAtr ? atrLength! : _committed.atrLength,
      reversal: reversal!,
      zoom: _zoom,
    ));
  }

  @override
  void dispose() {
    _boxInput.dispose();
    _atrInput.dispose();
    _reversalInput.dispose();
    super.dispose();
  }

  String _plain(String value) => String.fromCharCodes(value.runes.map((rune) {
        if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 48;
        if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 48;
        return rune == 0x066b ? 46 : rune;
      }));

  bool _apply(double? size, int? reversal, {bool atr = false, int? atrLength}) {
    if ((!atr && size == null) ||
        (atr && atrLength == null) ||
        reversal == null) {
      _invalid = true;
      return false;
    }
    try {
      final model = atr
          ? PineClosePointFigure.fromCalibratedAtr(
              widget.source, widget.source.length,
              length: atrLength!, reversalBoxes: reversal)
          : PineClosePointFigure.fromRevealed(
              widget.source, widget.source.length,
              boxSize: size!, reversalBoxes: reversal);
      final centerUnits = _priceCenter * (_model?.boxUnits ?? model.boxUnits);
      _model = model;
      _invalid = false;
      _minBox = 1;
      _maxBox = 1;
      var low = true;
      for (final run in model.tape.events) {
        final min = math.min(run.firstBox, run.lastBox);
        if (low || min < _minBox) {
          _minBox = min;
          low = false;
        }
        _maxBox = math.max(_maxBox, math.max(run.firstBox, run.lastBox));
      }
      final prior = _inspected;
      if (prior == null) {
        _latest();
        return true;
      }
      final tape = model.tape;
      final exact = tape.addressForSource(
        sourceOrdinal: prior.sourceOrdinal,
        sourceUtcMs: prior.sourceUtcMs,
        intraSourceOrdinal: prior.intraSourceOrdinal,
        revealedSourceCount: tape.source.length,
      );
      final hit = exact == null
          ? null
          : tape.resolve(exact, revealedSourceCount: tape.source.length);
      _selected = exact;
      if (hit == null) {
        _column = -1;
        _priceCenter = (centerUnits ~/ model.boxUnits).clamp(_minBox, _maxBox);
        _right = _right.clamp(0, _lastColumn);
        return true;
      }
      final run = hit.display;
      final units = _inspectedPriceUnits!;
      final oldGridIndex = units ~/ model.boxUnits;
      final exactBox = units % model.boxUnits == 0 &&
          oldGridIndex >= math.min(run.firstBox, run.lastBox) &&
          oldGridIndex <= math.max(run.firstBox, run.lastBox);
      _box = exactBox ? oldGridIndex : run.lastBox;
      _column = run.column;
      _showInspection();
      return true;
    } on FormatException {
      _invalid = true;
    } on RangeError {
      _invalid = true;
    }
    return false;
  }

  int get _lastColumn => _model?.tape.events.lastOrNull?.column ?? 0;

  void _latest({bool pin = false}) {
    final model = _model!;
    final last = model.tape.events.lastOrNull;
    _selected = model.tape.addressAt(model.tape.events.length - 1,
        revealedSourceCount: model.tape.source.length);
    _box = last?.lastBox ?? 1;
    _column = last?.column ?? -1;
    _priceCenter = _box;
    _right = last?.column ?? 0;
    if (pin && last != null) {
      _inspected = _selected;
      _inspectedPriceUnits = _box * model.boxUnits;
    }
  }

  void _showInspection() {
    if (_selected == null || _column < 0) return;
    _right = _column;
    _priceCenter = _box;
  }

  void _inspectRun(int eventIndex) {
    final model = _model;
    if (model == null) return;
    final tape = model.tape;
    final address =
        tape.addressAt(eventIndex, revealedSourceCount: tape.source.length);
    if (address == null) return;
    final run = tape.events[eventIndex];
    setState(() {
      _inspected = _selected = address;
      _column = run.column;
      _box = run.lastBox;
      _inspectedPriceUnits = _box * model.boxUnits;
      _showInspection();
    });
  }

  void _pan(int columns, int boxes) {
    _right = (_right + columns).clamp(0, _lastColumn);
    _priceCenter = (_priceCenter + boxes).clamp(_minBox, _maxBox);
  }

  int _columns(double width, double cell, double rulerWidth) =>
      ((width - rulerWidth) / cell).floor().clamp(1, _maxColumns);
  int _rows(double height, double cell) =>
      ((height - _axisHeight) / cell).floor().clamp(1, _maxRows);

  void _beginScale(
      ScaleStartDetails details, int left, int top, int rows, int columns) {
    _drag = Offset.zero;
    final focal = details.localFocalPoint;
    _pinch = details.pointerCount >= 2 &&
            focal.dx >= 0 &&
            focal.dx < columns * _cell &&
            focal.dy >= 0 &&
            focal.dy < rows * _cell
        ? _anchor(focal, left, top, 1)
        : null;
  }

  ({double column, double row, double cell, double scale}) _anchor(
          Offset focal, int left, int top, double scale) =>
      (
        column: left + focal.dx / _cell,
        row: top - focal.dy / _cell,
        cell: _cell,
        scale: scale
      );

  void _scale(ScaleUpdateDetails event, Size size, int left, int top, int rows,
      int count, double rulerWidth) {
    if (event.pointerCount >= 2) {
      if (!event.scale.isFinite || event.scale <= 0) return;
      final focal = event.localFocalPoint;
      if (_pinch == null &&
          (focal.dx < 0 ||
              focal.dy < 0 ||
              focal.dx >= count * _cell ||
              focal.dy >= rows * _cell)) return;
      final anchor = _pinch ??= _anchor(focal, left, top, event.scale);
      final desired = anchor.cell * event.scale / anchor.scale;
      var nearest = 0;
      for (var i = 1; i < _cells.length; i++) {
        if ((_cells[i] - desired).abs() < (_cells[nearest] - desired).abs())
          nearest = i;
      }
      if (nearest == _zoom) return;
      final cell = _cells[nearest];
      final targetColumns = _columns(size.width, cell, rulerWidth);
      final targetRows = _rows(size.height, cell);
      final targetLeft = (anchor.column - focal.dx / cell).round();
      final targetTop = (anchor.row + focal.dy / cell).round();
      setState(() {
        _zoom = nearest;
        _right = (targetLeft + targetColumns - 1).clamp(0, _lastColumn);
        _priceCenter = (targetTop - targetRows + 1 + targetRows ~/ 2)
            .clamp(_minBox, _maxBox);
      });
      _rememberZoom();
      return;
    }
    if (_pinch != null) {
      // A remaining finger after pinch must not inject a one-finger fling.
      _pinch = null;
      _drag = Offset.zero;
      return;
    }
    _drag += event.focalPointDelta;
    final horizontal = (_drag.dx / _cell).truncate();
    final vertical = (_drag.dy / _cell).truncate();
    if (horizontal == 0 && vertical == 0) return;
    _drag -= Offset(horizontal * _cell, vertical * _cell);
    setState(() => _pan(-horizontal, vertical));
  }

  void _zoomButton(int delta) {
    _zoom = (_zoom + delta).clamp(0, _cells.length - 1);
    if (_selected != null) _showInspection();
    _rememberZoom();
  }

  Widget _columnReceipt(BuildContext context, PineClosePointFigure model,
      PointFigureColumnReceipt receipt, int selectedEvent) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final low = model.exactPriceForBox(receipt.lowBox);
    final high = model.exactPriceForBox(receipt.highBox);
    final mark = receipt.rising ? 'X' : 'O';
    final tape = model.tape;
    final revealed = tape.source.length;
    final previous = model.adjacentColumnWitness(receipt.firstWitness,
        later: false, revealedSourceCount: revealed);
    final next = model.adjacentColumnWitness(receipt.lastWitness,
        later: true, revealedSourceCount: revealed);
    void navigate(MarketEventAddress address) {
      if (!identical(model, _model)) return;
      final hit = tape.resolve(address, revealedSourceCount: revealed);
      if (hit != null) _inspectRun(hit.eventIndex);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          l('عمود $mark ${receipt.column + 1} · ${receipt.boxes} صندوقًا محسوبًا',
              'Column $mark ${receipt.column + 1} · ${receipt.boxes} synthetic boxes'),
          key: const Key('preview34-point-figure-column-summary')),
      Text(
          l('نطاق الشبكة المحسوب: $low – $high',
              'Synthetic grid range: $low – $high'),
          key: const Key('preview34-point-figure-column-range')),
      Wrap(
        spacing: 4,
        children: [
          PreviewAction(
            key: const Key('preview34-point-figure-column-previous'),
            label: l('آخر إغلاق من العمود السابق', 'Last close in previous column'),
            visibleLabel: l('العمود السابق', 'Previous column'),
            icon: Icons.skip_previous,
            showLabel: true,
            onPressed: previous == null ? null : () => navigate(previous),
          ),
          PreviewAction(
            key: const Key('preview34-point-figure-column-next'),
            label: l('أول إغلاق من العمود التالي', 'First close in next column'),
            visibleLabel: l('العمود التالي', 'Next column'),
            icon: Icons.skip_next,
            showLabel: true,
            onPressed: next == null ? null : () => navigate(next),
          ),
        ],
      ),
      for (final (id, index, witness, ar, en) in [
        (
          'first',
          receipt.firstEventIndex,
          receipt.firstWitness,
          'أول إغلاق مساهم',
          'First contributing close'
        ),
        (
          'last',
          receipt.lastEventIndex,
          receipt.lastWitness,
          'آخر إغلاق مساهم',
          'Last contributing close'
        ),
      ]) ...[
        PreviewAction(
          key: Key('preview34-point-figure-column-$id'),
          label: l(ar, en),
          showLabel: true,
          onPressed: selectedEvent == index || !identical(model, _model)
              ? null
              : () {
                  if (identical(model, _model)) _inspectRun(index);
                },
        ),
        Text(
            '${model.tape.source[witness.sourceOrdinal].candle.close} · ${DateTime.fromMillisecondsSinceEpoch(witness.sourceUtcMs, isUtc: true).toIso8601String()}',
            key: Key('preview34-point-figure-column-$id-source'),
            textDirection: TextDirection.ltr,
            style: TextStyle(color: p.muted, fontSize: 12)),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final model = _model;
    final tape = model?.tape;
    final address = _selected;
    final selection = tape == null || address == null
        ? null
        : tape.resolve(address, revealedSourceCount: tape.source.length);
    final original = selection?.market;
    final column = _showColumn && model != null && address != null
        ? model.columnReceipt(address, revealedSourceCount: tape!.source.length)
        : null;
    final narrow = MediaQuery.sizeOf(context).width < 250;
    final toggleColumn = PreviewAction(
      key: const Key('preview34-point-figure-column-receipt'),
      label: l('إغلاقات العمود الأصلية', 'Column source closes'),
      icon: Icons.list_alt,
      selected: _showColumn,
      onPressed: selection == null
          ? null
          : () => setState(() => _showColumn = !_showColumn),
    );
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.symbol,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700)),
        Text(
            l('شبكة ثابتة من إغلاقات مؤكدة؛ تبدأ سلسلة جديدة عند فجوات البيانات.',
                'Fixed grid from confirmed closes. Data gaps start new sequences.'),
            style: TextStyle(color: palette.muted, fontSize: 12)),
        Preview34EventGapLedger(
          key: ValueKey(('point-figure-gaps', widget.symbol, widget.source)),
          kind: 'point-figure',
          ledger: model?.gapLedger,
        ),
        Row(children: [
          for (final atr in [false, true])
            Expanded(
                child: PreviewAction(
              key: Key(atr
                  ? 'preview34-point-figure-atr'
                  : 'preview34-point-figure-traditional'),
              label: atr
                  ? l('معايرة ATR', 'ATR calibration')
                  : l('تقليدي', 'Traditional'),
              showLabel: true,
              size: 48,
              horizontalPadding: 4,
              selected: _wantAtr == atr,
              onPressed: () => setState(() {
                _wantAtr = atr;
                _invalid = false;
              }),
            )),
        ]),
        if (model != null)
          Text(
              model.calibrationBars == null
                  ? l('الشبكة المطبّقة: تقليدية · ${model.exactPriceForBox(1)}',
                      'Applied grid: Traditional · ${model.exactPriceForBox(1)}')
                  : l('الشبكة المطبّقة: ATR ${model.calibrationBars} · ${model.exactPriceForBox(1)}',
                      'Applied grid: ATR ${model.calibrationBars} · ${model.exactPriceForBox(1)}'),
              key: const Key('preview34-point-figure-applied-grid'),
              style: TextStyle(color: palette.muted, fontSize: 12)),
        if (_wantAtr)
          Text(
              l('تُعايَر الشبكة من أول شموع مؤكدة، ولا تتغير بعدها.',
                  'Calibrate from initial confirmed candles, then lock the grid.'),
              style: TextStyle(color: palette.muted, fontSize: 12)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: _wantAtr
                  ? _field(const Key('preview34-point-figure-atr-length'),
                      _atrInput, l('فترة ATR', 'ATR length'))
                  : _field(const Key('preview34-point-figure-size'), _boxInput,
                      l('حجم الصندوق', 'Box size'),
                      decimal: true)),
          const SizedBox(width: 8),
          Expanded(
              child: _field(const Key('preview34-point-figure-reversal'),
                  _reversalInput, l('صناديق الانعكاس', 'Reversal boxes'))),
          PreviewAction(
            key: const Key('preview34-point-figure-apply'),
            label: l('تطبيق', 'Apply'),
            showLabel: true,
            horizontalPadding: 5,
            onPressed: () {
              setState(_applyDraft);
              FocusScope.of(context).unfocus();
            },
          ),
        ]),
        if (_restoreFailed && _model != null)
          Text(
              l('تعذّر تطبيق الإعداد المحفوظ على هذه النافذة. الشبكة الافتراضية معروضة دون تغيير الإعداد المحفوظ.',
                  'Saved settings cannot be applied to this window. Showing the default grid without replacing your settings.'),
              key: const Key('preview34-point-figure-preset-unavailable'),
              style: TextStyle(color: palette.muted, fontSize: 12)),
        if (_invalid)
          Text(
              _wantAtr
                  ? l('تعذّرت معايرة ATR. تتطلب فترة من 2 إلى 100 وحركة سعر وبيانات مغلقة متصلة.',
                      'ATR calibration failed. It needs 2–100 contiguous closed candles and actual price range.')
                  : l('إعداد غير صالح أو نافذة غير مؤهلة. الانعكاس صندوقان على الأقل.',
                      'Invalid setting or unverified history. Reversal needs at least two boxes.'),
              key: const Key('preview34-point-figure-invalid'),
              style: TextStyle(color: palette.muted, fontSize: 12)),
        if (model != null && model.tape.events.isEmpty)
          Text(l('لم يبلغ السعر مستوى أي صندوق.', 'No grid box was reached.')),
        if (model != null && model.tape.events.isNotEmpty) ...[
          Wrap(children: [
            _nav('older', l('أعمدة أقدم', 'Earlier columns'), '‹',
                _right == 0 ? null : () => _pan(-4, 0)),
            _nav('newer', l('أعمدة أحدث', 'Newer columns'), '›',
                _right == _lastColumn ? null : () => _pan(4, 0)),
            _nav('up', l('السعر الأعلى', 'Higher prices'), '+',
                _priceCenter == _maxBox ? null : () => _pan(0, 6)),
            _nav('down', l('السعر الأدنى', 'Lower prices'), '-',
                _priceCenter == _minBox ? null : () => _pan(0, -6)),
            _nav('latest', l('آخر صندوق', 'Latest box'), l('الأحدث', 'Latest'),
                () => _latest(pin: true)),
            _nav(
                'inspection',
                l('اعرض الصندوق المحدد', 'Show selected box'),
                l('المحدد', 'Selected'),
                selection == null ? null : _showInspection),
            if (narrow) toggleColumn,
          ]),
          Row(children: [
            _nav('zoom-out', l('تصغير شبكة الصناديق', 'Zoom out grid'), '-',
                _zoom == 0 ? null : () => _zoomButton(-1)),
            _nav('zoom-in', l('تكبير شبكة الصناديق', 'Zoom in grid'), '+',
                _zoom == _cells.length - 1 ? null : () => _zoomButton(1)),
            Expanded(
                child: Text(
              l('تكبير الشبكة ${(_cell * 5).round()}٪',
                  'Grid zoom ${(_cell * 5).round()}%'),
              key: const Key('preview34-point-figure-grid-zoom'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.muted, fontSize: 12),
            )),
            Preview34EventWitnessNavigation(
              prefix: 'preview34-point-figure',
              compact: true,
              previous: selection != null && selection.eventIndex > 0
                  ? () => _inspectRun(selection.eventIndex - 1)
                  : null,
              next: selection != null &&
                      selection.eventIndex + 1 < model.tape.events.length
                  ? () => _inspectRun(selection.eventIndex + 1)
                  : null,
            ),
            if (!narrow) toggleColumn,
          ]),
          SizedBox(
            height: widget.height,
            child: LayoutBuilder(builder: (context, bounds) {
              final rulerWidth = _rulerWidth(model, bounds.maxWidth);
              final count = _columns(bounds.maxWidth, _cell, rulerWidth);
              final rows = _rows(bounds.maxHeight, _cell);
              final left = math.max(0, _right - count + 1);
              final right = _right;
              final bottom = math.max(1, _priceCenter - rows ~/ 2);
              final top = bottom + rows - 1;
              final cells = <_Mark>[];
              // Bound work by the viewport, regardless of the number of raw
              // candles or crossed prices in one compressed source run.
              for (var column = left; column <= right; column++) {
                for (var box = bottom; box <= top; box++) {
                  final address = model.addressForBox(
                      column: column,
                      boxIndex: box,
                      revealedSourceCount: model.tape.source.length);
                  if (address == null) continue;
                  final event = model.tape
                      .resolve(address,
                          revealedSourceCount: model.tape.source.length)!
                      .display;
                  cells.add((
                    column: column,
                    box: box,
                    rising: event.rising,
                    segment: event.segment
                  ));
                }
              }
              return Directionality(
                textDirection: TextDirection.ltr,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (event) {
                    final point = event.localPosition;
                    if (point.dx < 0 ||
                        point.dy < 0 ||
                        point.dx >= (right - left + 1) * _cell ||
                        point.dy >= rows * _cell) return;
                    final column = left + (point.dx / _cell).floor();
                    final box = top - (point.dy / _cell).floor();
                    final tap = model.addressForBox(
                        column: column,
                        boxIndex: box,
                        revealedSourceCount: model.tape.source.length);
                    if (tap != null) {
                      setState(() {
                        _inspected = _selected = tap;
                        _column = column;
                        _box = box;
                        _inspectedPriceUnits = box * model.boxUnits;
                      });
                    }
                  },
                  onScaleStart: (event) =>
                      _beginScale(event, left, top, rows, count),
                  onScaleUpdate: (event) => _scale(
                      event,
                      Size(bounds.maxWidth, bounds.maxHeight),
                      left,
                      top,
                      rows,
                      count,
                      rulerWidth),
                  onScaleEnd: (_) {
                    _drag = Offset.zero;
                    _pinch = null;
                  },
                  child: CustomPaint(
                    key: const Key('preview34-point-figure-plot'),
                    painter: _Board(
                        cells,
                        model,
                        left,
                        top,
                        count,
                        rows,
                        _column,
                        _box,
                        _cell,
                        palette.line,
                        palette.muted,
                        palette.accent),
                    size: Size(bounds.maxWidth, bounds.maxHeight),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          if (selection == null)
            Text(
                l('الإغلاق المحدد لا ينتج صندوقًا بهذا الإعداد.',
                    'The inspected close emits no box at this setting.'),
                key:
                    const Key('preview34-point-figure-inspection-unavailable')),
        ],
        if (model != null && selection != null) ...[
          Text(
              l('مستوى الصندوق المحسوب: ${model.exactPriceForBox(_box)}',
                  'Synthetic box level: ${model.exactPriceForBox(_box)}'),
              key: const Key('preview34-point-figure-level')),
          Text(
              l('إغلاق السوق الأصلي: ${selection.market.candle.close}',
                  'Original market close: ${selection.market.candle.close}'),
              key: const Key('preview34-point-figure-market')),
          Text(
              DateTime.fromMillisecondsSinceEpoch(selection.market.closeUtcMs,
                      isUtc: true)
                  .toIso8601String(),
              textDirection: TextDirection.ltr,
              key: const Key('preview34-point-figure-source-time'),
              style: TextStyle(color: palette.muted, fontSize: 12)),
          if (column != null)
            _columnReceipt(context, model, column, selection.eventIndex),
          if (original != null &&
              original.confirmed &&
              widget.onLocateCandle != null &&
              widget.canLocateCandle?.call(original) == true)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('preview34-point-figure-locate-candle'),
                onPressed: () => widget.onLocateCandle!(original),
                icon: const Icon(Icons.my_location),
                label: Text(
                  l('حدّدها على شارت الشموع', 'Locate on candle chart'),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: palette.ink,
                  minimumSize: const Size(44, 44),
                ),
              ),
            ),
        ],
      ]),
    );
  }

  Widget _field(Key key, TextEditingController controller, String label,
          {bool decimal = false}) =>
      TextField(
        key: key,
        controller: controller,
        textDirection: TextDirection.ltr,
        inputFormatters: [
          TextInputFormatter.withFunction((old, next) {
            if (!next.composing.isCollapsed) return next;
            // All substituted code points are single UTF-16 code units. Keep
            // both the cursor/selection and any active IME composition intact.
            return next.copyWith(text: _plain(next.text));
          })
        ],
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        decoration: InputDecoration(isDense: true, labelText: label),
      );

  Widget _nav(String key, String label, String caption, VoidCallback? action) =>
      SizedBox(
        width: key == 'latest' || key == 'inspection' ? 72 : 44,
        child: PreviewAction(
          key: Key('preview34-point-figure-$key'),
          label: label,
          showLabel: true,
          horizontalPadding: 4,
          visibleLabel: caption,
          onPressed: action == null ? null : () => setState(action),
        ),
      );
}

TextPainter _priceLabel(String value, Color color) => TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontFamily: 'sans-serif',
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

class _Board extends CustomPainter {
  const _Board(
      this.cells,
      this.model,
      this.left,
      this.top,
      this.columns,
      this.rows,
      this.selectedColumn,
      this.selectedBox,
      this.cell,
      this.grid,
      this.labels,
      this.accent);
  final List<_Mark> cells;
  final PineClosePointFigure model;
  final int left, top, columns, rows, selectedColumn, selectedBox;
  final double cell;
  final Color grid, labels, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final width = columns * cell, height = rows * cell;
    final paint = Paint()..color = grid;
    for (var i = 0; i <= columns; i++) {
      final x = i * cell;
      canvas.drawLine(Offset(x, 0), Offset(x, height), paint);
    }
    for (var i = 0; i <= rows; i++) {
      final y = i * cell;
      canvas.drawLine(Offset(0, y), Offset(width, y), paint);
    }
    final selectedRow = top - selectedBox;
    final selectedVisible = selectedColumn >= left &&
        selectedColumn < left + columns &&
        selectedRow >= 0 &&
        selectedRow < rows;
    for (var i = 0; i < rows; i++) {
      final selected = selectedVisible && i == selectedRow;
      if (!selected && i != 0 && i != rows - 1 && i % 3 != 0) continue;
      final label = _priceLabel(
          model.exactPriceForBox(top - i), selected ? accent : labels)
        ..layout();
      final gutter =
          size.width - width - 2 * _PointFigurePanelState._rulerInset;
      if (gutter > 0) {
        // Extreme constraints never silently replace the decimal suffix
        // with an ellipsis; the original level readout remains full size.
        final fit = math.min(1.0, gutter / label.width);
        canvas.save();
        canvas.translate(width + _PointFigurePanelState._rulerInset,
            (i + .5) * cell - label.height * fit / 2);
        canvas.scale(fit);
        label.paint(canvas, Offset.zero);
        canvas.restore();
      }
      label.dispose();
    }
    if (selectedColumn >= left &&
        selectedColumn < left + columns &&
        selectedBox <= top &&
        selectedBox > top - rows) {
      final x = (selectedColumn - left + .5) * cell;
      final y = (top - selectedBox + .5) * cell;
      paint.color = accent.withValues(alpha: .55);
      canvas.drawLine(Offset(x, 0), Offset(x, height), paint);
      canvas.drawLine(Offset(0, y), Offset(width, y), paint);
    }
    final segments = <int, int>{};
    for (final mark in cells) {
      segments[mark.column] = mark.segment;
      final x = (mark.column - left + .5) * cell;
      final y = (top - mark.box + .5) * cell;
      const r = 5.2;
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..color =
            mark.rising ? const Color(0xff089981) : const Color(0xfff23645);
      if (mark.rising) {
        canvas.drawLine(Offset(x - r, y - r), Offset(x + r, y + r), paint);
        canvas.drawLine(Offset(x - r, y + r), Offset(x + r, y - r), paint);
      } else {
        canvas.drawCircle(Offset(x, y), r, paint);
      }
    }
    int? previous;
    for (final entry in segments.entries) {
      if (previous != null && entry.value != previous) {
        final x = (entry.key - left) * cell;
        paint
          ..color = labels
          ..strokeWidth = 1;
        for (var y = 0.0; y < height; y += 7) {
          canvas.drawLine(Offset(x, y), Offset(x, y + 4), paint);
        }
      }
      previous = entry.value;
    }
    for (var i = 0;
        i < columns && left + i <= model.tape.events.last.column;
        i += 3) {
      _text(canvas, '#${left + i + 1}', Offset(i * cell + 2, height + 3), 58);
    }
  }

  void _text(Canvas canvas, String value, Offset position, double width) {
    final text = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        text: TextSpan(
            text: value,
            style: TextStyle(
                color: labels, fontSize: 10, fontFamily: 'sans-serif')))
      ..layout(maxWidth: width);
    text.paint(canvas, position);
    text.dispose();
  }

  @override
  bool shouldRepaint(covariant _Board old) => true;
}
