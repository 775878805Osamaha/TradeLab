import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_line_geometry.dart';

void main() {
  const bounds = Rect.fromLTWH(0, 0, 100, 100);
  const start = Offset(20, 80);
  const end = Offset(60, 40);

  test('trend angle measures the current projection without modifying source points',(){
    expect(ChartLineGeometry.trendAngle(start,end),45);
    expect(ChartLineGeometry.trendAngle(const Offset(10,10),const Offset(20,20)),-45);
    expect(ChartLineGeometry.trendAngle(start,start),isNull);
    expect(ChartLineGeometry.trendAngle(const Offset(double.nan,0),end),isNull);
  });
  test('modified Schiff uses midpoint of A and B and shares parallel slope',(){
    const a=Offset(20,80),b=Offset(40,40),c=Offset(60,60);
    final lines=ChartLineGeometry.strokes(tool:ChartDrawingTool.modifiedSchiffPitchfork,
      start:a,end:b,offset:c,bounds:bounds);
    expect(lines.length,3);
    expect(lines.first.start,const Offset(30,60));
    for(final line in lines){
      expect((line.end.dy-line.start.dy)/(line.end.dx-line.start.dx),closeTo(-.5,1e-9));
    }
  });
  test('Schiff median uses first X and midpoint Y, and custom offsets share slope',(){
    const a=Offset(20,80),b=Offset(40,40),c=Offset(60,60);
    final lines=ChartLineGeometry.strokes(tool:ChartDrawingTool.schiffPitchfork,
      start:a,end:b,offset:c,bounds:bounds);
    expect(lines.length,3);
    expect(lines.first.start,const Offset(20,60));
    for(final line in lines){
      expect((line.end.dy-line.start.dy)/(line.end.dx-line.start.dx),closeTo(-1/3,1e-9));
    }
    final custom=ChartLineGeometry.strokes(tool:ChartDrawingTool.schiffPitchfork,
      start:a,end:b,offset:c,bounds:bounds,pitchforkSettings:
      const ChartPitchforkSettings(levels:[0,.5,-.5],extendRight:false));
    expect(custom.first.end,const Offset(50,50));
    expect(custom[1].start,const Offset(45,45));
    expect(custom[2].start,const Offset(55,55));
    final extended=ChartLineGeometry.strokes(tool:ChartDrawingTool.schiffPitchfork,
      start:a,end:b,offset:c,bounds:bounds,pitchforkSettings:
      const ChartPitchforkSettings(levels:[0],extendLeft:true));
    expect(extended.single.start.dx,closeTo(0,1e-9));
    expect(extended.single.end.dx,closeTo(100,1e-9));
  });
  for (final kind in [
    ChartDrawingTool.pitchfork,
    ChartDrawingTool.schiffPitchfork,
    ChartDrawingTool.modifiedSchiffPitchfork,
  ]) {
    test('${kind.name} extends toward the requested edge with reversed anchors', () {
      const a = Offset(66, 44);
      const b = Offset(47, 50);
      const c = Offset(33, 54);
      List<ChartStroke> lines({required bool left, required bool right}) =>
          ChartLineGeometry.strokes(
            tool: kind, start: a, end: b, offset: c, bounds: bounds,
            pitchforkSettings: ChartPitchforkSettings(
              levels: const [0, 1, -1],
              extendLeft: left, extendRight: right,
            ),
          );

      final finite = lines(left: false, right: false);
      final right = lines(left: false, right: true);
      final left = lines(left: true, right: false);
      final both = lines(left: true, right: true);
      for (final result in [finite, right, left, both]) {
        expect(result, hasLength(3));
      }
      for (var i = 0; i < finite.length; i++) {
        expect(right[i].start.dx, closeTo(bounds.right, 1e-8));
        expect(right[i].end, finite[i].end);
        expect(left[i].start, finite[i].start);
        expect(left[i].end.dx, closeTo(bounds.left, 1e-8));
        expect(both[i].start.dx, closeTo(bounds.right, 1e-8));
        expect(both[i].end.dx, closeTo(bounds.left, 1e-8));
        expect(
          ChartLineGeometry.distanceToStroke(finite[i].start, both[i]),
          closeTo(0, 1e-8),
        );
      }
    });
  }

  test('a vertical pitchfork retains anchor-order projection', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.pitchfork,
      start: const Offset(40, 30),
      end: const Offset(25, 60),
      offset: const Offset(55, 80),
      bounds: bounds,
    );
    expect(lines, hasLength(3));
    for (final line in lines) {
      expect(line.start.dx, line.end.dx);
      expect(line.end.dy, bounds.bottom);
    }
  });

  test('trend segment remains between its two anchors', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.trendLine,
      start: start, end: end, bounds: bounds,
    );
    expect(lines, hasLength(1));
    expect(lines.single.start, start);
    expect(lines.single.end, end);
  });

  test('ray begins at price/time anchor and extends to plot edge', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.ray,
      start: start, end: end, bounds: bounds,
    );
    expect(lines.single.start, start);
    expect(lines.single.end, const Offset(100, 0));
    expect(ChartLineGeometry.distanceToStroke(
        const Offset(80, 20), lines.single), closeTo(0, 1e-8));
  });

  test('extended line clips both past and future screen edges', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.extendedLine,
      start: start, end: end, bounds: bounds,
    );
    expect(lines.single.start, const Offset(0, 100));
    expect(lines.single.end, const Offset(100, 0));
  });

  test('horizontal ray uses one candle and grows rightward only', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.horizontalRay,
      start: start, end: start, bounds: bounds,
    );
    expect(lines.single.start, start);
    expect(lines.single.end, const Offset(100, 80));
  });

  test('vertical line uses one candle and spans the full price axis', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.verticalLine,
      start: start, end: start, bounds: bounds,
    );
    expect(lines.single.start, const Offset(20, 0));
    expect(lines.single.end, const Offset(20, 100));
  });

  test('three-anchor channel creates two independent parallel borders', () {
    final lines = ChartLineGeometry.strokes(
      tool: ChartDrawingTool.parallelChannel,
      start: start, end: end,
      offset: const Offset(45, 30), bounds: bounds,
    );
    expect(lines, hasLength(2));
    expect(lines[0].start, start);
    expect(lines[0].end, end);
    expect(lines[1].start, const Offset(20, 55));
    expect(lines[1].end, const Offset(60, 15));
  });

  test('parallel and Fibonacci channel support custom ratios and physical extension',(){
    const a=Offset(20,80),b=Offset(60,40),c=Offset(45,30);
    const settings=ChartChannelSettings(levels:[0,.5,1],extendLeft:true,extendRight:true,fill:true);
    for(final tool in [ChartDrawingTool.parallelChannel,ChartDrawingTool.fibonacciChannel]){
      final lines=ChartLineGeometry.strokes(tool:tool,start:a,end:b,offset:c,bounds:bounds,channelSettings:settings);
      expect(lines.length,3);
      expect(lines[1].start.dy-lines[1].end.dy,closeTo(lines[1].end.dx-lines[1].start.dx,1e-9));
      final fill=ChartLineGeometry.channelFill(tool:tool,start:a,end:b,offset:c,bounds:bounds,settings:settings);
      expect(fill.length,4);
      expect(fill[3]-fill[0],const Offset(0,-25));
      expect(fill.first.dx,lessThanOrEqualTo(0));
    }
    final reversed=ChartLineGeometry.strokes(tool:ChartDrawingTool.parallelChannel,
      start:b,end:a,offset:c,bounds:bounds,
      channelSettings:const ChartChannelSettings(levels:[0],extendRight:true));
    expect(reversed.single.start,const Offset(100,0));
    expect(reversed.single.end,a);
    expect(ChartLineGeometry.channelFill(tool:ChartDrawingTool.parallelChannel,start:a,end:a,
      offset:c,bounds:bounds,settings:settings),isEmpty);
  });
  test('oblique channel fill reaches the same horizontal clip edges as extended strokes',(){
    const a=Offset(40,60),b=Offset(50,20),c=Offset(45,80);
    final fill=ChartLineGeometry.channelFill(tool:ChartDrawingTool.parallelChannel,
      start:a,end:b,offset:c,bounds:bounds,
      settings:const ChartChannelSettings(extendLeft:true,extendRight:true,fill:true));
    expect(fill.first.dx,closeTo(0,1e-9));
    expect(fill[1].dx,closeTo(100,1e-9));
    expect(fill[2].dx,closeTo(100,1e-9));
  });
  test('custom time zones share exact mark positions with strokes and clipped fill',(){
    const settings=ChartTimeZoneSettings(levels:[-1,0,.5,2,5],fill:true);
    const a=Offset(20,80),b=Offset(40,30);
    final marks=ChartLineGeometry.timeZoneMarks(a,b,settings);
    expect(marks.map((m)=>m.x),[0,20,30,60,120]);
    final lines=ChartLineGeometry.strokes(tool:ChartDrawingTool.fibonacciTimeZone,
      start:a,end:b,bounds:bounds,timeZoneSettings:settings);
    expect(lines.map((s)=>s.start.dx),[0,20,30,60]);
    expect(ChartLineGeometry.timeZoneFill(a,b,bounds,settings),
      [const Rect.fromLTRB(0,0,20,100),const Rect.fromLTRB(30,0,60,100)]);
    expect(ChartLineGeometry.timeZoneMarks(b,a,settings).map((m)=>m.x),[60,40,30,0,-60]);
    expect(ChartLineGeometry.timeZoneMarks(a,a,settings),isEmpty);
    expect(ChartLineGeometry.timeZoneMarks(a,b,const ChartTimeZoneSettings()).length,13);
  });
  test('trend fib time uses A-B interval and C as projection origin',(){
    const a=Offset(10,80),b=Offset(30,40),c=Offset(45,60);
    const settings=ChartTimeZoneSettings(levels:[0,.5,1,2],fill:true,showTrendLine:false);
    final marks=ChartLineGeometry.timeZoneMarks(a,b,settings,tool:ChartDrawingTool.trendFibTime,origin:c);
    expect(marks.map((m)=>m.x),[45,55,65,85]);
    expect(ChartLineGeometry.strokes(tool:ChartDrawingTool.trendFibTime,
      start:a,end:b,offset:c,bounds:bounds,timeZoneSettings:settings).map((s)=>s.start.dx),[45,55,65,85]);
    expect(ChartLineGeometry.timeZoneFill(a,b,bounds,settings,tool:ChartDrawingTool.trendFibTime,origin:c),
      [const Rect.fromLTRB(45,0,55,100),const Rect.fromLTRB(65,0,85,100)]);
    expect(ChartLineGeometry.timeZoneMarks(b,a,settings,tool:ChartDrawingTool.trendFibTime,origin:c)
      .map((m)=>m.x),[45,35,25,5]);
    expect(ChartLineGeometry.timeZoneMarks(a,b,settings,tool:ChartDrawingTool.trendFibTime),isEmpty);
    expect(ChartLineGeometry.strokes(tool:ChartDrawingTool.trendFibTime,
      start:a,end:b,offset:c,bounds:bounds).first,(start:a,end:b));
  });
  test('resistance fan projects independent price and time rays',(){
    const a=Offset(20,80),b=Offset(60,40);
    const style=ChartResistanceSettings(levels:[.5,1],timeLevels:[.5,1],showTrendLine:false);
    final lines=ChartLineGeometry.strokes(tool:ChartDrawingTool.fibResistanceFan,start:a,end:b,
      bounds:bounds,resistanceSettings:style);
    expect(lines.length,3);
    expect(lines.every((l)=>l.start==a),isTrue);
    expect(lines.map((l)=>((l.end.dy-l.start.dy)/(l.end.dx-l.start.dx))),[-.5,-1,-2]);
    final reversed=ChartLineGeometry.strokes(tool:ChartDrawingTool.fibResistanceFan,start:a,end:b,
      bounds:bounds,resistanceSettings:const ChartResistanceSettings(levels:[.5],timeLevels:[.5],reverse:true,showTrendLine:false));
    expect(reversed.every((l)=>l.start==b),isTrue);
  });
  test('resistance arcs follow selected radius and full circles close',(){
    const a=Offset(30,50),b=Offset(70,50);
    final half=ChartLineGeometry.strokes(tool:ChartDrawingTool.fibResistanceArcs,start:a,end:b,bounds:bounds,
      resistanceSettings:const ChartResistanceSettings(levels:[.5],showTrendLine:false));
    expect(half,isNotEmpty);
    for(final l in half){
      expect((l.start-b).distance,closeTo(20,1e-8));
      expect(l.start.dx,lessThanOrEqualTo(70.000001));
    }
    final full=ChartLineGeometry.strokes(tool:ChartDrawingTool.fibResistanceArcs,start:a,end:b,bounds:bounds,
      resistanceSettings:const ChartResistanceSettings(levels:[.5],showTrendLine:false,fullCircle:true));
    expect((full.first.start-full.last.end).distance,lessThan(1e-8));
    expect(full.any((l)=>l.start.dx>70),isTrue);
    expect(ChartLineGeometry.strokes(tool:ChartDrawingTool.fibResistanceArcs,start:a,end:a,bounds:bounds),isEmpty);
  });
  test('Fib circles use independent axes and retain their center on reversal',(){
    const a=Offset(30,40),b=Offset(70,60),center=Offset(50,50);
    const style=ChartResistanceSettings(levels:[1],showTrendLine:false);
    List<ChartStroke> strokes(Offset first,Offset second)=>ChartLineGeometry.strokes(
      tool:ChartDrawingTool.fibCircles,start:first,end:second,bounds:bounds,resistanceSettings:style);
    final lines=strokes(a,b);
    expect(lines,isNotEmpty);
    expect((lines.first.start-lines.last.end).distance,lessThan(1e-8));
    for(final l in [...lines,...strokes(b,a)]){
      final p=l.start-center;
      expect(p.dx*p.dx/400+p.dy*p.dy/100,closeTo(1,1e-8));
    }
    expect(lines.first.start,const Offset(70,50));
    expect(lines[lines.length~/4].start.dy,closeTo(60,1e-8));
    final round=strokes(const Offset(30,30),const Offset(70,70));
    for(final l in round){expect((l.start-center).distance,closeTo(20,1e-8));}
    expect(strokes(const Offset(30,50),const Offset(70,50)),
      [(start:const Offset(30,50),end:const Offset(70,50))]);
    expect(strokes(a,a),isEmpty);
    expect(ChartLineGeometry.strokes(tool:ChartDrawingTool.fibCircles,start:a,end:b,bounds:Rect.zero),isEmpty);
    expect(ChartResistanceSettings.circleDefaults.levels.length,11);
  });
  test('line dash phase stays continuous across curved segments and resets at gaps',(){
    const chain=<ChartStroke>[
      (start:Offset(0,10),end:Offset(3,10)),
      (start:Offset(3,10),end:Offset(11,10)),
      (start:Offset(20,20),end:Offset(31,20)),
    ];
    expect(ChartLineGeometry.styledStrokes(chain,ChartStrokeStyle.solid,1),chain);
    final dashed=ChartLineGeometry.styledStrokes(chain,ChartStrokeStyle.dashed,1).toList();
    expect(dashed,[
      (start:const Offset(0,10),end:const Offset(3,10)),
      (start:const Offset(3,10),end:const Offset(4,10)),
      (start:const Offset(7,10),end:const Offset(11,10)),
      (start:const Offset(20,20),end:const Offset(24,20)),
      (start:const Offset(27,20),end:const Offset(31,20)),
    ]);
    final dotted=ChartLineGeometry.styledStrokes([(start:const Offset(0,0),end:const Offset(9,0))],ChartStrokeStyle.dotted,1).toList();
    expect(dotted.map((s)=>s.start.dx),[0,4,8]);
    expect(dotted.map((s)=>s.end.dx),[1,5,9]);
    expect(ChartLineGeometry.styledStrokes(chain,ChartStrokeStyle.dashed,double.nan),isEmpty);
  });
  test('clipped drawings never extend into the right price scale', () {
    for (final type in ChartDrawingTool.values) {
      if (type == ChartDrawingTool.fibonacci ||
          type == ChartDrawingTool.horizontal) continue;
      final strokes = ChartLineGeometry.strokes(
          tool: type, start: start, end: end,
          offset: const Offset(45, 30), bounds: bounds);
      for (final stroke in strokes) {
        for (final point in [stroke.start, stroke.end]) {
          expect(bounds.inflate(.001).contains(point), isTrue,
              reason: 'Stroke escaped plot bounds: $type $point');
        }
      }
    }
  });
}
