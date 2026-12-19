import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Original TradeLab preview artwork in a 24×24 coordinate space. No image
/// or icon outline is copied from an exchange or competitor asset.
class PreviewGlyph extends StatelessWidget {
  const PreviewGlyph(this.glyph,
      {super.key, required this.color, this.size = 20});
  final IconData glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!supported.contains(glyph))
      return Icon(glyph, size: size, color: color);
    return SizedBox.square(
        dimension: size,
        child: CustomPaint(
            painter: _GlyphPainter(glyph, color,
                Directionality.of(context) == TextDirection.rtl)));
  }

  static final supported = Set<IconData>.unmodifiable(<IconData>{
    Icons.bookmark_border,
    Icons.info_outline,
    Icons.content_copy,
    Icons.save_outlined,
    Icons.receipt_long_outlined,
    Icons.folder_open_outlined,
    Icons.show_chart,
    Icons.candlestick_chart,
    Icons.settings_outlined,
    Icons.more_horiz,
    Icons.refresh,
    Icons.star,
    Icons.star_border,
    Icons.dark_mode_outlined,
    Icons.light_mode_outlined,
    Icons.chevron_right,
    Icons.chevron_left,
    Icons.near_me_outlined,
    Icons.expand_more,
    Icons.arrow_back,
    Icons.arrow_upward,
    Icons.arrow_downward,
    Icons.swap_vert,
    Icons.visibility_outlined,
    Icons.visibility_off_outlined,
    Icons.search,
    Icons.sort,
    Icons.flag_outlined,
    Icons.compare_arrows,
    Icons.event,
    Icons.code,
    Icons.history,
    Icons.close,
    Icons.fullscreen_exit,
    Icons.fullscreen,
    Icons.calendar_today_outlined,
    Icons.skip_previous,
    Icons.pause,
    Icons.play_arrow,
    Icons.skip_next,
    Icons.stop_circle_outlined,
    Icons.add,
    Icons.tune,
    Icons.horizontal_rule,
    Icons.vertical_align_center,
    Icons.arrow_right_alt,
    Icons.north_east,
    Icons.open_in_full,
    Icons.crop_landscape,
    Icons.circle_outlined,
    Icons.change_history,
    Icons.stacked_line_chart,
    Icons.square_foot,
    Icons.height,
    Icons.width_normal,
    Icons.ssid_chart,
    Icons.draw_outlined,
    Icons.straighten,
    Icons.undo,
    Icons.redo,
    Icons.delete_outline,
    Icons.insights_outlined,
    Icons.check,
    Icons.link,
    Icons.archive_outlined,
    Icons.adjust,
  });
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.icon, this.color, this.rtl);
  final IconData icon;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    if (rtl && (icon == Icons.chevron_right || icon == Icons.arrow_back ||
        icon == Icons.sort)) {
      canvas.translate(24, 0);
      canvas.scale(-1, 1);
    }
    void p(List<double> pts, {bool close = false, bool solid = false}) {
      final path = Path()..moveTo(pts[0], pts[1]);
      for (var i = 2; i < pts.length; i += 2) {
        path.lineTo(pts[i], pts[i + 1]);
      }
      if (close) path.close();
      canvas.drawPath(path, solid ? (Paint()..color = color) : ink);
    }

    void rect(double x, double y, double w, double h, [double radius = 1]) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
          ink);
    }

    void ring(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, ink);
    void dot(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);
    void arc(double x, double y, double r, double start, double sweep) =>
        canvas.drawArc(Rect.fromCircle(center: Offset(x, y), radius: r), start,
            sweep, false, ink);
    switch (icon) {
      case Icons.save_outlined:
        p([5, 4, 16, 4, 20, 8, 20, 20, 4, 20, 4, 4], close: true);
        p([8, 4, 8, 9, 15, 9, 15, 4]);
        p([8, 20, 8, 14, 16, 14, 16, 20]);
      case Icons.receipt_long_outlined:
        p([6, 19, 6, 4, 18, 4, 18, 19, 15, 17, 12, 19, 9, 17], close: true);
        p([9, 8, 15, 8]);
        p([9, 11.5, 15, 11.5]);
        p([9, 15, 12, 15]);
      case Icons.content_copy:
        p([8.5, 5, 8.5, 3.5, 20, 3.5, 20, 16.5, 18.5, 16.5]);
        rect(4, 7, 12.5, 13.5, 1.2);
      case Icons.info_outline:
        ring(12, 12, 8.5);
        dot(12, 8, 1);
        p([12, 11.5, 12, 16.5]);
      case Icons.bookmark_border:
        p([6, 4, 18, 4, 18, 21, 12, 17, 6, 21], close: true);
      case Icons.candlestick_chart:
        for (final (x, y) in [(6.0, 11.0), (12.0, 14.0), (18.0, 8.0)]) {
          p([x, y - 6, x, y - 3]);
          p([x, y + 3, x, y + 6]);
          p([x - 1.75, y - 3, x + 1.75, y - 3, x + 1.75, y + 3, x - 1.75, y + 3], close: true);
        }
      case Icons.show_chart:
        p([3, 18, 8.5, 12.5, 13, 15, 20.5, 6.5]);
        p([16, 6.5, 20.5, 6.5, 20.5, 11]);
      case Icons.settings_outlined || Icons.tune:
        for (final (y, x) in [(6.0, 8.0), (12.0, 16.0), (18.0, 10.0)]) {
          p([3, y, x - 2, y]);
          ring(x, y, 2);
          p([x + 2, y, 21, y]);
        }
      case Icons.more_horiz:
        for (final x in [5.0, 12.0, 19.0]) {
          dot(x, 12, 1.35);
        }
      case Icons.refresh || Icons.history:
        arc(12, 12, 8, -2.8, 5.25);
        p([3.5, 5.8, 4.4, 10.0, 8.4, 9]);
        if (icon == Icons.history) p([12, 7.5, 12, 12, 15.6, 14]);
      case Icons.star || Icons.star_border:
        final pts = <double>[];
        for (var i = 0; i < 10; i++) {
          final a = -math.pi / 2 + i * math.pi / 5;
          final r = i.isEven ? 9.5 : 4.4;
          pts.addAll([12 + r * math.cos(a), 12 + r * math.sin(a)]);
        }
        p(pts, close: true, solid: icon == Icons.star);
      case Icons.dark_mode_outlined:
        arc(12, 12, 8, -1.73, 4.58);
        arc(16, 8, 6.2, 1.8, 2.08);
      case Icons.light_mode_outlined:
        ring(12, 12, 4.6);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          p([
            12 + 7.1 * math.cos(a),
            12 + 7.1 * math.sin(a),
            12 + 9.5 * math.cos(a),
            12 + 9.5 * math.sin(a)
          ]);
        }
      case Icons.expand_more:
        p([6, 9, 12, 15, 18, 9]);
      case Icons.chevron_right:
        p([9, 6, 15, 12, 9, 18]);
      case Icons.chevron_left:
        // This control closes a rail on the physical left in both locales.
        p([15, 6, 9, 12, 15, 18]);
      case Icons.near_me_outlined:
        p([6, 4, 19, 13, 12.6, 13.9, 10, 20, 6, 4]);
      case Icons.arrow_back:
        p([10.5, 5.5, 4, 12, 10.5, 18.5]);
        p([4, 12, 20, 12]);
      case Icons.swap_vert:
        p([8, 19, 8, 5, 4, 9]);
        p([8, 5, 12, 9]);
        p([16, 5, 16, 19, 12, 15]);
        p([16, 19, 20, 15]);
      case Icons.arrow_upward:
        p([6, 11, 12, 5, 18, 11]);
        p([12, 5, 12, 19]);
      case Icons.arrow_downward:
        p([6, 13, 12, 19, 18, 13]);
        p([12, 5, 12, 19]);
      case Icons.visibility_outlined || Icons.visibility_off_outlined:
        final eye = Path()
          ..moveTo(3, 12)
          ..quadraticBezierTo(12, 0, 21, 12)
          ..quadraticBezierTo(12, 24, 3, 12);
        canvas.drawPath(eye, ink);
        ring(12, 12, 2.8);
        if (icon == Icons.visibility_off_outlined) p([4, 4, 20, 20]);
      case Icons.folder_open_outlined:
        p([3, 18.5, 3, 6, 9, 6, 11, 8, 19, 8, 19, 11]);
        p([3, 18.5, 6, 11, 22, 11, 19, 18.5], close: true);
      case Icons.flag_outlined:
        p([6, 21, 6, 4, 12, 4, 14, 7, 20, 7, 20, 15, 13, 15, 11, 12, 6, 12]);
      case Icons.compare_arrows:
        p([4, 8, 19, 8]);
        p([16, 5, 19, 8, 16, 11]);
        p([20, 16, 5, 16]);
        p([8, 13, 5, 16, 8, 19]);
      case Icons.event:
        rect(4, 5, 16, 15, 2);
        p([4, 10, 20, 10]);
        p([8, 3, 8, 7]);
        p([16, 3, 16, 7]);
        rect(9, 13, 5, 4, .5);
      case Icons.sort:
        p([4, 6, 20, 6]);
        p([4, 12, 15, 12]);
        p([4, 18, 10, 18]);
      case Icons.link:
        p([9.5, 8.5, 12.9, 5.1, 16.6, 4.6, 19.4, 7.4, 18.9, 11.1, 15.5, 14.5]);
        p([14.5, 15.5, 11.1, 18.9, 7.4, 19.4, 4.6, 16.6, 5.1, 12.9, 8.5, 9.5]);
        p([9, 15, 15, 9]);
      case Icons.archive_outlined:
        rect(5, 8, 14, 12, 1.6);
        rect(3.8, 4, 16.4, 4, 1.1);
        p([12, 11, 12, 17]);
        p([9.5, 14.5, 12, 17, 14.5, 14.5]);
      case Icons.adjust:
        ring(12, 12, 7.3);
        ring(12, 12, 3.2);
        dot(12, 12, 1);
      case Icons.search:
        ring(10.5, 10.5, 5.8);
        p([15, 15, 20, 20]);
      case Icons.code:
        p([8, 7, 3, 12, 8, 17]);
        p([16, 7, 21, 12, 16, 17]);
        p([14, 4.5, 10, 19.5]);
      case Icons.close:
        p([5, 5, 19, 19]);
        p([5, 19, 19, 5]);
      case Icons.fullscreen || Icons.fullscreen_exit:
        final x = icon == Icons.fullscreen ? 4.0 : 9.0;
        final y = icon == Icons.fullscreen ? 9.0 : 4.0;
        for (final (sx, sy) in [(1, 1), (-1, 1), (1, -1), (-1, -1)]) {
          final xx = sx > 0 ? x : 24 - x, yy = sy > 0 ? x : 24 - x;
          p([sx > 0 ? y : 24 - y, yy, xx, yy, xx, sy > 0 ? y : 24 - y]);
        }
      case Icons.calendar_today_outlined:
        rect(4, 6, 16, 14, 2);
        p([8, 4, 8, 8]);
        p([16, 4, 16, 8]);
        p([4, 10, 20, 10]);
        dot(9, 15, 1);
      case Icons.skip_previous:
        p([5, 6, 5, 18]);
        p([18, 6, 8, 12, 18, 18], close: true);
      case Icons.skip_next:
        p([19, 6, 19, 18]);
        p([6, 6, 16, 12, 6, 18], close: true);
      case Icons.pause:
        p([8, 6, 8, 18]);
        p([16, 6, 16, 18]);
      case Icons.play_arrow:
        p([7, 5.5, 19, 12, 7, 18.5], close: true);
      case Icons.stop_circle_outlined:
        ring(12, 12, 8.5);
        rect(9, 9, 6, 6);
      case Icons.add:
        p([12, 5, 12, 19]);
        p([5, 12, 19, 12]);
      case Icons.horizontal_rule:
        p([3, 12, 21, 12]);
      case Icons.vertical_align_center:
        p([12, 3, 12, 21]);
        dot(12, 12, 2);
      case Icons.arrow_right_alt:
        p([5, 12, 21, 12]);
        p([17, 8, 21, 12, 17, 16]);
        dot(5, 12, 2);
      case Icons.north_east:
        p([4, 20, 20, 4]);
        p([13, 4, 20, 4, 20, 11]);
        dot(4, 20, 1.5);
      case Icons.open_in_full:
        p([4, 20, 20, 4]);
        p([4, 13, 4, 20, 11, 20]);
        p([13, 4, 20, 4, 20, 11]);
      case Icons.circle_outlined:
        canvas.drawOval(const Rect.fromLTWH(3.5, 6, 17, 12), ink);
      case Icons.change_history:
        p([12, 4, 21, 20, 3, 20], close: true);
      case Icons.crop_landscape:
        rect(4, 6, 16, 12, 0);
        dot(4, 6, 1.5);
        dot(20, 18, 1.5);
      case Icons.stacked_line_chart:
        p([4, 5, 20, 5]);
        p([4, 10, 20, 10]);
        p([4, 15, 20, 15]);
        p([4, 20, 20, 20]);
      case Icons.ssid_chart:
        p([3, 13, 19, 5]);
        p([5, 20, 21, 12]);
        dot(3, 13, 1.3);
        dot(19, 5, 1.3);
        dot(21, 12, 1.3);
      case Icons.height:
        p([7, 4, 17, 4, 17, 20, 7, 20], close: true);
        p([12, 8, 12, 16]);
        p([10, 10, 12, 8, 14, 10]);
      case Icons.width_normal:
        p([4, 7, 20, 7, 20, 17, 4, 17], close: true);
        p([8, 12, 16, 12]);
        p([14, 10, 16, 12, 14, 14]);
      case Icons.square_foot:
        p([4, 5, 4, 20, 21, 20], close: true);
        p([4, 12, 7, 12]);
        p([12, 17, 12, 20]);
      case Icons.draw_outlined:
        p([4, 16, 4, 20, 8, 20, 20, 8, 16, 4], close: true);
        p([13, 7, 17, 11]);
      case Icons.straighten:
        rect(3, 8, 18, 8, 1);
        for (var x = 6.0; x <= 18; x += 3) {
          p([x, 8, x, 11]);
        }
      case Icons.undo || Icons.redo:
        canvas.save();
        if (icon == Icons.redo) {
          canvas.translate(24, 0);
          canvas.scale(-1, 1);
        }
        p([9, 5, 4, 10, 9, 15]);
        final curve = Path()
          ..moveTo(4, 10)
          ..lineTo(13, 10)
          ..quadraticBezierTo(20, 10, 20, 19);
        canvas.drawPath(curve, ink);
        canvas.restore();
      case Icons.delete_outline:
        p([7, 7, 19, 7]);
        p([10, 7, 10, 4, 15, 4, 15, 7]);
        p([8, 7, 9, 20, 17, 20, 18, 7]);
        p([12, 10, 12, 17]);
        p([14, 10, 14, 17]);
      case Icons.check:
        p([5, 12, 10, 17, 19, 8]);
      case Icons.insights_outlined:
        p([4, 19, 20, 19]);
        p([7, 16, 7, 12]);
        p([12, 16, 12, 8]);
        p([17, 16, 17, 5]);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GlyphPainter old) =>
      old.icon != icon || old.color != color || old.rtl != rtl;
}
