import 'package:flutter/rendering.dart';

import '../chart/chart_viewport.dart';
import 'pine_chart_adapter.dart';

/// Points correspond to observed broker fills only; not inferred signals or
/// live orders. The candle identity is carried alongside its prefix index.
enum PineConfirmedFillKind { buyEntry, sellEntry, exit, other }

typedef PineConfirmedFill = ({
  int bar,
  PineChartCandle candle,
  double price,
  PineConfirmedFillKind kind,
});

final class PineConfirmedFillOverlay extends CustomPainter {
  const PineConfirmedFillOverlay({
    required this.fills,
    required this.candleCount,
    required this.viewport,
    required this.scale,
    required this.outline,
  });

  final List<PineConfirmedFill> fills;
  final int candleCount;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final edge = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final fill = Paint();
    for (final point in fills) {
      final x = viewport.chartX(
        index: point.bar,
        candleCount: candleCount,
        plotWidth: size.width,
      );
      final y = scale.y(point.price);
      if (!x.isFinite ||
          !y.isFinite ||
          x < 0 ||
          x > size.width ||
          y < 0 ||
          y > size.height) continue;
      final kind = point.kind;
      fill.color = switch (kind) {
        PineConfirmedFillKind.buyEntry => const Color(0xff089981),
        PineConfirmedFillKind.sellEntry => const Color(0xfff23645),
        PineConfirmedFillKind.exit => const Color(0xff2962ff),
        PineConfirmedFillKind.other => const Color(0xff9a6e37),
      };
      final path = Path();
      switch (kind) {
        case PineConfirmedFillKind.buyEntry:
        case PineConfirmedFillKind.sellEntry:
          final d = kind == PineConfirmedFillKind.buyEntry ? 1 : -1;
          path.moveTo(x, y - d * 6);
          path.lineTo(x + 5, y + d * 4);
          path.lineTo(x - 5, y + d * 4);
          path.close();
        case PineConfirmedFillKind.exit:
          path.moveTo(x, y - 6);
          path.lineTo(x + 5, y);
          path.lineTo(x, y + 6);
          path.lineTo(x - 5, y);
          path.close();
        case PineConfirmedFillKind.other:
          path.addOval(Rect.fromCircle(center: Offset(x, y), radius: 3.5));
      }
      canvas.drawPath(path, fill);
      canvas.drawPath(path, edge);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PineConfirmedFillOverlay oldDelegate) =>
      oldDelegate.fills != fills ||
      oldDelegate.candleCount != candleCount ||
      oldDelegate.viewport != viewport ||
      oldDelegate.scale != scale ||
      oldDelegate.outline != outline;
}
