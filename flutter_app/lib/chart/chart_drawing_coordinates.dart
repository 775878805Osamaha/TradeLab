import 'package:flutter/material.dart';
import 'chart_annotations.dart';

/// Editing is staged locally and committed as one undoable change.
class ChartDrawingCoordinates extends StatefulWidget{
  const ChartDrawingCoordinates({required this.pattern,required this.revealedCount,super.key});
  final ChartPattern pattern;
  final int revealedCount;
  @override
  State<ChartDrawingCoordinates> createState()=>_ChartDrawingCoordinatesState();
}
class _ChartDrawingCoordinatesState extends State<ChartDrawingCoordinates>{
  late final anchors=[widget.pattern.start,
    if(!widget.pattern.tool.oneAnchor)widget.pattern.end,
    if(widget.pattern.offsetAnchor!=null)widget.pattern.offsetAnchor!];
  late final numbers=anchors.map((a)=>(a.index+1).toString()).toList();
  late final prices=anchors.map((a)=>a.price.toString()).toList();
  ChartPattern? get result{
    final parsed=<ChartAnchor>[];
    for(var i=0;i<anchors.length;i++){
      final number=int.tryParse(numbers[i].trim()),price=double.tryParse(prices[i].trim());
      if(number==null||price==null||!price.isFinite||price<=0||number<1||number>widget.revealedCount)return null;
      parsed.add(ChartAnchor(number-1,price));
    }
    return widget.pattern.withCoordinates(first:parsed.first,
      last:parsed.length>1?parsed[1]:parsed.first,
      third:parsed.length>2?parsed[2]:null,revealedCount:widget.revealedCount);
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('إحداثيات الرسم'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text('رقم الشمعة من 1 إلى ${widget.revealedCount} ضمن التاريخ المعروض.'),
      for(var i=0;i<anchors.length;i++)...[
        const SizedBox(height:12),
        Align(alignment:AlignmentDirectional.centerStart,child:Text('النقطة ${i+1}')),
        TextFormField(key:Key('drawing-coordinate-index-$i'),initialValue:numbers[i],
          textDirection:TextDirection.ltr,keyboardType:TextInputType.number,
          decoration:const InputDecoration(labelText:'رقم الشمعة'),
          onChanged:(v)=>setState(()=>numbers[i]=v)),
        TextFormField(key:Key('drawing-coordinate-price-$i'),initialValue:prices[i],
          textDirection:TextDirection.ltr,keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:const InputDecoration(labelText:'السعر'),
          onChanged:(v)=>setState(()=>prices[i]=v)),
      ],
      if(result==null)const Text('أدخل سعرًا صالحًا ورقم شمعة ضمن التاريخ المتاح.'),
    ])),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('drawing-coordinate-apply'),
        onPressed:result==null?null:()=>Navigator.pop(context,result),child:const Text('تطبيق')),
    ]);
}
