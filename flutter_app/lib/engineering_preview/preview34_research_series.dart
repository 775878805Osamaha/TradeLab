import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Chronological plot. The caller supplies only revealed values.
class ResearchSeries extends StatefulWidget {
  const ResearchSeries({super.key,required this.values,required this.labels});
  final List<double> values;
  final List<String> labels;

  @override
  State<ResearchSeries> createState()=>_SeriesState();
}

class _SeriesState extends State<ResearchSeries> {
  int? selected;
  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    if (values.length < 2 || values.length != widget.labels.length ||
        values.any((x)=>!x.isFinite)) return const SizedBox.shrink();
    final last = values.length-1;
    final cursor = (selected ?? last).clamp(0,last).toInt();
    final color = Theme.of(context).colorScheme.primary;
    return Directionality(textDirection:TextDirection.ltr,child: Column(children:[
      LayoutBuilder(builder:(context,bounds){
        void seek(Offset p) {
          if (bounds.maxWidth <= 0) return;
          final i = (last*(p.dx/bounds.maxWidth).clamp(0,1)).round();
          if (i != selected) setState(()=>selected=i);
        }
        return GestureDetector(
          behavior:HitTestBehavior.opaque,
          onTapUp:(d)=>seek(d.localPosition),
          onHorizontalDragUpdate:(d)=>seek(d.localPosition),
          child:CustomPaint(size:Size(bounds.maxWidth,76),
            painter:_Curve(values,cursor,color)));
      }),
      Text('${widget.labels[cursor]} UTC   ·   ${values[cursor].toStringAsFixed(5)}',
          key:const Key('series-readout'),style:Theme.of(context).textTheme.bodySmall),
    ]));
  }
}

class _Curve extends CustomPainter {
  const _Curve(this.values,this.cursor,this.color);
  final List<double> values;
  final int cursor;
  final Color color;

  @override
  void paint(Canvas canvas,Size size) {
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    Offset point(int i)=>Offset(size.width*i/(values.length-1),
      hi==lo ? size.height/2 : 7+(hi-values[i])/(hi-lo)*(size.height-14));
    final path=Path()..moveTo(0,point(0).dy);
    for(int i=1;i<values.length;i++) {
      final p=point(i);
      path.lineTo(p.dx,p.dy);
    }
    canvas.drawPath(path,Paint()..style=PaintingStyle.stroke..strokeWidth=2..color=color);
    path..lineTo(size.width,size.height)..lineTo(0,size.height)..close();
    canvas.drawPath(path,Paint()..shader=LinearGradient(begin:Alignment.topCenter,
      end:Alignment.bottomCenter,colors:[color.withAlpha(66),color.withAlpha(0)])
      .createShader(Offset.zero & size));
    final focus=point(cursor);
    canvas.drawLine(Offset(focus.dx,0),Offset(focus.dx,size.height),Paint()..color=color.withAlpha(130));
    canvas.drawCircle(focus,4,Paint()..color=color);
  }

  @override
  bool shouldRepaint(_Curve old)=>old.cursor!=cursor || old.color!=color || old.values!=values;
}
