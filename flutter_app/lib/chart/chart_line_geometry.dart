import 'dart:math' as math;
import 'dart:ui';

import 'chart_annotations.dart';

typedef ChartStroke = ({Offset start, Offset end});

/// Source-anchored drawing geometry, converted to the same viewport used by
/// the market candles. This module never invents OHLC or future chart points.
class ChartLineGeometry {
  const ChartLineGeometry._();
  static const timeZoneRatios = <int>[0, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233];
  static const channelRatios = ChartChannelSettings.fibonacciLevels;

  static List<({double ratio,double x})> timeZoneMarks(Offset start,Offset end,
      ChartTimeZoneSettings settings,{ChartDrawingTool tool=ChartDrawingTool.fibonacciTimeZone,Offset? origin}){
    final dx=end.dx-start.dx;
    final base=tool==ChartDrawingTool.trendFibTime?origin:start;
    final ratios=settings.ratiosFor(tool);
    if(!tool.timeProjectionTool||base==null||!base.isFinite||!start.isFinite||!end.isFinite||
      !dx.isFinite||dx.abs()<1e-8||!ChartTimeZoneSettings.valid(ratios))return [];
    return [for(final ratio in ratios)
      if((base.dx+dx*ratio).isFinite)(ratio:ratio,x:base.dx+dx*ratio)];
  }

  static List<Rect> timeZoneFill(Offset start,Offset end,Rect bounds,ChartTimeZoneSettings settings,
    {ChartDrawingTool tool=ChartDrawingTool.fibonacciTimeZone,Offset? origin}){
    if(!settings.fill||!bounds.isFinite||bounds.isEmpty)return [];
    final positions=timeZoneMarks(start,end,settings,tool:tool,origin:origin).map((m)=>m.x).toList()..sort();
    return [for(var i=1;i<positions.length;i+=2)
      if(positions[i]>bounds.left&&positions[i-1]<bounds.right)
        Rect.fromLTRB(math.max(bounds.left,positions[i-1]),bounds.top,
          math.min(bounds.right,positions[i]),bounds.bottom)];
  }

  static Offset channelDisplacement(Offset start,Offset end,Offset offset){
    final dx=end.dx-start.dx,dy=end.dy-start.dy;
    return dx.abs()>1e-8?Offset(0,offset.dy-(start.dy+dy*(offset.dx-start.dx)/dx)):
      Offset(offset.dx-start.dx,0);
  }

  /// A finite quadrilateral covering the visible portion between ratios 0 and 1.
  /// The painter clips it to the plot; no market data is synthesized.
  static List<Offset> channelFill({required ChartDrawingTool tool,required Offset start,
      required Offset end,required Offset offset,required Rect bounds,
      required ChartChannelSettings settings}){
    if(!tool.configurableChannel||!settings.fill||!start.isFinite||!end.isFinite||!offset.isFinite)return [];
    final d=end-start,shift=channelDisplacement(start,end,offset);
    final magnitude=d.distanceSquared;
    if(!magnitude.isFinite||magnitude<1e-10||!shift.isFinite||shift.distanceSquared<1e-10)return [];
    var low=0.0,high=1.0;
    final forward=d.dx>=0;
    final extendBefore=forward?settings.extendLeft:settings.rightFor(tool);
    final extendAfter=forward?settings.rightFor(tool):settings.extendLeft;
    // Express each clip corner in the channel's skew basis. Orthogonal
    // projection onto d underestimates coverage when the offset is oblique.
    final determinant=d.dx*shift.dy-d.dy*shift.dx;
    if(!determinant.isFinite||determinant.abs()<1e-10)return [];
    for(final corner in [bounds.topLeft,bounds.topRight,bounds.bottomLeft,bounds.bottomRight]){
      final v=corner-start;
      final t=(v.dx*shift.dy-v.dy*shift.dx)/determinant;
      if(!t.isFinite)return [];
      if(extendBefore)low=math.min(low,t);
      if(extendAfter)high=math.max(high,t);
    }
    final a=start+d*low,b=start+d*high;
    final result=[a,b,b+shift,a+shift];
    return result.every((p)=>p.isFinite)?result:[];
  }

