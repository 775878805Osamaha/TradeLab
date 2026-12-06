import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import 'chart_study_engine.dart';
import 'chart_viewport.dart';
import 'chart_source_time_grid.dart';
import 'chart_panel_settings.dart';
import 'chart_price_label_layout.dart';
import 'chart_study_visual_style.dart';
import 'chart_study_guides.dart';
import 'chart_study_appearance.dart';

/// Independent study scale, based strictly on visible candle cells.
class ChartStudyDomain {
  const ChartStudyDomain(this.minimum, this.maximum);
  final double minimum;
  final double maximum;

  static ChartStudyDomain visible(ChartStudy study,
      List<ChartStudyLine> lines, ChartViewport viewport,
      double width, int count) {
    if (study == ChartStudy.rsi || study == ChartStudy.dmi || study == ChartStudy.stochastic) {
      return const ChartStudyDomain(0, 100);
    }
    if (study == ChartStudy.williamsR) return const ChartStudyDomain(-100, 0);
    final (start, end) = viewport.visibleIndices(
      plotWidth: width, candleCount: count, overdraw: 0);
    final zeroBased = study == ChartStudy.macd || study == ChartStudy.roc || study == ChartStudy.cci ||
      study == ChartStudy.momentum || study == ChartStudy.awesomeOscillator;
    var low = zeroBased ? 0.0 : double.infinity;
    var high = zeroBased ? 0.0 : double.negativeInfinity;
    for (final line in lines) {
      for (var i = start; i < end && i < line.values.length; i++) {
        final v = line.values[i];
        if (v == null || !v.isFinite) continue;
        low = math.min(low, v);
        high = math.max(high, v);
      }
    }
    if (study == ChartStudy.choppiness) {
      low = math.min(low, 0); high = math.max(high, 100);
    }
    if (!low.isFinite || !high.isFinite) return const ChartStudyDomain(0, 1);
    final padding = math.max((high - low) * .08, math.max(high.abs() * .00001, .000001));
    return ChartStudyDomain(low - padding, high + padding);
  }

  double y(double value, double top, double height) =>
      top + (maximum - value) / (maximum - minimum) * height;

  /// Axis-only vertical zoom. Bounds are derived from the auto domain,
  /// independently of the price viewport and other studies.
  ChartStudyDomain zoom(double factor) {
    if (factor == 1) return this;
    if (!factor.isFinite || factor <= 0 || !minimum.isFinite ||
        !maximum.isFinite || maximum <= minimum) return this;
    final middle = minimum + (maximum - minimum) / 2;
    final half = (maximum - minimum) / 2 * factor.clamp(.1,10.0);
    final low = middle - half, high = middle + half;
    if (!low.isFinite || !high.isFinite || low >= high) return this;
    return ChartStudyDomain(low,high);
  }
}

/// Independent normalized study scale. The first touch's value remains
/// under that same pixel while changing the span, even across rebuilds.
class ChartStudyScaleTransform {
  const ChartStudyScaleTransform({this.factor=1,this.centerOffset=0});
  final double factor,centerOffset;
  static const automatic=ChartStudyScaleTransform();
  ChartStudyScaleTransform drag(double delta,double anchorFraction){
    if(!delta.isFinite||!anchorFraction.isFinite||!factor.isFinite||
      factor<=0||!centerOffset.isFinite)return this;
    final next=(factor*math.exp((delta/90).clamp(-2.0,2.0))).clamp(.1,10.0).toDouble();
    final fraction=anchorFraction.clamp(0.0,1.0).toDouble();
    final offset=centerOffset+(.5-fraction)*(factor-next);
    if(!offset.isFinite)return this;
    return ChartStudyScaleTransform(factor:next,centerOffset:offset);
  }
  ChartStudyDomain apply(ChartStudyDomain auto){
    final span=auto.maximum-auto.minimum;
    if(!span.isFinite||span<=0||!factor.isFinite||factor<=0||!centerOffset.isFinite)return auto;
    if(factor==1&&centerOffset==0)return auto;
    final middle=auto.minimum+span*(.5+centerOffset);
    final half=span*factor/2;
    final low=middle-half,high=middle+half;
    if(!low.isFinite||!high.isFinite||high<=low)return auto;
    return ChartStudyDomain(low,high);
  }
  @override
  bool operator ==(Object other)=>other is ChartStudyScaleTransform&&
    other.factor==factor&&other.centerOffset==centerOffset;
  @override
  int get hashCode=>Object.hash(factor,centerOffset);
}

