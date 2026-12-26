import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

/// Presentation components only. Routes and engine state belong to callers.
abstract final class WorkbenchSpace {
  static const inset = 16.0;
  static const gap = 12.0;
  static const radius = 12.0;
  static const target = 44.0;
}

class WorkbenchSurface extends StatelessWidget {
  const WorkbenchSurface(
      {super.key, required this.child, this.highlight = false});
  final Widget child;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlight
            ? Color.alphaBlend(scheme.primary.withValues(alpha: .07),
                scheme.surfaceContainerLow)
            : scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(WorkbenchSpace.radius),
      ),
      child: Padding(
          padding: const EdgeInsets.all(WorkbenchSpace.inset), child: child),
    );
  }
}

// Only presentation changes: navigation/Clipboard/CSV still use the exact
// canonical UTC timestamp. If an ISO timestamp does not fit, break only at
// the date/time boundary. Even then the full timestamp remains accessible.
class WorkbenchUtcStamp extends StatelessWidget {
  const WorkbenchUtcStamp(this.utc, {this.missing = '—', this.style, super.key});

  final String? utc;
  final String missing;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final stamp = utc;
    if (stamp == null) return Text(missing);
    return LayoutBuilder(builder: (context, constraints) {
      final textStyle = DefaultTextStyle.of(context).style.merge(style).merge(
        const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      );
      double measure(String value) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: textStyle),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final split = stamp.indexOf('T');
      final fits = measure(stamp) <= constraints.maxWidth;
      final parts = !fits && split > 0
          ? [stamp.substring(0, split), stamp.substring(split + 1)]
          : [stamp];
      Widget line(String part) => Text(
        part,
        textDirection: TextDirection.ltr,
        style: textStyle,
        maxLines: 1,
        softWrap: false,
      );
      final content = parts.length == 1
          ? line(parts.single)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              textDirection: TextDirection.ltr,
              children: [for (final part in parts) line(part)],
            );
      return Semantics(
        label: stamp,
        container: true,
        textDirection: TextDirection.ltr,
        excludeSemantics: true,
        child: Align(
          alignment: Alignment.centerLeft,
          child: parts.any((part) => measure(part) > constraints.maxWidth)
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: content,
                )
              : content,
        ),
      );
    });
  }
}

enum TradeGlyph {
  watch,
  chart,
  results,
  wallet,
  candles,
  replay,
  draw,
  sliders,
  research,
  shield,
  back,
  check,
}

/// Font-independent line icons for essential controls and screenshot fixtures.
/// The containing button supplies label, selection and focus semantics.
class TradeVectorIcon extends StatelessWidget {
  const TradeVectorIcon(this.glyph,
      {super.key, required this.color, this.size = 21});
  final TradeGlyph glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          key: ValueKey('trade-vector-${glyph.name}'),
          size: Size.square(size),
          painter: _TradeGlyphPainter(glyph, color),
        ),
      );
}

/// Uses a vector so Android and Linux renders do not depend on icon fonts.
class WorkbenchBackButton extends StatelessWidget {
  const WorkbenchBackButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context),
        icon: Transform.flip(
          flipX: Directionality.of(context) == TextDirection.rtl,
          child: TradeVectorIcon(TradeGlyph.back,
              color: Theme.of(context).colorScheme.onSurface),
        ),
      );
}

class _TradeGlyphPainter extends CustomPainter {
  const _TradeGlyphPainter(this.glyph, this.color);
  final TradeGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    void path(List<Offset> points, {bool closed = false}) {
      final p = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        p.lineTo(point.dx, point.dy);
      }
      if (closed) p.close();
      canvas.drawPath(p, pen);
    }

    void line(double x, double y, double a, double b) =>
        canvas.drawLine(Offset(x, y), Offset(a, b), pen);
    void frame(Rect rect) => canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1.4)), pen);
    switch (glyph) {
      case TradeGlyph.watch:
        path(const [
          Offset(6, 4),
          Offset(18, 4),
          Offset(18, 20),
          Offset(12, 16),
          Offset(6, 20)
        ], closed: true);
      case TradeGlyph.chart:
        path(const [
          Offset(4, 17),
          Offset(9, 11),
          Offset(13, 14),
          Offset(20, 6)
        ]);
        line(16, 6, 20, 6);
        line(20, 6, 20, 10);
      case TradeGlyph.results:
        line(4, 20, 20, 20);
        line(7, 16, 7, 11);
        line(12, 16, 12, 5);
        line(17, 16, 17, 9);
      case TradeGlyph.wallet:
        frame(const Rect.fromLTRB(4, 6, 20, 18));
        line(4, 10, 20, 10);
        line(14, 14, 17, 14);
      case TradeGlyph.candles:
        line(7, 3, 7, 7);
        line(7, 14, 7, 20);
        line(16, 3, 16, 10);
        line(16, 17, 16, 21);
        frame(const Rect.fromLTRB(4.5, 7, 9.5, 14));
        frame(const Rect.fromLTRB(13.5, 10, 18.5, 17));
      case TradeGlyph.replay:
        canvas.drawArc(
            const Rect.fromLTRB(4, 4, 20, 20), -2.55, 5.50, false, pen);
        path(const [Offset(10, 8.5), Offset(15.5, 12), Offset(10, 15.5)],
            closed: true);
      case TradeGlyph.draw:
        path(const [
          Offset(5, 15),
          Offset(15, 5),
          Offset(19, 9),
          Offset(9, 19),
          Offset(4, 20)
        ], closed: true);
        line(13, 7, 17, 11);
      case TradeGlyph.sliders:
        for (final (x, y) in [(15.0, 6.0), (9.0, 12.0), (15.0, 18.0)]) {
          line(4, y, x - 2, y);
          line(x + 2, y, 20, y);
          canvas.drawCircle(Offset(x, y), 2, pen);
        }
      case TradeGlyph.research:
        path(const [
          Offset(4, 13),
          Offset(8, 13),
          Offset(11, 5),
          Offset(15, 19),
          Offset(18, 11),
          Offset(20, 11)
        ]);
      case TradeGlyph.check:
        path(const [Offset(5, 12), Offset(10, 17), Offset(19, 7)]);
      case TradeGlyph.back:
        line(5, 12, 20, 12);
        path(const [Offset(11, 6), Offset(5, 12), Offset(11, 18)]);
      case TradeGlyph.shield:
        path(const [
          Offset(12, 3),
          Offset(19, 6),
          Offset(19, 13),
          Offset(16, 17),
          Offset(12, 21),
          Offset(8, 17),
          Offset(5, 13),
          Offset(5, 6)
        ], closed: true);
        path(const [Offset(9, 12), Offset(11, 14), Offset(15, 10)]);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TradeGlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
