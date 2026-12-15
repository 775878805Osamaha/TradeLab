part of 'pine_viewport_gesture_pane.dart';

/// Normalized physical coordinates within the chart plot (not the axes).
/// The UTC watermark only prevents early display on rewind. It is never
/// transformed to a point, and no candle price/time anchor is recorded.
final class PinePlotTextAnchor {
  const PinePlotTextAnchor._(this.fraction, this.availableFromUtcMs);
  final Offset fraction;
  final int availableFromUtcMs;

  static PinePlotTextAnchor? fromFractions(
      double x, double y, int availableFrom) {
    if (!x.isFinite ||
        !y.isFinite ||
        x < 0 ||
        x > 1 ||
        y < 0 ||
        y > 1 ||
        availableFrom < 0) return null;
    return PinePlotTextAnchor._(Offset(x, y), availableFrom);
  }

  static PinePlotTextAnchor? pick(Offset point, Size plot, int availableFrom) =>
      !plot.isFinite || plot.isEmpty
          ? null
          : fromFractions(
              point.dx / plot.width, point.dy / plot.height, availableFrom);

  Offset project(Size plot) =>
      Offset(fraction.dx * plot.width, fraction.dy * plot.height);

  bool revealed(List<int> times) =>
      times.isNotEmpty && times.last >= availableFromUtcMs;

  PinePlotTextAnchor availableFrom(int utc) =>
      PinePlotTextAnchor._(fraction, math.max(utc, availableFromUtcMs));
}

/// The first original price is content; the second original candle/price
/// positions the text box. No inferred timestamp or price is created.
final class PinePriceAnnotationGeometry {
  const PinePriceAnnotationGeometry(this.point, this.labelPoint, this.clip,
      {this.hasLeader = true});
  final bool hasLeader;
  final Offset point, labelPoint;
  final Rect clip;

  bool get visiblePoint =>
      !clip.isEmpty &&
      point.dx >= clip.left &&
      point.dx <= clip.right &&
      point.dy >= clip.top &&
      point.dy <= clip.bottom;

  Rect get pinHitBounds =>
      Rect.fromCenter(center: point.translate(0, -7), width: 32, height: 32)
          .intersect(clip);

  bool hitPin(Offset at) => visiblePoint && pinHitBounds.contains(at);

  /// A one-anchor label has a display-space offset, not a second invented
  /// price/time. Its single market point must be visible.
  static PinePriceAnnotationGeometry? atPoint(Offset point, Rect clip) {
    if (!point.isFinite || clip.isEmpty) return null;
    final boxPoint = Offset(
      (point.dx + (point.dx > clip.center.dx ? -58 : 58))
          .clamp(clip.left, clip.right),
      (point.dy - 21).clamp(clip.top, clip.bottom),
    );
    final result = PinePriceAnnotationGeometry(point, boxPoint, clip);
    return result.visiblePoint ? result : null;
  }

  /// Exact round-trip source for semantics and the editor. Formatting the
  /// visible card never modifies either of the persisted market anchors.
  static String content(PineWitnessTrend drawing, {required bool arabic}) =>
      _content(drawing, arabic: arabic, exact: true);

  static String _content(PineWitnessTrend drawing,
      {required bool arabic, bool exact = false, int? priceDigits}) {
    if (!drawing.kind.hasPriceText) return drawing.note;
    final value = drawing.first.price;
    final price = exact ? value.toString() : formattedPrice(value, priceDigits);
    return [
      arabic ? 'السعر: \u2066$price\u2069' : 'Price: $price',
      if (drawing.kind == PineWitnessDrawingKind.priceNote &&
          drawing.note.isNotEmpty)
        drawing.note,
    ].join('\n');
  }