  static List<ChartStroke> strokes({
    required ChartDrawingTool tool,
    required Offset start,
    required Offset end,
    required Rect bounds,
    Offset? offset,
    ChartPitchforkSettings pitchforkSettings=const ChartPitchforkSettings(),
    ChartChannelSettings channelSettings=const ChartChannelSettings(),
    ChartTimeZoneSettings timeZoneSettings=const ChartTimeZoneSettings(),
    ChartResistanceSettings resistanceSettings=ChartResistanceSettings.standard,
  }) {
    ChartStroke? segment(Offset a, Offset b,
        {double low = 0, double high = 1}) {
      final direction = b - a;
      if (!a.isFinite||!b.isFinite||!direction.isFinite||!direction.distanceSquared.isFinite||direction.distanceSquared < 1e-10) return null;
      var minT = low;
      var maxT = high;
      bool clip(double p, double q) {
        if (p.abs() < 1e-10) return q >= 0;
        final t = q / p;
        if (p < 0) {
          minT = math.max(minT, t);
        } else {
          maxT = math.min(maxT, t);
        }
        return minT <= maxT;
      }
      if (!clip(-direction.dx, a.dx - bounds.left) ||
          !clip(direction.dx, bounds.right - a.dx) ||
          !clip(-direction.dy, a.dy - bounds.top) ||
          !clip(direction.dy, bounds.bottom - a.dy)) return null;
      final first=a+direction*minT,last=a+direction*maxT;
      return first.isFinite&&last.isFinite?(start:first,end:last):null;
    }

    if (!bounds.isFinite||bounds.isEmpty||!start.isFinite || !end.isFinite || (offset != null && !offset.isFinite)) return [];
    if(tool.resistanceTool){
      final a=resistanceSettings.reverse?end:start,b=resistanceSettings.reverse?start:end;
      final d=b-a;
      if(!d.isFinite||!d.distanceSquared.isFinite||d.distanceSquared<1e-10||
        !ChartResistanceSettings.valid(resistanceSettings.levels)||
        !ChartResistanceSettings.valid(resistanceSettings.timeLevels))return [];
      final result=<ChartStroke>[];
      void add(ChartStroke? line){if(line!=null)result.add(line);}
      if(resistanceSettings.showTrendLine)add(segment(a,b));
      if(tool==ChartDrawingTool.fibResistanceFan){
        // Rays through price fractions at B's time, and time fractions at B's price.
        final targets=<Offset>{
          for(final ratio in resistanceSettings.levels)a+Offset(d.dx,d.dy*ratio),
          for(final ratio in resistanceSettings.timeLevels)a+Offset(d.dx*ratio,d.dy),
        };
        for(final target in targets){
          add(segment(a,target,high:double.infinity));
        }
      }else{
        // Display-space arcs centered at B, facing A. Radius is the
        // chosen fraction of the projected A-B distance.
        final circles=tool==ChartDrawingTool.fibCircles;
        final center=circles?a+d/2:b;
        final angle=math.atan2(-d.dy,-d.dx);
        final sweep=circles||resistanceSettings.fullCircle?2*math.pi:math.pi;
        for(final ratio in resistanceSettings.levels){
          final rx=circles?d.dx.abs()*ratio/2:d.distance*ratio;
          final ry=circles?d.dy.abs()*ratio/2:d.distance*ratio;
          if(!rx.isFinite||!ry.isFinite||math.max(rx,ry)<1e-8)continue;
          if(circles&&(rx<1e-8||ry<1e-8)){
            add(segment(center-Offset(rx,ry),center+Offset(rx,ry)));continue;
          }
          // Separate price/time radii make the shape circular at 45 degrees.
          // Quarter-turn sampling starts at the horizontal extremum.
          final startAngle=circles?0.0:angle-sweep/2;
          final steps=(((math.max(rx,ry).clamp(1.0,500.0)*sweep/3).ceil()+3)~/4*4).clamp(32,256);
          Offset point(int i)=>center+Offset(rx*math.cos(startAngle+sweep*i/steps),
            ry*math.sin(startAngle+sweep*i/steps));
          for(var i=0;i<steps;i++){add(segment(point(i),point(i+1)));}
        }
      }
      return result;
    }
    if (tool == ChartDrawingTool.ellipse) {
      final center = (start + end) / 2;
      final rx = (end.dx - start.dx).abs() / 2;
      final ry = (end.dy - start.dy).abs() / 2;
      if (rx < 1e-8 || ry < 1e-8) {
        final line = segment(start, end);
        return line == null ? [] : [line];
      }
      // Hit testing and painting consume identical clipped strokes.
      final steps = (math.max(rx, ry) / 2).ceil().clamp(48, 192).toInt();
      Offset at(int n) {
        final theta = n * 2 * math.pi / steps;
        return center + Offset(rx * math.cos(theta), ry * math.sin(theta));
      }
      return [
        for (var i = 0; i < steps; i++)
          if (segment(at(i), at(i + 1)) case final line?) line,
      ];
    }
    if (tool.timeProjectionTool) {
      if(tool==ChartDrawingTool.trendFibTime&&offset==null)return [];
      return [
        if(tool==ChartDrawingTool.trendFibTime&&timeZoneSettings.showTrendLine)
          if(segment(start,end) case final line?)line,
        for (final mark in timeZoneMarks(start,end,timeZoneSettings,tool:tool,origin:offset))
          if (segment(Offset(mark.x, 0),
            Offset(mark.x, 1),
            low: double.negativeInfinity, high: double.infinity) case final line?) line,
      ];
    }
    if (tool.pitchforkTool && offset != null) {
      final middle = (end + offset) / 2;
      final origin=switch(tool){
        ChartDrawingTool.modifiedSchiffPitchfork=>(start+end)/2,
        ChartDrawingTool.schiffPitchfork=>Offset(start.dx,(start.dy+end.dy)/2),
        _=>start,
      };
      final direction = middle - origin;
      if (!direction.isFinite || !direction.distanceSquared.isFinite ||
          direction.distanceSquared < 1e-10 ||
          !ChartPitchforkSettings.valid(pitchforkSettings.levels)) {
        return [];
      }
      final displacement = end - middle;
      // Extension follows the physical time axis, not the order of clicks.
      // The left edge is t=1 when the median slopes toward earlier bars.
      // A vertical median has no physical left/right, so retain its
      // anchor-order projection (which extends along the price axis).
      final forward = direction.dx >= 0;
      final extendBefore =
          forward ? pitchforkSettings.extendLeft : pitchforkSettings.extendRight;
      final extendAfter =
          forward ? pitchforkSettings.extendRight : pitchforkSettings.extendLeft;
      final low = extendBefore ? double.negativeInfinity : 0.0;
      final high = extendAfter ? double.infinity : 1.0;
      return [
        for(final ratio in pitchforkSettings.levels)
          if(segment(ratio==0?origin:middle+displacement*ratio,
            ratio==0?middle:middle+displacement*ratio+direction,
            low:low,high:high) case final line?)line,
      ];
    }
    if (tool == ChartDrawingTool.flatTopBottom && offset != null) {
      return [
        if (segment(start, end) case final line?) line,
        if (segment(Offset(start.dx, offset.dy), Offset(end.dx, offset.dy))
            case final line?) line,
      ];
    }
    if (tool == ChartDrawingTool.disjointChannel && offset != null) {
      final direction = end - start;
      return [
        if (segment(start, end) case final line?) line,
        if (segment(offset, offset + direction) case final line?) line,
      ];
    }
    if(tool.configurableChannel&&offset!=null){
      final displacement=channelDisplacement(start,end,offset);
      final ratios=channelSettings.ratiosFor(tool);
      if(!displacement.isFinite||!ChartFibSettings.validLevels(ratios))return [];
      // Legacy Fibonacci rays followed A->B even with reversed anchors.
      // Explicit settings define physical left/right extensions.
      final forward=end.dx>=start.dx;
      final legacy=channelSettings.isDefault&&tool==ChartDrawingTool.fibonacciChannel;
      final before=!legacy&&(forward?channelSettings.extendLeft:channelSettings.rightFor(tool));
      final after=legacy||(forward?channelSettings.rightFor(tool):channelSettings.extendLeft);
      return [
        for(final ratio in ratios)
          if(segment(start+displacement*ratio,end+displacement*ratio,
            low:before?double.negativeInfinity:0,
            high:after?double.infinity:1) case final line?)line,
      ];
    }
    if (tool == ChartDrawingTool.crossLine) {
      final vertical = segment(start, start + const Offset(0, 1),
        low: double.negativeInfinity, high: double.infinity);
      final horizontal = segment(start, start + const Offset(1, 0),
        low: double.negativeInfinity, high: double.infinity);
      return [if (vertical != null) vertical, if (horizontal != null) horizontal];
    }
    if (tool == ChartDrawingTool.verticalLine) {
      final stroke = segment(start, start + const Offset(0, 1),
          low: double.negativeInfinity, high: double.infinity);
      return stroke == null ? [] : [stroke];
    }
    if (tool == ChartDrawingTool.horizontalRay) {
      final stroke = segment(start, start + const Offset(1, 0),
          high: double.infinity);
      return stroke == null ? [] : [stroke];
    }
    if (tool == ChartDrawingTool.ray ||
        tool == ChartDrawingTool.extendedLine) {
      final stroke = segment(start, end,
          low: tool == ChartDrawingTool.ray ? 0 : double.negativeInfinity,
          high: double.infinity);
      return stroke == null ? [] : [stroke];
    }
    final stroke = segment(start, end);
    return stroke == null ? [] : [stroke];
  }