/// Reuse the automatic scale across crosshair moves and fractional pans
/// that do not change the visible candle cells. Each pane owns one entry.
class ChartStudyDomainMemo {
  ChartStudy? _study;
  List<ChartStudyLine>? _lines;
  (int,int)? _range;
  ChartStudyDomain? _domain;
  int calculations=0;

  ChartStudyDomain valuesFor(ChartStudy study, List<ChartStudyLine> lines,
      ChartViewport viewport, double width, int count) {
    final range=viewport.visibleIndices(plotWidth:width,candleCount:count,overdraw:0);
    if(_study==study&&identical(_lines,lines)&&_range==range&&_domain!=null){
      return _domain!;
    }
    final next=ChartStudyDomain.visible(study,lines,viewport,width,count);
    _study=study;_lines=lines;_range=range;_domain=next;
    calculations++;
    return next;
  }
}

class ChartStudyPane extends StatefulWidget {
  const ChartStudyPane({super.key, required this.study, required this.lines,
    required this.viewport, required this.candleCount, this.parameters,
    this.crosshairX, this.panel, this.timestamps = const [],
    this.verticalZoom = 1, this.onAxisDrag, this.onAxisReset,
    this.scaleTransform=ChartStudyScaleTransform.automatic,this.onAxisZoom,
    this.appearance=StudyAppearance.standard});
  final ChartStudy study;
  final List<ChartStudyLine> lines;
  final ChartViewport viewport;
  final int candleCount;
  final ChartStudyParameters? parameters;
  final double? crosshairX;
  final ChartPanelSettings? panel;
  final List<int> timestamps;
  final double verticalZoom;
  final ValueChanged<double>? onAxisDrag;
  final ChartStudyScaleTransform scaleTransform;
  final void Function(double delta,double anchorFraction)? onAxisZoom;
  final VoidCallback? onAxisReset;
  final StudyAppearance appearance;

  @override
  State<ChartStudyPane> createState()=>_ChartStudyPaneState();
}

