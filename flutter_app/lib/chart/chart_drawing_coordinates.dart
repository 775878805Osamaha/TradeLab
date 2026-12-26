import 'package:flutter/material.dart';

import 'chart_annotations.dart';
import 'chart_coordinate_input.dart';

/// Editing is staged locally and committed as one undoable change.
class ChartDrawingCoordinates extends StatefulWidget {
  const ChartDrawingCoordinates({
    required this.pattern,
    required this.revealedCount,
    super.key,
  });
  final ChartPattern pattern;
  final int revealedCount;
  @override
  State<ChartDrawingCoordinates> createState() =>
      _ChartDrawingCoordinatesState();
}

class _ChartDrawingCoordinatesState extends State<ChartDrawingCoordinates> {
  late final anchors = [
    widget.pattern.start,
    if (!widget.pattern.tool.oneAnchor) widget.pattern.end,
    if (widget.pattern.offsetAnchor != null) widget.pattern.offsetAnchor!,
  ];
  late final numbers = anchors.map((a) => (a.index + 1).toString()).toList();
  late final prices = anchors.map((a) => a.price.toString()).toList();
  ChartPattern? get result {
    final parsed = <ChartAnchor>[];
    for (var i = 0; i < anchors.length; i++) {
      final number = parseChartCandleOrdinal(numbers[i], widget.revealedCount);
      final price = parseChartCoordinatePrice(prices[i]);
      if (number == null || price == null) return null;
      parsed.add(ChartAnchor(number - 1, price));
    }
    return widget.pattern.withCoordinates(
      first: parsed.first,
      last: parsed.length > 1 ? parsed[1] : parsed.first,
      third: parsed.length > 2 ? parsed[2] : null,
      revealedCount: widget.revealedCount,
    );
  }

  @override
  Widget build(BuildContext context) {
    final staged = result;
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    String label(String ar, String en) => arabic ? ar : en;
    return AlertDialog(
      title: Text(label('إحداثيات الرسم', 'Drawing coordinates')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label(
                'رقم الشمعة من 1 إلى ${widget.revealedCount} ضمن التاريخ المعروض.',
                'Candle number from 1 to ${widget.revealedCount} within revealed history.',
              ),
            ),
            for (var i = 0; i < anchors.length; i++) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(label('النقطة ${i + 1}', 'Point ${i + 1}')),
              ),
              TextFormField(
                key: Key('drawing-coordinate-index-$i'),
                initialValue: numbers[i],
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: label('رقم الشمعة', 'Candle number'),
                ),
                onChanged: (v) => setState(() => numbers[i] = v),
              ),
              TextFormField(
                key: Key('drawing-coordinate-price-$i'),
                initialValue: prices[i],
                textDirection: TextDirection.ltr,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: label('السعر', 'Price')),
                onChanged: (v) => setState(() => prices[i] = v),
              ),
            ],
            if (staged == null)
              Text(
                label(
                  'أدخل سعرًا صالحًا ورقم شمعة ضمن التاريخ المتاح.',
                  'Enter a valid price and a candle number in revealed history.',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('إلغاء', 'Cancel')),
        ),
        FilledButton(
          key: const Key('drawing-coordinate-apply'),
          onPressed: staged == null
              ? null
              : () => Navigator.pop(context, staged),
          child: Text(label('تطبيق', 'Apply')),
        ),
      ],
    );
  }
}
