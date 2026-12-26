part of 'pine_viewport_gesture_pane.dart';

enum PineWitnessFill { original, none, strong }

final class _PineDrawingAppearance extends StatefulWidget {
  const _PineDrawingAppearance(this.initial);

  final PineWitnessTrend initial;

  @override
  State<_PineDrawingAppearance> createState() => _PineDrawingAppearanceState();
}

final class _PineDrawingAppearanceState extends State<_PineDrawingAppearance> {
  late var _draft = widget.initial;
  late final _note = TextEditingController(text: _draft.note);
  bool _invalid = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    Widget group(String title, List<Widget> choices) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(spacing: 4, runSpacing: 4, children: choices),
          ]),
        );
    Widget option(String id, String label, bool selected, VoidCallback set,
            {bool enabled = true}) =>
        IntrinsicWidth(
            child: PreviewAction(
          key: ValueKey('drawing-appearance-$id'),
          label: label,
          showLabel: true,
          selected: selected,
          onPressed: enabled ? () => setState(set) : null,
        ));
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        group(l('سماكة الخط', 'Stroke width'), [
          for (var i = 1; i <= 3; i++)
            option('width-$i', '$i', _draft.strokeWidth == i,
                () => _draft = _draft.copyWith(strokeWidth: i.toDouble())),
        ]),
        group(l('لون الرسم', 'Drawing color'), [
          for (final (i, (ar, en)) in const [
            ('السمة', 'Theme'),
            ('أزرق', 'Blue'),
            ('أخضر', 'Green'),
            ('كهرماني', 'Amber'),
          ].indexed)
            option('color-$i', l(ar, en), _draft.palette == i,
                () => _draft = _draft.copyWith(palette: i)),
        ]),
        if (!_draft.kind.isFreehand) group(l('نمط الخط', 'Line pattern'), [
          for (final (value, ar, en) in const [
            (PineWitnessLinePattern.solid, 'متصل', 'Solid'),
            (PineWitnessLinePattern.dashed, 'متقطع', 'Dashed'),
            (PineWitnessLinePattern.dotted, 'منقّط', 'Dotted'),
          ])
            option('pattern-${value.name}', l(ar, en), _draft.pattern == value,
                () => _draft = _draft.copyWith(pattern: value)),
        ]),
        if (_draft.kind.canFill && (_draft.kind != PineWitnessDrawingKind.polyline || _draft.polyClosed))
          group(l('تعبئة الشكل', 'Shape fill'), [
            for (final (value, ar, en) in const [
              (PineWitnessFill.original, 'قياسية', 'Standard'),
              (PineWitnessFill.none, 'بدون تعبئة', 'Outline only'),
              (PineWitnessFill.strong, 'أوضح', 'Stronger'),
            ])
              option('fill-${value.name}', l(ar, en), _draft.fill == value,
                  () => _draft = _draft.copyWith(fill: value)),
          ]),
        if (_draft.kind.hasEndpointArrows)
          group(l('أطراف الرسم', 'Drawing endpoints'), [
            for (final (id, bit, ar, en) in [
              ('start', PinePolylineGeometry.startArrow, 'سهم البداية', 'Start arrow'),
              ('end', PinePolylineGeometry.endArrow, 'سهم النهاية', 'End arrow'),
            ])
              option('path-$id', l(ar, en), (_draft.pathArrows & bit) != 0,
                  () => _draft = _draft.copyWith(pathArrows: _draft.pathArrows ^ bit)),
          ]),
        if (_draft.kind == PineWitnessDrawingKind.polyline)
          group(l('حدود الشكل', 'Shape boundary'), [
            option('polyline-closed', l('إغلاق الشكل', 'Closed shape'), _draft.polyClosed,
                () => _draft = _draft.copyWith(polyClosed: !_draft.polyClosed),
                enabled: _draft.polyClosed || PinePolylineGeometry.valid(
                    _draft.kind, PinePolylineGeometry.anchors(_draft), closed: true, arrows: 0)),
          ]),
        if (_draft.kind.isWave)
          group(l('نوع الموجة مع إبقاء النقاط', 'Wave form, same pivots'), [
            for (final form in _draft.kind.compatibleWaveForms)
              option('wave-form-${form.name}', _drawingObjectLabel(context, form),
                  _draft.kind == form, () => _draft = _draft.copyWith(waveForm: form)),
          ]),
        if (_draft.kind.isHarmonic || _draft.kind.isWave)
          group(l('تسميات النموذج', 'Pattern labels'), [
            option('pattern-labels', _draft.kind.isWave
                ? l('رموز نقاط الموجة', 'Wave point labels') : l('حروف النقاط', 'Point letters'),
                _draft.patternLabelsVisible, () => _draft = _draft.copyWith(
                    patternLabelsVisible: !_draft.patternLabelsVisible)),
            if (_draft.kind.isWaveCombo)
              option('wave-connectors', l('تمييز الوصلات X', 'Dash X connectors'),
                  _draft.waveConnectorAccent, () => _draft = _draft.copyWith(
                      waveConnectorAccent: !_draft.waveConnectorAccent)),
            if (_draft.kind.isHarmonic) option('pattern-ratios', l('النسب المقاسة', 'Measured ratios'),
                _draft.patternRatiosVisible, () => _draft = _draft.copyWith(
                    patternRatiosVisible: !_draft.patternRatiosVisible)),
          ]),
        if (_draft.kind.isGann)
          group(l('شبكة غان وزواياها', 'Gann grid and angles'), [
            if (_draft.kind == PineWitnessDrawingKind.gannBox)
              for (final (mask, id, ar, en) in [
                (1, 'price', 'تقسيم السعر', 'Price partitions'),
                (2, 'time', 'تقسيم الوقت', 'Time partitions'),
                (PineGannGeometry.diagonals, 'diagonals', 'أشعة الزوايا', 'Corner rays'),
              ])
                option('gann-$id', l(ar, en), (_draft.gannMask & mask) != 0,
                    () => _draft = _draft.copyWith(gannMask: _draft.gannMask ^ mask)),
            if (_draft.kind == PineWitnessDrawingKind.gannFan)
              for (final (i, (price, time)) in PineGannGeometry.fanAngles.indexed)
                option('gann-angle-$i', '$price×$time', (_draft.gannMask & (1 << i)) != 0,
                    () => _draft = _draft.copyWith(gannMask: _draft.gannMask ^ (1 << i)),
                    enabled: PineGannGeometry.validMask(_draft.kind, _draft.gannMask ^ (1 << i))),
            option('gann-labels', l('عرض التسميات', 'Show labels'),
                (_draft.gannMask & PineGannGeometry.labels) != 0,
                () => _draft = _draft.copyWith(gannMask: _draft.gannMask ^ PineGannGeometry.labels)),
          ]),
        if (_draft.kind.isRawChannel)
          group(l('حدود القناة', 'Channel boundaries'), [
            option(
                'channel-midline',
                l('خط المنتصف', 'Midline'),
                _draft.channelMidline,
                () => _draft =
                    _draft.copyWith(channelMidline: !_draft.channelMidline)),
            option(
                'channel-extend-left',
                l('تمديد لليسار', 'Extend left'),
                _draft.channelExtendLeft,
                () => _draft = _draft.copyWith(
                    channelExtendLeft: !_draft.channelExtendLeft)),
            option(
                'channel-extend-right',
                l('تمديد لليمين', 'Extend right'),
                _draft.channelExtendRight,
                () => _draft = _draft.copyWith(
                    channelExtendRight: !_draft.channelExtendRight)),
          ]),
        if (_draft.kind == PineWitnessDrawingKind.fibonacci)
          group(l('تصحيح فيبوناتشي', 'Fib retracement'), [
            option('fib-reverse', l('عكس الاتجاه', 'Reverse'),
                _draft.fibReverse,
                () => _draft = _draft.copyWith(fibReverse: !_draft.fibReverse)),
          ]),
        if (_draft.kind == PineWitnessDrawingKind.fibExtension || _draft.kind.isFibTime)
          group(_draft.kind.isFibTime
              ? l('مستويات الوقت', 'Time levels') : l('امتداد فيبوناتشي', 'Fib extension'), [
            option(
                'fib-keep-guide',
                l('خط الموجة', 'Wave guide'),
                _draft.fibGuide,
                () => _draft = _draft.copyWith(fibGuide: !_draft.fibGuide)),
            option(
                'fib-price-labels',
                _draft.kind.isFibTime ? l('عرض التسميات', 'Show labels') : l('عرض الأسعار', 'Show prices'),
                _draft.fibPrices,
                () => _draft = _draft.copyWith(fibPrices: !_draft.fibPrices)),
            option(
                'fib-reverse',
                l('عكس الاتجاه', 'Reverse'),
                _draft.fibReverse,
                () => _draft = _draft.copyWith(fibReverse: !_draft.fibReverse)),
          ]),
        if (_draft.kind == PineWitnessDrawingKind.anchoredVwap)
          group(l('مصدر السعر الأصلي', 'Raw price source'), [
            for (final (source, ar, en) in const [
              (PineAnchoredVwapSource.hlc3, 'HLC3', 'HLC3'),
              (PineAnchoredVwapSource.close, 'الإغلاق', 'Close'),
              (PineAnchoredVwapSource.open, 'الافتتاح', 'Open'),
              (PineAnchoredVwapSource.high, 'الأعلى', 'High'),
              (PineAnchoredVwapSource.low, 'الأدنى', 'Low'),
              (PineAnchoredVwapSource.hl2, 'HL2', 'HL2'),
              (PineAnchoredVwapSource.ohlc4, 'OHLC4', 'OHLC4'),
            ])
              option(
                  'vwap-${source.name}',
                  l(ar, en),
                  _draft.anchoredVwapSource == source,
                  () => _draft = _draft.copyWith(anchoredVwapSource: source)),
          ]),
        if (_draft.kind == PineWitnessDrawingKind.regression) ...[
          group(l('مصدر الانحدار', 'Regression source'), [
            for (final (source, ar, en) in const [
              (PineRegressionSource.close, 'الإغلاق', 'Close'),
              (PineRegressionSource.open, 'الافتتاح', 'Open'),
              (PineRegressionSource.high, 'الأعلى', 'High'),
              (PineRegressionSource.low, 'الأدنى', 'Low'),
            ])
              option(
                  'regression-${source.name}',
                  l(ar, en),
                  _draft.regressionSource == source,
                  () => _draft = _draft.copyWith(regressionSource: source)),
          ]),
          for (final upper in [true, false])
            group(
                upper
                    ? l('النطاق العلوي', 'Upper deviation')
                    : l('النطاق السفلي', 'Lower deviation'),
                [
                  for (var value = 0; value <= 3; value++)
                    option(
                        'regression-${upper ? 'upper' : 'lower'}-$value',
                        value == 0 ? l('إخفاء', 'Hide') : '$value σ',
                        (upper
                                ? _draft.regressionUpper
                                : _draft.regressionLower) ==
                            value,
                        () => _draft = upper
                            ? _draft.copyWith(regressionUpper: value)
                            : _draft.copyWith(regressionLower: value)),
                ]),
        ],
        if (_draft.kind != PineWitnessDrawingKind.priceLabel) ...[
        const SizedBox(height: 4),
        TextField(
          key: const Key('drawing-appearance-note'),
          controller: _note,
          maxLength: PineWitnessTrend.maxNoteLength,
          maxLines: 1,
          enableIMEPersonalizedLearning: false,
          onChanged: (_) {
            if (_invalid) setState(() => _invalid = false);
          },
          decoration: previewFieldDecoration(context,
                  label: l('ملاحظة الرسم', 'Drawing note'))
              .copyWith(
            errorText: _invalid
                ? l('اكتب ملاحظة قصيرة من سطر واحد',
                    'Enter a short, single-line note')
                : null,
          ),
        ),
        Text(
            _draft.kind == PineWitnessDrawingKind.pin
                ? l('تظهر الملاحظة عند الضغط على الدبوس.', 'Tap the pin to show its note.')
                : _draft.kind.isPriceAnnotation
                ? l('يظهر النص داخل الشرح على الشارت.', 'Text stays inside the chart annotation.')
                : l('تظهر الملاحظة عند تحديد الرسم فقط.',
                    'The note appears only when the drawing is selected.'),
            style: TextStyle(color: p.muted, fontSize: 12)),
        ],
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.end, spacing: 6, children: [
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-appearance-cancel'),
            label: l('إلغاء', 'Cancel'),
            showLabel: true,
            onPressed: () => Navigator.pop(context),
          )),
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('drawing-appearance-apply'),
            label: l('تطبيق المظهر', 'Apply appearance'),
            showLabel: true,
            selected: true,
            onPressed: () {
              final note = _note.text.trim();
              if (!PineWitnessTrend.validNote(note) ||
                  (_draft.kind.requiresAnnotationText && note.isEmpty)) {
                setState(() => _invalid = true);
                return;
              }
              Navigator.pop(context, _draft.copyWith(note: note));
            },
          )),
        ]),
      ]),
    );
  }
}
