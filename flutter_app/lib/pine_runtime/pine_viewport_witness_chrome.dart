import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;

import '../chart/chart_viewport.dart';
import '../chart/chart_price_text_formatter.dart';
import '../data/tradelab_data.dart';

/// Metadata from the same already-revealed candle prefix. Missing or malformed
/// volume is hidden, never filled with zeros or values from another feed.
@immutable
final class PineViewportWitnessChrome {
  PineViewportWitnessChrome({
    required this.title,
    required this.volumeUnit,
    List<double>? revealedVolumes,
    this.priceDigits = 2,
    this.volumeDigits,
    this.useQuantityFormatting = false,
    this.axisFontFamily = 'Liberation Sans',
  }) : revealedVolumes =
           revealedVolumes == null ||
               revealedVolumes.any((v) => !v.isFinite || v < 0)
           ? null
           : List<double>.unmodifiable(revealedVolumes);
  final String title, volumeUnit, axisFontFamily;
  final int priceDigits;
  final int? volumeDigits;
  final bool useQuantityFormatting;
  final List<double>? revealedVolumes;

  List<double>? volumesFor(int count) =>
      revealedVolumes?.length == count ? revealedVolumes : null;

  static const up = Color(0xff089981), down = Color(0xfff23645);

  int get digits => priceDigits.clamp(0, 12);

  String volumeText(double value, {int? legacyDigits}) =>
      useQuantityFormatting
          ? ChartPriceTextFormatter.quantity(value, volumeDigits)
          : legacyDigits == null ? value.toString() : value.toStringAsFixed(legacyDigits);

  TextPainter text(
    String label,
    Color color, {
    bool strong = false,
    double width = double.infinity,
  }) => TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(
        color: color,
        fontFamily: axisFontFamily,
        fontSize: 12,
        fontWeight: strong ? FontWeight.bold : FontWeight.normal,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width);

  void chip(
    Canvas canvas,
    Rect bounds,
    String label,
    Color ink,
    Color surface, {
    bool outline = true,
    bool centered = false,
  }) {
    if (bounds.width <= 8 || bounds.height <= 0) return;
    final textPainter = text(
      label,
      outline ? ink : surface,
      width: bounds.width - 8,
    );
    final width = math.min(bounds.width, textPainter.width + 8);
    final rect = Rect.fromLTWH(
      centered ? bounds.center.dx - width / 2 : bounds.left,
      bounds.top,
      width,
      bounds.height,
    );
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(2));
    canvas.drawRRect(shape, Paint()..color = outline ? surface : ink);
    if (outline) {
      canvas.drawRRect(
        shape.deflate(.5),
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke,
      );
    }
    textPainter.paint(
      canvas,
      rect.center - Offset(textPainter.width / 2, textPainter.height / 2),
    );
    textPainter.dispose();
  }
}

/// Volume uses the candle x transform and visible-range normalization, not
/// a second time scale or an inference of exchange-precision volume.
final class PineWitnessVolumePainter extends CustomPainter {
  const PineWitnessVolumePainter(
    this.candles,
    this.volumes,
    this.viewport,
    this.dpr,
  );
  final List<TradeCandle> candles;
  final List<double> volumes;
  final ChartViewport viewport;
  final double dpr;
  static const up = Color(0x8026a69a), down = Color(0x80ef5350);

  double maxVolume(Size size) {
    final (first, end) = viewport.visibleIndices(
      plotWidth: size.width,
      candleCount: candles.length,
      overdraw: 1,
    );
    var maximum = 0.0;
    for (var i = first; i < end; i++) {
      final x = viewport.chartX(
        index: i,
        plotWidth: size.width,
        candleCount: candles.length,
      );
      if (x + viewport.barWidth / 2 > 0 &&
          x - viewport.barWidth / 2 < size.width) {
        maximum = math.max(maximum, volumes[i]);
      }
    }
    return maximum;
  }

  static int physicalHeight(
    double volume,
    double maximum,
    double physicalPlotHeight,
  ) => volume <= 0 || maximum <= 0 || physicalPlotHeight < 4
      ? 0
      : ((physicalPlotHeight ~/ 4 - 1) * (volume / maximum)).floor() + 1;

  @override
  void paint(Canvas canvas, Size size) {
    final spacing = viewport.barWidth;
    if (!dpr.isFinite || dpr <= 0 || !spacing.isFinite || spacing <= 0) return;
    final maximum = maxVolume(size);
    if (maximum <= 0) return;
    final (first, end) = viewport.visibleIndices(
      plotWidth: size.width,
      candleCount: candles.length,
      overdraw: 1,
    );
    final bottom = (size.height * dpr).roundToDouble();
    final ink = Paint()..isAntiAlias = false;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = first; i < end; i++) {
      final h = physicalHeight(volumes[i], maximum, bottom);
      if (h == 0) continue;
      final x = viewport.chartX(
        index: i,
        plotWidth: size.width,
        candleCount: candles.length,
      );
      final left = ((x - spacing / 2) * dpr).roundToDouble();
      final right = math.max(
        left + 1,
        ((x + spacing / 2) * dpr).roundToDouble() - 1,
      );
      final candle = candles[i];
      ink.color = candle.close >= candle.open ? up : down;
      canvas.drawRect(
        Rect.fromLTRB(
          left / dpr,
          (bottom - h) / dpr,
          right / dpr,
          bottom / dpr,
        ),
        ink,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PineWitnessVolumePainter old) =>
      !identical(candles, old.candles) ||
      !identical(volumes, old.volumes) ||
      viewport != old.viewport ||
      dpr != old.dpr;
}

final class PineWitnessLegendPainter extends CustomPainter {
  const PineWitnessLegendPainter(
    this.chrome,
    this.candle,
    this.scale,
    this.volume,
    this.colors, {
    this.compact = false,
    this.inspectionDescription,
    this.inspectionDirection = TextDirection.ltr,
  });
  final PineViewportWitnessChrome chrome;
  final TradeCandle candle;
  final ChartPriceScale scale;
  final double? volume;
  final ColorScheme colors;
  final bool compact;

