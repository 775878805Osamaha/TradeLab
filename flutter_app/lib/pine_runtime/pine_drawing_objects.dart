part of 'pine_viewport_gesture_pane.dart';

enum _DrawingObjectAction { select, locate, visibility, duplicate, delete }

String _drawingObjectLabel(BuildContext context, PineWitnessDrawingKind kind) {
  String l(String ar, String en) => previewLabel(context, ar, en);
  return switch (kind) {
    PineWitnessDrawingKind.trend => l('خط الاتجاه', 'Trend line'),
    PineWitnessDrawingKind.horizontal => l('خط أفقي', 'Horizontal line'),
    PineWitnessDrawingKind.vertical => l('خط عمودي', 'Vertical line'),
    PineWitnessDrawingKind.horizontalRay => l('شعاع أفقي', 'Horizontal ray'),
    PineWitnessDrawingKind.ray => l('شعاع', 'Ray'),
    PineWitnessDrawingKind.arrow => l('سهم', 'Arrow'),
    PineWitnessDrawingKind.trendAngle => l('زاوية الاتجاه', 'Trend angle'),
    PineWitnessDrawingKind.extendedLine => l('خط ممتد', 'Extended line'),
    PineWitnessDrawingKind.crossLine => l('خط متقاطع', 'Cross line'),
    PineWitnessDrawingKind.rotatedRectangle => l('مستطيل مائل', 'Rotated rectangle'),
    PineWitnessDrawingKind.priceNote => l('ملاحظة سعرية', 'Price note'),
    PineWitnessDrawingKind.curve => l('منحنى', 'Curve'),
    PineWitnessDrawingKind.doubleCurve => l('منحنى مزدوج', 'Double curve'),
    PineWitnessDrawingKind.path => l('مسار بأسهم', 'Path'),
    PineWitnessDrawingKind.polyline => l('خط متعدد النقاط', 'Polyline'),
    PineWitnessDrawingKind.priceLabel => l('ملصق السعر', 'Price label'),
    PineWitnessDrawingKind.pin => l('دبوس ملاحظة', 'Pin'),
    PineWitnessDrawingKind.fibSpeedFan => l('مروحة مقاومة فيبوناتشي', 'Fib speed resistance fan'),
    PineWitnessDrawingKind.fibSpeedArcs => l('أقواس مقاومة فيبوناتشي', 'Fib speed resistance arcs'),
    PineWitnessDrawingKind.positionScenario => l('سيناريو سعري يدوي', 'Position scenario'),
    PineWitnessDrawingKind.elliottImpulse => l('موجة إليوت الدافعة', 'Elliott impulse wave'),
    PineWitnessDrawingKind.elliottCorrection => l('موجة إليوت التصحيحية', 'Elliott correction wave'),
    PineWitnessDrawingKind.elliottTriangle => l('مثلث موجات إليوت', 'Elliott triangle wave'),
    PineWitnessDrawingKind.elliottDoubleCombo => l('تركيب إليوت المزدوج', 'Elliott double combo'),
    PineWitnessDrawingKind.elliottTripleCombo => l('تركيب إليوت الثلاثي', 'Elliott triple combo'),
    PineWitnessDrawingKind.brush => l('فرشاة حرة', 'Brush'),
    PineWitnessDrawingKind.highlighter => l('قلم تظليل', 'Highlighter'),
    PineWitnessDrawingKind.anchoredText => l('نص ثابت على الشاشة', 'Anchored text'),
    PineWitnessDrawingKind.chartText => l('نص على الشارت', 'Chart text'),
    PineWitnessDrawingKind.signpost => l('لافتة عمودية', 'Signpost'),
    PineWitnessDrawingKind.callout => l('شرح بإشارة', 'Callout'),
    PineWitnessDrawingKind.circle => l('دائرة', 'Circle'),
    PineWitnessDrawingKind.rectangle => l('مستطيل', 'Rectangle'),
    PineWitnessDrawingKind.ellipse => l('شكل بيضاوي', 'Ellipse'),
    PineWitnessDrawingKind.triangle => l('مثلث', 'Triangle'),
    PineWitnessDrawingKind.abcd => l('نموذج ABCD', 'ABCD pattern'),
    PineWitnessDrawingKind.xabcd => l('نموذج XABCD', 'XABCD pattern'),
    PineWitnessDrawingKind.cypher => l('نموذج سايفر', 'Cypher pattern'),
    PineWitnessDrawingKind.gannBox => l('صندوق غان', 'Gann box'),
    PineWitnessDrawingKind.gannFan => l('مروحة غان', 'Gann fan'),
    PineWitnessDrawingKind.fibTimeZone => l('مناطق فيبوناتشي الزمنية', 'Fib time zone'),
    PineWitnessDrawingKind.trendFibTime => l('فيبوناتشي زمني للاتجاه', 'Trend-based Fib time'),
    PineWitnessDrawingKind.fibExtension =>
      l('امتداد فيبوناتشي', 'Trend-based Fib extension'),
    PineWitnessDrawingKind.fibonacci =>
      l('تصحيح فيبوناتشي', 'Fibonacci retracement'),
    PineWitnessDrawingKind.measure =>
      l('قياس السعر والوقت', 'Measure price and time'),
    PineWitnessDrawingKind.priceRange => l('نطاق السعر', 'Price range'),
    PineWitnessDrawingKind.timeRange => l('نطاق الوقت', 'Time range'),
    PineWitnessDrawingKind.disjointChannel => l('قناة متوازية مزاحة', 'Disjoint channel'),
    PineWitnessDrawingKind.flatChannel => l('قناة بحدّ أفقي', 'Flat top/bottom'),
    PineWitnessDrawingKind.priceChannel =>
      l('قناة سعرية متوازية', 'Price parallel channel'),
    PineWitnessDrawingKind.longPosition =>
      l('رسم مركز شراء', 'Long position drawing'),
    PineWitnessDrawingKind.shortPosition =>
      l('رسم مركز بيع', 'Short position drawing'),
    PineWitnessDrawingKind.anchoredVwap =>
      l('متوسط مرجّح بالحجم من نقطة', 'Anchored VWAP'),
    PineWitnessDrawingKind.regression =>
      l('اتجاه الانحدار', 'Regression trend'),
    PineWitnessDrawingKind.channel => l('قناة متوازية', 'Parallel channel'),
  };
}

