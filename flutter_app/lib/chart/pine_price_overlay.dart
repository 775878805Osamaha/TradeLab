import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/tradelab_data.dart';
import 'chart_viewport.dart';
import 'pine_display_runtime.dart';
import 'pine_scalar_primitives.dart';

/// Scoped, actual runtime output: only line-break plots and label markers.
/// Index once at publish, paint only revealed visible bars. No generated
/// signals, no interpolation across na, and no price-axis or chart resizing.
final class PineOverlayData {
  PineOverlayData(PineDisplaySnapshot display,int count)
    :byBar=Map.unmodifiable(_index(display,count)),completedBars=count;
  final Map<int,List<PineVisualEvent>> byBar;
  final int completedBars;
  static Map<int,List<PineVisualEvent>> _index(PineDisplaySnapshot d,int count){
    final out=<int,List<PineVisualEvent>>{};
    for(final e in d.events){
      if(e.bar<0||e.bar>=count)throw ArgumentError('Visual record beyond revealed prefix');
      if(e.kind=='plot'&&e.args['style']=='plot.style_linebr'||
         e.kind=='plotshape'&&const {'shape.labelup','shape.labeldown'}.contains(e.args['style'])){
        out.putIfAbsent(e.bar,()=>[]).add(e);
      }
    }
    return {for(final e in out.entries)e.key:List.unmodifiable(e.value)};
  }
}
final class PinePriceOverlayPainter extends CustomPainter {
  PinePriceOverlayPainter({required this.data,required this.candles,
    required this.viewport,required this.scale,required this.plotWidth,
    required Listenable repaint}):super(repaint:repaint);
  final PineOverlayData data;
  final List<TradeCandle> candles;
  final ChartViewport Function() viewport;
  final ChartPriceScale Function() scale;
  final double plotWidth;
  Color? color(Object? x)=>x is PineRgba?Color(x.argb):null;
  @override void paint(Canvas canvas,Size size){
    if(data.completedBars!=candles.length||plotWidth<=0||size.height<=24)return;
    final v=viewport(),s=scale(),h=math.min(s.height,size.height-24);
    if(h<=0)return;
    final (start,end)=v.visibleIndices(plotWidth:plotWidth,candleCount:candles.length);
    double x(int i)=>v.chartX(index:i,candleCount:candles.length,plotWidth:plotWidth);
    final prior=<int,Offset>{};
    canvas.save();canvas.clipRect(Rect.fromLTWH(0,0,plotWidth,h));
    for(var i=math.max(0,start-1);i<end;i++){
      final current=<int,Offset>{};
      for(final e in data.byBar[i]??const <PineVisualEvent>[]){
        final a=e.args,c=color(a['color']);
        if(c==null||c.alpha==0)continue;
        if(e.kind=='plot'){
          final value=a['value'],idx=a['index'];
          if(value is! num||!value.isFinite||idx is! int)continue;
          final p=Offset(x(i),s.y(value.toDouble()));
          if(!p.dx.isFinite||!p.dy.isFinite)continue;
          final prev=prior[idx];
          final paint=Paint()..color=c..strokeWidth=(a['linewidth'] as num? ?? 1).toDouble();
          if(prev!=null){canvas.drawLine(prev,p,paint);}else{canvas.drawCircle(p,paint.strokeWidth/2,paint);}
          current[idx]=p;
        }else if(i>=start){
          final location=a['location'],label=a['text'];
          if(label is! String||label.isEmpty||!const {'location.abovebar','location.belowbar'}.contains(location))continue;
          final below=location=='location.belowbar';
          final low=s.y(candles[i].low),high=s.y(candles[i].high);
          final y=below?math.max(low,high)+5:math.min(low,high)-5;
          final text=TextPainter(text:TextSpan(text:label,style:TextStyle(color:color(a['textcolor'])??Colors.white,fontSize:10)),
            textDirection:TextDirection.ltr,maxLines:1)..layout(maxWidth:100);
          final left=x(i)-text.width/2-4,top=below?y:y-text.height-5;
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left,top,text.width+8,text.height+5),const Radius.circular(3)),Paint()..color=c);
          text.paint(canvas,Offset(left+4,top+2));text.dispose();
        }
      }
      prior..clear()..addAll(current);
    }
    canvas.restore();
  }
  @override bool shouldRepaint(covariant PinePriceOverlayPainter old)=>!identical(old.data,data)||!identical(old.candles,candles)||old.plotWidth!=plotWidth;
}
