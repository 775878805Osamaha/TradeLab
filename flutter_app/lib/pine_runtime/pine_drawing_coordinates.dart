part of 'pine_viewport_gesture_pane.dart';

typedef PineMarketCoordinatePair = ({
  PineWitnessAnchor first,
  PineWitnessAnchor last
});

/// The exact coordinate editor uses original revealed candle opens, never
/// a rounded timestamp, chart ordinal, or an estimated bucket.
abstract final class PineDrawingMarketCoordinates {
  static bool validCompoundDraft(PineWitnessDrawingKind kind,
      List<PineWitnessAnchor> points, List<int> revealed,
      {required bool logarithmic}) {
    if (!kind.isWaveCombo || points.isEmpty ||
        points.length >= kind.waveLabels.length) return false;
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      if (!point.price.isFinite || (logarithmic && point.price <= 0) ||
          PineWitnessTrend._indexOfTime(revealed, point.openUtcMs) == null ||
          (i > 0 && point.openUtcMs <= points[i-1].openUtcMs)) return false;
    }
    return true;
  }

  static List<PineWitnessAnchor> anchors(PineWitnessTrend drawing) =>
      drawing.kind.isWave
          ? PineWaveGeometry.anchors(drawing)
          : drawing.kind.isHarmonic
              ? PineHarmonicGeometry.anchors(drawing)
              : drawing.kind.isChain
                  ? PinePolylineGeometry.anchors(drawing)
                  : [
              drawing.first,
              if (!drawing.kind.hasExactSinglePoint) drawing.last,
              if (drawing.kind.hasExactThirdPoint)
                if (drawing.channelAnchor case final basis?) basis,
              if (drawing.kind.hasExactFourthPoint)
                if (drawing.fourthAnchor case final bend?) bend,
            ];

  static bool validAnchors(PineWitnessDrawingKind kind,
      List<PineWitnessAnchor> points, List<int> revealed,
      {required bool logarithmic, bool closed = false, int arrows = 0}) {
    if (kind.isChain) {
      return PinePolylineGeometry.valid(kind, points, closed: closed, arrows: arrows) &&
          points.every((p) => (!logarithmic || p.price > 0) &&
              PineWitnessTrend._indexOfTime(revealed, p.openUtcMs) != null);
    }
    if (kind.isHarmonic) {
      return PineHarmonicGeometry.valid(kind, points) && points.every((p) =>
          (!logarithmic || p.price > 0) &&
          PineWitnessTrend._indexOfTime(revealed, p.openUtcMs) != null);
    }
    if (kind.hasExactSinglePoint) {
      return points.length == 1 && points.single.price.isFinite &&
          (!logarithmic || points.single.price > 0) &&
          PineWitnessTrend._indexOfTime(revealed, points.single.openUtcMs) != null;
    }
    if (kind.hasExactThirdPoint) {
      if (points.length != (kind.hasExactFourthPoint ? 4 : 3) ||
          !_validPair(kind, (first: points[0], last: points[1]), revealed,
              logarithmic: logarithmic)) return false;
      final basis = points[2];
      final x2 = PineWitnessTrend._indexOfTime(revealed, basis.openUtcMs);
      if (!basis.price.isFinite || (logarithmic && basis.price <= 0) ||
          x2 == null) return false;
      if (kind.hasExactFourthPoint) {
        final bend = points[3];
        if (!bend.price.isFinite || (logarithmic && bend.price <= 0) ||
            PineWitnessTrend._indexOfTime(revealed, bend.openUtcMs) == null) {
          return false;
        }
      }
      if (kind.isPosition) {
        final a = points[0], b = points[1];
        return (a.openUtcMs != b.openUtcMs || a.openUtcMs != basis.openUtcMs) &&
            PinePositionDistances.validate(kind, a.price, b.price, basis.price) != null;
      }
      if (kind.isRawChannel) {
        final first = points[0], last = points[1];
        final x0 = PineWitnessTrend._indexOfTime(revealed, first.openUtcMs)!;
        final x1 = PineWitnessTrend._indexOfTime(revealed, last.openUtcMs)!;
        if (x0 == x1) return false;
        // Geometry follows the raw-price line in candle-index space even
        // when its display is logarithmic or the UTC feed contains gaps.
        final slope = (last.price - first.price) / (x1 - x0);
        final offset = basis.price - (first.price + (x2 - x0) * slope);
        return slope.isFinite && offset.isFinite &&
            (kind == PineWitnessDrawingKind.flatChannel
                ? slope != 0
                : offset.abs() > math.max(1, basis.price.abs()) * 1e-10);
      }
      if (kind != PineWitnessDrawingKind.triangle &&
          kind != PineWitnessDrawingKind.rotatedRectangle) return true;
      final x0 = PineWitnessTrend._indexOfTime(revealed, points[0].openUtcMs)!;
      final x1 = PineWitnessTrend._indexOfTime(revealed, points[1].openUtcMs)!;
      double y(PineWitnessAnchor p) => logarithmic ? math.log(p.price) : p.price;
      final y0 = y(points[0]);
      final area = (x1 - x0) * (y(basis) - y0) -
          (x2 - x0) * (y(points[1]) - y0);
      return area.isFinite && area != 0;
    }
    if (!kind.isWave) {
      return points.length == 2 &&
          valid(kind, (first: points[0], last: points[1]), revealed,
              logarithmic: logarithmic);
    }
    return PineWaveGeometry.valid(kind, points) &&
        points.every((point) =>
            (!logarithmic || point.price > 0) &&
            PineWitnessTrend._indexOfTime(revealed, point.openUtcMs) != null);
  }

  static String utcLabel(int openUtcMs) =>
      DateTime.fromMillisecondsSinceEpoch(openUtcMs, isUtc: true)
          .toIso8601String()
          .replaceFirst('T', ' ')
          .replaceFirst('Z', '');

  static int? candleIndex(String input, List<int> revealed) {
    final normalized = PinePositionScenario._normalizeNumber(input);
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,3}))?Z?$',
    ).firstMatch(normalized);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final hour = int.parse(match[4]!);
    final minute = int.parse(match[5]!);
    final second = int.parse(match[6]!);
    final millisecond = int.parse((match[7] ?? '').padRight(3, '0'));
    final utc =
        DateTime.utc(year, month, day, hour, minute, second, millisecond);
    // DateTime.utc normalizes overflow. Reject it instead of silently
    // selecting another real candle (e.g. February 30).
    if (utc.year != year ||
        utc.month != month ||
        utc.day != day ||
        utc.hour != hour ||
        utc.minute != minute ||
        utc.second != second ||
        utc.millisecond != millisecond) return null;
    return PineWitnessTrend._indexOfTime(revealed, utc.millisecondsSinceEpoch);
  }

  static PineWitnessAnchor? parse(
      String time, String price, List<int> revealed) {
    final index = candleIndex(time, revealed);
    final raw = double.tryParse(PinePositionScenario._normalizeNumber(price));
    return index == null || raw == null || !raw.isFinite
        ? null
        : (openUtcMs: revealed[index], price: raw);
  }

  static bool valid(PineWitnessDrawingKind kind,
      PineMarketCoordinatePair coords, List<int> revealed,
      {required bool logarithmic}) =>
      !kind.hasExactThirdPoint && !kind.hasExactSinglePoint &&
      _validPair(kind, coords, revealed, logarithmic: logarithmic);

  static bool _validPair(PineWitnessDrawingKind kind,
      PineMarketCoordinatePair coords, List<int> revealed,
      {required bool logarithmic}) {
    final (first: a, last: b) = coords;
    return kind.hasExactMarketCoordinates &&
        a.price.isFinite &&
        b.price.isFinite &&
        // Gann slope and Fib range must be representable before projection.
        (!(kind.isGann || kind == PineWitnessDrawingKind.fibonacci ||
                kind == PineWitnessDrawingKind.fibExtension) ||
            (b.price - a.price).isFinite) &&
        (!logarithmic || (a.price > 0 && b.price > 0)) &&
        PineWitnessTrend._indexOfTime(revealed, a.openUtcMs) != null &&
        PineWitnessTrend._indexOfTime(revealed, b.openUtcMs) != null &&
        PineWitnessTrend.hasArea(kind, a, b);
  }
}