  final String? inspectionDescription;
  final TextDirection inspectionDirection;

  @override
  SemanticsBuilderCallback? get semanticsBuilder {
    final label = inspectionDescription;
    if (!compact || label == null) return null;
    return (size) {
      final height = compactBandHeight(size.height, volume != null);
      if (height == 0 || size.width <= 0) return const [];
      return [CustomPainterSemantics(
        key: const ValueKey('preview34-ohlc-inspection-semantic'),
        rect: Rect.fromLTWH(0, 0, size.width, height),
        properties: SemanticsProperties(
          label: label,
          textDirection: inspectionDirection,
        ),
      )];
    };
  }

  @override
  bool shouldRebuildSemantics(covariant PineWitnessLegendPainter old) =>
      inspectionDescription != old.inspectionDescription ||
      inspectionDirection != old.inspectionDirection ||
      compact != old.compact || (volume != null) != (old.volume != null);

  /// A dedicated band in the autoscaled plot, with a separate hit-free chrome.
  /// Its layout is independent of price/volume magnitude and text direction.
  static double compactBandHeight(double plotHeight, bool hasVolume) {
    if (plotHeight < 120) return 0;
    return hasVolume && plotHeight >= 215 ? 66 : 51;
  }

  void _compactLegend(Canvas canvas, Size size) {
    final band = compactBandHeight(size.height, volume != null);
    if (band == 0) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, band));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, band),
      Paint()..color = colors.surfaceContainerLowest.withValues(alpha: .94),
    );

    void paintText(
      String label,
      Color color,
      double x,
      double y,
      double width, {
      bool strong = false,
    }) {
      if (width <= 0) return;
      final painter = chrome.text(label, color, width: width, strong: strong);
      painter.paint(canvas, Offset(x, y));
      painter.dispose();
    }

    final ink = candle.close >= candle.open
        ? PineViewportWitnessChrome.up
        : PineViewportWitnessChrome.down;
    final column = (size.width - 24) / 2;
    paintText(
      chrome.title,
      colors.onSurface,
      8,
      4,
      size.width - 16,
      strong: true,
    );
    void quote(String key, double value, int cellColumn, int row) {
      paintText(
        '$key ${scale.axisLabel(value, chrome.digits)}',
        ink,
        8 + cellColumn * (column + 8),
        20 + row * 15,
        column,
      );
    }

    quote('O', candle.open, 0, 0);
    quote('H', candle.high, 1, 0);
    quote('L', candle.low, 0, 1);
    quote('C', candle.close, 1, 1);
    if (volume case final v? when band > 51) {
      final units = chrome.volumeUnit.isEmpty ? '' : ' ${chrome.volumeUnit}';
      paintText(
        'Vol ${chrome.volumeText(v)}$units',
        colors.onSurfaceVariant,
        8,
        50,
        size.width - 16,
      );
    }
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 16) return;
    if (compact) {
      _compactLegend(canvas, size);
      return;
    }
    final prices =
        [
              ('O', candle.open),
              ('H', candle.high),
              ('L', candle.low),
              ('C', candle.close),
            ]
            .map((pair) => pair.$1 + scale.axisLabel(pair.$2, chrome.digits))
            .join(' ');
    void line(String prefix, String suffix, double y) {
      final first = prefix.isEmpty
          ? null
          : chrome.text(prefix, colors.onSurface, width: size.width - 16);
      first?.paint(canvas, Offset(8, y));
      final leading = first?.width ?? 0;
      final rest = size.width - 16 - leading;
      if (rest >= 10 && suffix.isNotEmpty) {
        final values = chrome.text(
          suffix,
          candle.close >= candle.open
              ? PineViewportWitnessChrome.up
              : PineViewportWitnessChrome.down,
          width: rest,
        );
        values.paint(canvas, Offset(8 + leading, y));
        values.dispose();
      }
      first?.dispose();
    }

    final full = chrome.text(chrome.title + '  ' + prices, colors.onSurface);
    final twoLines = full.width > size.width - 16;
    full.dispose();
    if (twoLines) {
      line(chrome.title, '', 6);
      line('', prices, 23);
    } else {
      line(chrome.title + '  ', prices, 6);
    }
    if (volume case final v?) {
      line(
        'Vol · ' + chrome.volumeUnit + '  ',
        chrome.volumeText(v, legacyDigits: 2),
        twoLines ? 40 : 23,
      );
    }
  }

  @override
  bool shouldRepaint(covariant PineWitnessLegendPainter old) =>
      !identical(chrome, old.chrome) ||
      !identical(candle, old.candle) ||
      volume != old.volume ||
      scale != old.scale ||
      colors != old.colors ||
      compact != old.compact;
}