class _ChartStudyPaneState extends State<ChartStudyPane> {
  final _domainMemo=ChartStudyDomainMemo();
  List<ChartStudyLine>? _sourceLines;
  StudyAppearance? _lastStyle;
  List<ChartStudyLine> _visibleLines=const [];
  double? _axisAnchor;
  void _axisZoom(double delta,double fraction){
    if(widget.onAxisZoom!=null){widget.onAxisZoom!(delta,fraction);}
    else{widget.onAxisDrag?.call(delta);}
  }
  @override
  Widget build(BuildContext context) {
    final ChartStudyPane(:study,:lines,:viewport,:candleCount,:parameters,
      :crosshairX,:panel,:timestamps,:verticalZoom,:onAxisDrag,:onAxisReset,
      :appearance,:scaleTransform,:onAxisZoom)=widget;
    if(!identical(_sourceLines,lines)||_lastStyle!=appearance){
      _sourceLines=lines;_lastStyle=appearance;
      _visibleLines=List.unmodifiable(lines.where((line)=>appearance.visible(line.name)));
    }
    final colors = Theme.of(context).colorScheme;
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(
        key: const Key('chart-native-study-paint'),
        size: Size.infinite,
        painter: _StudyPainter(study, _visibleLines, viewport, candleCount,
          colors.surface, colors.onSurface, colors.outlineVariant,
          study.titleFor(parameters ?? study.defaults), crosshairX, panel,
          timestamps, verticalZoom, Theme.of(context).brightness == Brightness.dark,appearance,_domainMemo,scaleTransform),
      )),
      if ((onAxisDrag != null || onAxisZoom != null) && candleCount > 0)
        Positioned(right: 0, top: 0, bottom: 0, width: 61,
          child: LayoutBuilder(builder:(context,bounds){
            double fraction(double y)=>((y-18)/math.max(1.0,bounds.maxHeight-21)).clamp(0.0,1.0).toDouble();
            return Semantics(label: 'مقياس ${study.title}',
              hint: 'اسحب رأسيًا للتكبير أو اضغط مرتين لإعادة الضبط',
              onIncrease: () => _axisZoom(-12,.5),
              onDecrease: () => _axisZoom(12,.5),
              onTap: onAxisReset,
              child: GestureDetector(key: Key('study-axis-${study.name}'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior:DragStartBehavior.down,
                onVerticalDragStart:(d)=>_axisAnchor=fraction(d.localPosition.dy),
                onVerticalDragUpdate:(d){
                  final anchor=_axisAnchor;
                  if(anchor!=null&&d.delta.dy.isFinite)_axisZoom(d.delta.dy,anchor);
                },
                onVerticalDragEnd:(_)=>_axisAnchor=null,
                onVerticalDragCancel:()=>_axisAnchor=null,
                onDoubleTap: onAxisReset));
          })),
    ]);
  }
}

class _StudyPainter extends CustomPainter {
  _StudyPainter(this.study, this.lines, this.viewport, this.count,
    this.background, this.foreground, this.border, this.title,
    this.crosshairX, this.panel, this.timestamps, this.verticalZoom, this.dark,this.appearance,this.domainMemo,this.scaleTransform);
  final ChartStudy study;
  final List<ChartStudyLine> lines;
  final ChartViewport viewport;
  final int count;
  final Color background, foreground, border;
  final String title;
  final double? crosshairX;
  final ChartPanelSettings? panel;
  final List<int> timestamps;
  final double verticalZoom;
  final bool dark;
  final StudyAppearance appearance;
  final ChartStudyDomainMemo domainMemo;
  final ChartStudyScaleTransform scaleTransform;
  int colorFor(ChartStudyLine line,int index)=>appearance.colorFor(study,line,index,
    primary:StudyAppearance.plotNames(study).first==line.name);