  /// Generate visible ink segments without changing the underlying hit target.
  /// Keep phase across connected polyline samples (arcs and ellipses) and reset
  /// at discontinuities. Width controls dash spacing in logical pixels.
  static Iterable<ChartStroke> styledStrokes(Iterable<ChartStroke> strokes,
      ChartStrokeStyle style,double width) sync* {
    if(style==ChartStrokeStyle.solid){yield* strokes;return;}
    if(!width.isFinite||width<=0)return;
    final on=style==ChartStrokeStyle.dotted?math.max(1.0,width*.7):math.max(4.0,width*4);
    final off=style==ChartStrokeStyle.dotted?math.max(3.0,width*2.5):math.max(3.0,width*2.5);
    final cycle=on+off;
    var phase=0.0,pieces=0;
    Offset? previous;
    for(final stroke in strokes){
      final d=stroke.end-stroke.start,length=d.distance;
      if(!stroke.start.isFinite||!stroke.end.isFinite||!length.isFinite||length<1e-8){
        previous=null;phase=0;continue;
      }
      if(previous==null||(previous-stroke.start).distance>1e-7)phase=0;
      var cursor=0.0;
      while(cursor<length-1e-8){
        final ink=phase<on;
        final remaining=(ink?on:cycle)-phase;
        final step=math.min(length-cursor,remaining);
        if(step<=1e-8){phase=ink?on:0;continue;}
        if(ink){
          if(pieces++>=16384)return;
          yield (start:stroke.start+d*(cursor/length),
            end:stroke.start+d*((cursor+step)/length));
        }
        cursor+=step;phase+=step;
        if(phase>=cycle-1e-8)phase=0;
        else if((phase-on).abs()<1e-8)phase=on;
      }
      previous=stroke.end;
    }
  }

  /// Signed angle in current display coordinates. Price rise is positive.
  /// Screen angle changes with independent horizontal and vertical zoom.
  static double? trendAngle(Offset start,Offset end){
    if(!start.isFinite||!end.isFinite||(end-start).distanceSquared<1e-10)return null;
    return math.atan2(start.dy-end.dy,end.dx-start.dx)*180/math.pi;
  }

  static double distanceToStroke(Offset point, ChartStroke stroke) {
    final d = stroke.end - stroke.start;
    final magnitude = d.distanceSquared;
    if (magnitude < 1e-10) return (point - stroke.start).distance;
    final projection = ((point - stroke.start).dx * d.dx +
            (point - stroke.start).dy * d.dy) /
        magnitude;
    final t = projection.clamp(0.0, 1.0);
    return (point - (stroke.start + d * t)).distance;
  }
}