  static String formattedPrice(double value, int? digits) {
    // The chart chrome controls visual decimal places, not instrument tick
    // size. For very small nonzero or extreme values, avoid a misleading
    // zero or the fixed-point formatter's unsupported exponential range.
    if (digits != null && value.abs() < 1e21) {
      final bounded = digits.clamp(0, 12);
      final fixed = value.toStringAsFixed(bounded);
      if (value == 0 || double.tryParse(fixed) != 0) {
        return ChartPriceTextFormatter.price(value == 0 ? 0 : value, bounded);
      }
    }
    final short = value.toStringAsPrecision(8).split('e');
    final mantissa = short.first.contains('.')
        ? short.first
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '')
        : short.first;
    return short.length == 1 ? mantissa : '${mantissa}e${short.last}';
  }

  PineAnnotationCard? layout(
      PineWitnessTrend drawing, TextStyle? style, TextDirection direction,
      {int? priceDigits}) {
    if (clip.width < 56 ||
        clip.height < 28 ||
        labelPoint.dx < clip.left ||
        labelPoint.dx > clip.right ||
        labelPoint.dy < clip.top ||
        labelPoint.dy > clip.bottom) return null;
    final label = _content(drawing,
        arabic: direction == TextDirection.rtl, priceDigits: priceDigits);
    if (label.isEmpty) return null;
    final textStyle = (style ?? const TextStyle(fontSize: 11)).copyWith(
      fontSize: (style?.fontSize ?? 11).clamp(11, 16),
    );
    final painter = TextPainter(
      text: TextSpan(text: label, style: textStyle),
      textDirection: direction,
      textAlign:
          direction == TextDirection.rtl ? TextAlign.right : TextAlign.left,
      maxLines: 4,
      ellipsis: '…',
    )..layout(maxWidth: math.min(205, clip.width - 18));
    final width = painter.width + 16;
    final height = painter.height + 12;
    if (height > clip.height || width > clip.width) {
      painter.dispose();
      return null;
    }
    final left =
        (labelPoint.dx - width / 2).clamp(clip.left, clip.right - width);
    final top =
        (labelPoint.dy - height / 2).clamp(clip.top, clip.bottom - height);
    final box = Rect.fromLTWH(left, top, width, height);
    return PineAnnotationCard(
      box,
      painter,
      Offset(point.dx.clamp(box.left, box.right),
          point.dy.clamp(box.top, box.bottom)),
    );
  }

  bool hit(PineAnnotationCard card, Offset position) =>
      clip.contains(position) &&
      (card.box.inflate(5).contains(position) ||
          hasLeader &&
              PineWitnessTrend.distanceToSegment(
                      position, point, card.leaderEnd) <=
                  7);
}

final class PineAnnotationCard {
  const PineAnnotationCard(this.box, this.text, this.leaderEnd);
  final Rect box;
  final TextPainter text;
  final Offset leaderEnd;
  void dispose() => text.dispose();
}

final class _AnnotationTextEditor extends StatefulWidget {
  const _AnnotationTextEditor(this.drawing);
  final PineWitnessTrend drawing;

  @override
  State<_AnnotationTextEditor> createState() => _AnnotationTextEditorState();
}

final class _AnnotationTextEditorState extends State<_AnnotationTextEditor> {
  late final _text = TextEditingController(text: widget.drawing.note);
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.drawing.kind.hasPriceText) ...[
            Text(previewLabel(
                context, 'سعر النقطة الأصلي', 'Exact anchor price')),
            SelectableText(
              widget.drawing.first.price.toString(),
              key: const Key('annotation-exact-source-price'),
              textDirection: TextDirection.ltr,
            ),
          ],
          if (widget.drawing.kind != PineWitnessDrawingKind.priceLabel)
            TextField(
              key: const Key('annotation-text-field'),
              controller: _text,
              maxLength: PineWitnessTrend.maxNoteLength,
              maxLines: 1,
              enableIMEPersonalizedLearning: false,
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
              decoration: InputDecoration(
                labelText: previewLabel(context, 'نص الشرح', 'Annotation text'),
                errorText: !_invalid
                    ? null
                    : previewLabel(context, 'أدخل نصًا قصيرًا في سطر واحد.',
                        'Enter short text on a single line.'),
              ),
            ),
          Wrap(spacing: 8, children: [
            IntrinsicWidth(
                child: PreviewAction(
              key: const Key('annotation-text-cancel'),
              label: widget.drawing.kind == PineWitnessDrawingKind.priceLabel
                  ? previewLabel(context, 'إغلاق التفاصيل', 'Close details')
                  : previewLabel(context, 'إلغاء', 'Cancel'),
              showLabel: true,
              onPressed: () => Navigator.pop(context),
            )),
            IntrinsicWidth(
                child: PreviewAction(
              key: const Key('annotation-text-apply'),
              label: previewLabel(context, 'تطبيق النص', 'Apply text'),
              showLabel: true,
              selected: true,
              onPressed: () {
                final value = _text.text.trim();
                if (!PineWitnessTrend.validNote(value) ||
                    (widget.drawing.kind.requiresAnnotationText &&
                        value.isEmpty)) {
                  setState(() => _invalid = true);
                  return;
                }
                Navigator.pop(context, value);
              },
            )),
          ]),
        ]),
      );
}