final class _DrawingCoordinateEditor extends StatefulWidget {
  _DrawingCoordinateEditor(PineWitnessTrend line, this.times,
      {required this.logarithmic})
      : kind = line.kind,
        points = PineDrawingMarketCoordinates.anchors(line),
        closed = line.polyClosed,
        arrows = line.pathArrows,
        draft = false;
  const _DrawingCoordinateEditor.waveDraft(this.kind, this.points, this.times,
      {required this.logarithmic}) : draft = true, closed = false, arrows = 0;

  final PineWitnessDrawingKind kind;
  final List<PineWitnessAnchor> points;
  final bool draft, closed;
  final int arrows;
  final List<int> times;
  final bool logarithmic;
  @override
  State<_DrawingCoordinateEditor> createState() =>
      _DrawingCoordinateEditorState();
}

final class _DrawingCoordinateEditorState
    extends State<_DrawingCoordinateEditor> {
  late final times = [
    for (final p in widget.points)
      TextEditingController(
          text: PineDrawingMarketCoordinates.utcLabel(p.openUtcMs)),
  ];
  late final prices = [
    for (final p in widget.points)
      TextEditingController(text: p.price.toString()),
  ];
  int anchor = 0;
  bool get _sharedTime => widget.kind == PineWitnessDrawingKind.signpost;
  int get _timeSlot => _sharedTime ? 0 : anchor;
  bool invalid = false;

  @override
  void dispose() {
    for (final controller in [...times, ...prices]) {
      controller.dispose();
    }
    super.dispose();
  }

  void step(int target) {
    setState(() {
      times[_timeSlot].text =
          PineDrawingMarketCoordinates.utcLabel(widget.times[target]);
      invalid = false;
    });
  }

  void submit() {
    final points = <PineWitnessAnchor>[];
    for (var i = 0; i < times.length; i++) {
      final value = PineDrawingMarketCoordinates.parse(
          times[_sharedTime ? 0 : i].text, prices[i].text, widget.times);
      if (value == null) {
        setState(() => invalid = true);
        return;
      }
      points.add(value);
    }
    final valid = widget.draft
        ? PineDrawingMarketCoordinates.validCompoundDraft(widget.kind, points,
            widget.times, logarithmic: widget.logarithmic)
        : PineDrawingMarketCoordinates.validAnchors(widget.kind, points,
            widget.times, logarithmic: widget.logarithmic,
            closed: widget.closed, arrows: widget.arrows);
    if (!valid) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, List<PineWitnessAnchor>.unmodifiable(points));
  }

  String _wavePointLabel(int index) {
    final labels = widget.kind.waveLabels;
    final tag = labels[index];
    if (tag != 'X') return tag;
    final occurrence = 'X'.allMatches(labels.substring(0, index + 1)).length;
    return 'X$occurrence';
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    int? admittedIndex(int i) => PineDrawingMarketCoordinates.candleIndex(
        times[i].text, widget.times);
    final index = admittedIndex(_timeSlot);
    final ordered = widget.kind.isWave || widget.kind.isHarmonic;
    final lower = ordered && anchor > 0 ? admittedIndex(anchor - 1) : null;
    final upper = ordered && anchor + 1 < times.length
        ? admittedIndex(anchor + 1) : null;
    int? adjacent(int delta) {
      if (index == null) return null;
      final target = index + delta;
      if (target < 0 || target >= widget.times.length ||
          (lower != null && target <= lower) ||
          (upper != null && target >= upper)) return null;
      return target;
    }

    final previous = adjacent(-1), next = adjacent(1);
    final allIndices = List<int?>.generate(times.length, admittedIndex);
    List<int>? shift(int direction) =>
        stepDrawingAnchors(allIndices, widget.times.length, direction);
    void shiftAll(List<int> shifted) {
      FocusScope.of(context).unfocus();
      setState(() {
        for (var i = 0; i < shifted.length; i++) {
          times[i].text = PineDrawingMarketCoordinates.utcLabel(
              widget.times[shifted[i]]);
        }
        invalid = false;
      });
    }

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_sharedTime
            ? l('وقت واحد للنقطتين، ولكل نقطة سعرها الخاص.',
                'Both points share one candle open and have separate prices.')
            : l('عدّل سعر النقطة ووقت افتتاح شمعة معروضة فقط.',
                'Edit the raw price and open time of an already revealed candle.')),
        if (widget.kind.isPosition)
          Text(l('رسم توضيحي فقط؛ لا يرسل أي أمر.',
              'Drawing only. No order is placed.')),
        if (widget.kind.isChain)
          DropdownButton<int>(
            key: const Key('drawing-coordinate-chain-vertex'),
            value: anchor,
            isExpanded: true,
            menuMaxHeight: 280,
            items: [
              for (var i=0;i<times.length;i++)
                DropdownMenuItem(value:i, child:Text(l('النقطة ${i+1}', 'Point ${i+1}'))),
            ],
            onChanged: (value) {
              if (value == null) return;
              FocusScope.of(context).unfocus();
              setState(() => anchor = value);
            },
          ),
        if (times.length > 1 && !widget.kind.isChain) Wrap(spacing: 8, children: [
          for (final (i, id, ar, en) in widget.kind.isHarmonic
              ? [
                  for (var i = 0; i < times.length; i++)
                    (i, 'pivot-$i', 'نقطة ${widget.kind.patternLabels[i]}',
                        'Point ${widget.kind.patternLabels[i]}'),
                ]
              : widget.kind.isWave
              ? [
                  for (var i = 0; i < times.length; i++)
                    (i, 'pivot-$i', 'نقطة ${_wavePointLabel(i)}',
                        'Point ${_wavePointLabel(i)}'),
                ]
              : [
                  if (widget.kind.isPosition) ...[
                    (0, 'first', 'نقطة الدخول', 'Entry point'),
                    (1, 'last', 'نقطة الوقف', 'Stop point'),
                  ] else if (widget.kind.hasExactLeaderPoints || _sharedTime) ...[
                    (0, 'first', 'نقطة الإشارة', 'Annotation point'),
                    (1, 'last', 'موضع النص', 'Text box position'),
                  ] else ...[
                    (0, 'first', 'النقطة الأولى', 'First point'),
                    (1, 'last', 'النقطة الثانية', 'Second point'),
                  ],
                  if (times.length >= 3)
                    if (widget.kind.isPosition)
                      (2, 'basis', 'نقطة الهدف', 'Target point')
                    else if (widget.kind.isCurved)
                      (2, 'basis', 'نقطة الانحناء الأولى', 'First bend')
                    else if (widget.kind == PineWitnessDrawingKind.triangle)
                      (2, 'basis', 'الرأس الثالث', 'Third vertex')
                    else if (widget.kind == PineWitnessDrawingKind.rotatedRectangle)
                      (2, 'basis', 'نقطة ضبط العرض', 'Width anchor')
                    else if (widget.kind == PineWitnessDrawingKind.flatChannel)
                      (2, 'basis', 'نقطة الحد الأفقي', 'Flat rail anchor')
                    else if (widget.kind.isRawChannel)
                      (2, 'basis', 'نقطة الحد الموازي', 'Parallel rail anchor')
                    else
                      (2, 'basis', 'نقطة الإسقاط', 'Projection anchor'),
                  if (times.length == 4)
                    (3, 'fourth', 'نقطة الانحناء الثانية', 'Second bend'),
                ])
            IntrinsicWidth(
                child: PreviewAction(
              key: ValueKey('drawing-coordinate-$id'),
              label: l(ar, en),
              showLabel: true,
              selected: anchor == i,
              onPressed: () {
                FocusScope.of(context).unfocus();
                setState(() => anchor = i);
              },
            )),
        ]),
        TextField(
          key: ValueKey('drawing-coordinate-time-$_timeSlot'),
          controller: times[_timeSlot],
          textDirection: TextDirection.ltr,
          maxLength: 24,
          keyboardType: TextInputType.datetime,
          decoration: InputDecoration(
              counterText: '',
              labelText: l('افتتاح الشمعة (UTC)', 'Candle open (UTC)'),
              hintText: 'YYYY-MM-DD HH:mm:ss.SSS'),
          onChanged: (_) => setState(() => invalid = false),
        ),
        Wrap(spacing: 8, children: [
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-coordinate-previous'),
            label: l('الشمعة السابقة', 'Previous candle'),
            showLabel: true,
            onPressed: previous == null ? null : () => step(previous),
          )),
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-coordinate-next'),
            label: l('الشمعة التالية', 'Next candle'),
            showLabel: true,
            onPressed: next == null ? null : () => step(next),
          )),
        ]),
        if (times.length > 1 && !_sharedTime) Wrap(spacing: 8, children: [
          for (final direction in [-1, 1])
            IntrinsicWidth(child: PreviewAction(
              key: ValueKey('drawing-coordinate-shift-all-$direction'),
              label: direction < 0
                  ? l('إزاحة الكل شمعة للخلف', 'Shift all one candle back')
                  : l('إزاحة الكل شمعة للأمام', 'Shift all one candle forward'),
              showLabel: true,
              onPressed: switch (shift(direction)) {
                final moved? => () => shiftAll(moved),
                null => null,
              },
            )),
        ]),
        TextField(
          key: ValueKey('drawing-coordinate-price-$anchor'),
          controller: prices[anchor],
          maxLength: 32,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(
              decimal: true, signed: true),
          decoration: InputDecoration(
              counterText: '', labelText: l('السعر الأصلي', 'Raw price')),
          onChanged: (_) {
            if (invalid) setState(() => invalid = false);
          },
        ),
        if (invalid)
          Text(widget.kind.isWave
              ? l('استخدم أسعارًا صالحة وأوقات شموع معروضة بترتيب زمني دون تكرار.',
                  'Use valid prices and strictly ordered revealed candle opens.')
              : _sharedTime
                  ? l('اختر افتتاح شمعة معروضة وسعرين مختلفين.',
                      'Choose a revealed candle open and two different prices.')
                  : l('أدخل وقت افتتاح مطابقًا لشمعة معروضة وسعرًا صالحًا لكل نقطة.',
                      'Enter an exact revealed candle open and a valid price for each point.')),
        Wrap(spacing: 8, children: [
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-coordinate-cancel'),
            label: l('إلغاء', 'Cancel'),
            showLabel: true,
            onPressed: () => Navigator.pop(context),
          )),
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-coordinate-apply'),
            label: l('تطبيق الإحداثيات', 'Apply coordinates'),
            showLabel: true,
            selected: true,
            onPressed: submit,
          )),
        ]),
      ]),
    );
  }
}