  @override
  void paint(Canvas canvas, Size size) {
    final preferences = panel;
    final fill = preferences == null ? background :
      dark && preferences.backgroundColor == 0xFFFFFFFF
        ? const Color(0xFF000D16) : Color(preferences.backgroundColor);
    final ink = preferences == null ? foreground :
      dark && preferences.axisTextColor == 0xFF000000
        ? Colors.white70 : Color(preferences.axisTextColor);
    final font = (preferences?.axisTextSize ?? 12).toDouble();
    canvas.drawRect(Offset.zero & size, Paint()..color = fill);
    final width = size.width - 61;
    if (width <= 30 || size.height <= 30 || count == 0) return;
    const top = 18.0;
    final height = size.height - top - 3;
    final domain = scaleTransform.apply(domainMemo.valuesFor(study, lines, viewport, width, count)
      .zoom(verticalZoom));
    double y(double value) => domain.y(value, top, height);
    final grid = Paint()..color = border..strokeWidth = .6;
    canvas.drawLine(Offset.zero, Offset(size.width, 0), grid);
    if (preferences == null || preferences.scaleLineColor != 0x00000000) {
      canvas.drawLine(Offset(width, 0), Offset(width, size.height),
        Paint()..color = preferences == null ? border : Color(preferences.scaleLineColor)
          ..strokeWidth = .75);
    }
    final band = appearance.guides ? ChartStudyGuides.band(study) : null;
    if (band != null) {
      final upper = y(band.$2).clamp(top, top + height).toDouble();
      final lower = y(band.$1).clamp(top, top + height).toDouble();
      if (lower > upper) canvas.drawRect(Rect.fromLTRB(0, upper, width, lower),
        Paint()..color = const Color(0xFF7E57C2).withValues(alpha: .055));
    }
    if (preferences != null && preferences.verticalGridVisible) {
      for (final mark in ChartSourceTimeGrid.verified(viewport: viewport,
          plotWidth: width, candleCount: count, timestamps: timestamps)) {
        _vertical(canvas, mark.x, 0, size.height,
          Color(preferences.verticalGridColor), preferences.verticalGridStroke);
      }
    }
    final ticks = ChartStudyGuides.ticks(study, domain.minimum,
      domain.maximum, height, font, includeGuides: appearance.guides);
    final rulerStep = ChartStudyVisualStyle.rulerStep(ticks,
      domain.maximum - domain.minimum);
    final badgeHeight = math.max(16.0,font+4);
    final cross = crosshairX;
    final snap = cross != null && cross.isFinite
      ? ChartCrosshairSnap.resolve(viewport: viewport,
          touchX: cross, plotWidth: width, candleCount: count)
      : null;
    final index = cross != null ? (snap?.index ?? -1) : count - 1;
    final reservations = ChartPriceLabelReservations(size.height);
    // Indicator value badges take precedence over ordinary axis ticks.
    final badges = <({double top, String text, Color color})>[];
    if (appearance.values) for (final line in lines) {
      if (index < 0 || index >= line.values.length) continue;
      final value = line.values[index];
      if (value == null || !value.isFinite ||
          value < domain.minimum || value > domain.maximum) continue;
      final at = reservations.reserve(y(value), badgeHeight);
      if (at == null) continue;
      badges.add((top: at, text: ChartStudyVisualStyle.axisText(value, rulerStep),
        color: Color(colorFor(line,index))));
    }
    for (final tick in ticks) {
      final py = y(tick);
      if (!py.isFinite || py < top || py > top+height) continue;
      final reference = (band != null && (tick == band.$1 || tick == band.$2)) ||
        (appearance.guides && tick == 0 && ChartStudyGuides.zeroLine(study));
      if (reference || preferences == null || preferences.horizontalGridVisible) {
        final paint = Paint()
          ..color = reference ? ink.withValues(alpha: .36) :
            preferences == null ? border : Color(preferences.horizontalGridColor)
          ..strokeWidth = .6;
        if (reference || preferences?.horizontalGridStroke == ChartGridStroke.dashed) {
          for (var x = 0.0; x < width; x += 8) {
            canvas.drawLine(Offset(x, py), Offset(math.min(x + 4, width), py), paint);
          }
        } else {
          canvas.drawLine(Offset(0, py), Offset(width, py), paint);
        }
      }
      final at = reservations.reserve(py, font+2);
      if (at != null) {
        _label(canvas, ChartStudyVisualStyle.axisText(tick, rulerStep),
          Offset(width + 3, at), ink, font, 55);
      }
    }
    final (start, end) = viewport.visibleIndices(
      plotWidth: width, candleCount: count);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, top, width, height));
    // Histograms first, then overlay lines. All x values use candle centers.
    for (final line in lines.where((line) => line.histogram)) {
      final zero = y(0);
      final paint = Paint();
      for (var i = start; i < end && i < line.values.length; i++) {
        final value = line.values[i];
        if (value == null || !value.isFinite) continue;
        final x = viewport.chartX(index: i, candleCount: count, plotWidth: width);
        final py = y(value);
        if (!py.isFinite || !zero.isFinite || !x.isFinite) continue;
        paint.color = Color(colorFor(line,i));
        canvas.drawRect(Rect.fromLTRB(x - viewport.barWidth * .32,
          math.min(zero, py), x + viewport.barWidth * .32,
          math.max(zero, py)), paint);
      }
    }
    for (final line in lines.where((line) => !line.histogram)) {
      final path = Path();
      var started = false;
      for (var i = start; i < end && i < line.values.length; i++) {
        final value = line.values[i];
        if (value == null || !value.isFinite) {
          started = false;
          continue;
        }
        final x = viewport.chartX(index: i, candleCount: count, plotWidth: width);
        if (started) {
          path.lineTo(x, y(value));
        } else {
          path.moveTo(x, y(value));
          started = true;
        }
      }
      canvas.drawPath(path, Paint()..color = Color(colorFor(line,0))
        ..strokeWidth = appearance.widthFor(line.name)..style = PaintingStyle.stroke);
    }
    canvas.restore();
    if (snap != null) {
      _vertical(canvas, snap.x, 0, size.height,
        Color(preferences?.crosshairColor ?? 0xFF9E9E9E),
        preferences?.crosshairStroke ?? ChartGridStroke.dashed);
    }
    for (final badge in badges) {
      final rect = Rect.fromLTWH(width + 1, badge.top, 59, badgeHeight);
      canvas.drawRect(rect, Paint()..color = badge.color);
      final ink = badge.color.computeLuminance() > .45 ? Colors.black : Colors.white;
      _label(canvas, badge.text, Offset(width + 4, badge.top + 2), ink, font, 54);
    }
    final spans = <TextSpan>[TextSpan(text: title, style: TextStyle(color: ink))];
    if(appearance.legendValues) for (final line in lines) {
      if (index < 0 || index >= line.values.length) continue;
      final v = line.values[index];
      if (v == null || !v.isFinite) continue;
      spans.add(TextSpan(text: '  ${line.name} ${ChartStudyVisualStyle.valueText(v)}',
        style: TextStyle(color: Color(colorFor(line,index)))));
    }
    final legend = TextPainter(text: TextSpan(
      style: const TextStyle(fontFamily: 'Roboto', fontSize: 11), children: spans),
      textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')
      ..layout(maxWidth: width - 10);
    legend.paint(canvas, const Offset(5, 2));
    legend.dispose();
  }

  static void _vertical(Canvas canvas, double x, double top, double bottom,
      Color color, ChartGridStroke stroke) {
    final paint = Paint()..color = color..strokeWidth = .75;
    if (stroke == ChartGridStroke.solid) {
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
    } else {
      for (var y = top; y < bottom; y += 8) {
        canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 4, bottom)), paint);
      }
    }
  }

  static void _label(Canvas canvas, String label, Offset point,
      Color color, double fontSize, double width) {
    if (width <= 0) return;
    TextPainter measure(double size) => TextPainter(
      text: TextSpan(text: label, style: TextStyle(fontFamily: 'Roboto',
        fontFamilyFallback: ['Noto Sans Arabic'], color: color, fontSize: size)),
      maxLines: 1, textDirection: TextDirection.ltr)..layout();
    var painter = measure(fontSize);
    if (painter.width > width && fontSize > 8) {
      final fitted = (fontSize * width / painter.width).clamp(8.0, fontSize).toDouble();
      painter.dispose();
      painter = measure(fitted);
    }
    if (painter.width > width) {
      // Never silently crop the last digit of a displayed indicator value.
      painter.dispose();
      painter = TextPainter(text: TextSpan(text: label,
        style: TextStyle(fontFamily: 'Roboto',
          fontFamilyFallback: ['Noto Sans Arabic'], color: color, fontSize: 8)),
        maxLines: 1, ellipsis: '…', textDirection: TextDirection.ltr)
        ..layout(maxWidth: width);
    }
    painter.paint(canvas, point);
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _StudyPainter old) =>
    old.study != study || old.title != title || !identical(old.lines, lines) ||
    old.viewport != viewport || old.count != count ||
    old.background != background || old.foreground != foreground ||
    old.border != border || old.crosshairX != crosshairX || old.panel != panel ||
    !identical(old.timestamps, timestamps) || old.verticalZoom != verticalZoom ||
    old.dark != dark || old.appearance != appearance || old.scaleTransform != scaleTransform;
}
