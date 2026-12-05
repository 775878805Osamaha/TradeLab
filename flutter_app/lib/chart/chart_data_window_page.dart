import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'chart_data_window.dart';

class ChartDataWindowPage extends StatefulWidget{
  const ChartDataWindowPage({required this.data,super.key});
  final ChartDataWindow data;
  @override
  State<ChartDataWindowPage> createState()=>_ChartDataWindowPageState();
}
class _ChartDataWindowPageState extends State<ChartDataWindowPage>{
  late int _index=widget.data.initial;
  void _move(int delta){
    setState(()=>_index=(_index+delta).clamp(0,widget.data.count-1).toInt());
  }
  @override
  Widget build(BuildContext context){
    final d=widget.data;
    return Scaffold(appBar:AppBar(title:const Text('نافذة البيانات'),actions:[
      IconButton(key:const Key('chart-data-copy'),tooltip:'نسخ قيم الشمعة',
        onPressed:d.count==0?null:()async{
          try{
            await Clipboard.setData(ClipboardData(text:d.copyAt(_index)));
            if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content:Text('تم نسخ بيانات الشمعة')));
          }catch(_){
            if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content:Text('تعذر النسخ')));
          }
        },icon:const Icon(Icons.copy)),
    ]),body:SafeArea(child:d.count==0?const Center(child:Text('لا توجد بيانات موثقة')):
      ListView(padding:const EdgeInsets.all(16),children:[
        Text('${d.symbol} · ${d.timeframe} · ${d.source}',
          textDirection:TextDirection.ltr,style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        Text(d.replay?'لقطة من الشموع المكشوفة عند فتح النافذة':'لقطة ثابتة من الشموع المحملة عند فتح النافذة'),
        const SizedBox(height:12),
        Text(d.timestampAt(_index)??'لا يوجد توقيت موثق',textDirection:TextDirection.ltr,
          key:const Key('chart-data-time')),
        Row(textDirection:TextDirection.ltr,children:[
          IconButton(key:const Key('chart-data-prev'),tooltip:'الشمعة السابقة',
            onPressed:_index>0?()=>_move(-1):null,icon:const Icon(Icons.chevron_left)),
          Expanded(child:Text('${_index+1} / ${d.count}',textAlign:TextAlign.center,
            key:const Key('chart-data-index'))),
          IconButton(key:const Key('chart-data-next'),tooltip:'الشمعة التالية',
            onPressed:_index+1<d.count?()=>_move(1):null,icon:const Icon(Icons.chevron_right)),
          IconButton(tooltip:'آخر شمعة متاحة',onPressed:()=>setState(()=>_index=d.count-1),
            icon:const Icon(Icons.last_page)),
        ]),
        if(d.count>1)Slider(key:const Key('chart-data-seek'),min:0,max:(d.count-1).toDouble(),
          value:_index.toDouble(),onChanged:(v)=>setState(()=>_index=v.round())),
        const Divider(),
        for(final e in d.valuesAt(_index).entries)
          Padding(padding:const EdgeInsets.symmetric(vertical:7),child:Row(children:[
            Expanded(child:Text(e.key,textDirection:TextDirection.ltr)),
            Flexible(child:SelectableText(ChartDataWindow.format(e.value),
              key:ValueKey('chart-data-${e.key}'),textDirection:TextDirection.ltr,
              style:const TextStyle(fontWeight:FontWeight.w500))),
          ])),
        const SizedBox(height:16),
        const Text('— تعني أن القيمة غير متاحة أو أن المؤشر لم يستكمل فترة التهيئة.'),
      ])));
  }
}