/// This surface uses only a live list of already-revealed objects. Closing or
/// invalidating the chart scope retires any sheet callbacks.
final class _PineDrawingObjects extends StatelessWidget {
  const _PineDrawingObjects({
    required this.revision,
    required this.items,
    required this.canSelect,
    required this.canLocate,
    required this.canDuplicate,
    required this.apply,
    required this.groupHidden,
    required this.dataStatus,
  });

  final Listenable revision;
  final List<PineWitnessTrend> Function() items;
  final bool Function(PineWitnessTrend) canSelect, canLocate;
  final Future<bool> Function(PineWitnessTrend, _DrawingObjectAction) apply;
  final bool Function() groupHidden, canDuplicate;
  final String? Function(BuildContext, PineWitnessTrend) dataStatus;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: revision,
        builder: (context, _) {
          String l(String ar, String en) => previewLabel(context, ar, en);
          final p = PreviewPalette.of(context);
          final drawings = items();
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (groupHidden())
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                          l('كل الرسومات مخفية من قائمة الأدوات.',
                              'All drawings are hidden from Drawing tools.'),
                          style: TextStyle(color: p.muted)),
                    ),
                  if (drawings.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(l('لا توجد رسومات للشموع المعروضة',
                          'No drawings on revealed candles')),
                    ),
                  for (final (index, drawing) in drawings.indexed)
                    _row(context, drawing, index),
                ]),
          );
        },
      );

  Widget _row(BuildContext context, PineWitnessTrend drawing, int index) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final label = '${_drawingObjectLabel(context, drawing.kind)} ${index + 1}';
    final sourceStatus = dataStatus(context, drawing);
    final status = drawing.hidden ? l('مخفي', 'Hidden') : l('ظاهر', 'Shown');
    final selectable = canSelect(drawing);
    final locate = !selectable && canLocate(drawing);
    Widget action(String id, String caption, String role,
            _DrawingObjectAction command,
            {bool enabled = true}) =>
        IntrinsicWidth(
            child: PreviewAction(
          key: ValueKey('drawing-object-$id-$index'),
          label: '$role: $label',
          visibleLabel: caption,
          showLabel: true,
          onPressed: !enabled
              ? null
              : () async {
                  final done = await apply(drawing, command);
                  if (done &&
                      (command == _DrawingObjectAction.select ||
                          command == _DrawingObjectAction.locate) &&
                      context.mounted && ModalRoute.of(context)?.isCurrent == true) {
                    Navigator.pop(context);
                  }
                },
        ));
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
          Text(
              drawing.positionLocked
                  ? '$status · ${l('الموضع مقفل', 'Position locked')}'
                  : status,
              style: TextStyle(color: p.muted, fontSize: 12)),
          if (sourceStatus != null)
            Text(sourceStatus, style: TextStyle(color: p.muted, fontSize: 12)),
          if (drawing.note.isNotEmpty)
            Text(drawing.note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 12)),
          Wrap(spacing: 4, children: [
            if (locate)
              action('locate', l('انتقل', 'Locate'),
                  l('انتقل إلى وقت الرسم', 'Locate drawing on time axis'),
                  _DrawingObjectAction.locate)
            else
              action('select', l('تحديد', 'Select'),
                  l('تحديد الرسم', 'Select on chart'),
                  _DrawingObjectAction.select, enabled: selectable),
            action(
                'visibility',
                drawing.hidden ? l('إظهار', 'Show') : l('إخفاء', 'Hide'),
                drawing.hidden
                    ? l('إظهار الرسم', 'Show drawing')
                    : l('إخفاء الرسم', 'Hide drawing'),
                _DrawingObjectAction.visibility),
            action('duplicate', l('نسخ', 'Duplicate'),
                l('نسخ الرسم', 'Duplicate drawing'), _DrawingObjectAction.duplicate,
                enabled: canDuplicate()),
            action('delete', l('حذف', 'Delete'),
                l('حذف الرسم', 'Delete drawing'), _DrawingObjectAction.delete),
          ]),
        ]),
      ),
    );
  }
}
