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
    return RepaintBoundary(key:const Key('chart-data-evidence-root'),
      child:Scaffold(appBar:AppBar(title:const Text('نافذة البيانات'),actions:[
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
        if(d.priceKind=='Heikin-Ashi')
          const Text('Heikin-Ashi: القيم المعروضة محسوبة وليست أسعار تنفيذ السوق.'),
        if(d.hasSourcePrices)
          const Text('Source OHLC: أسعار الشموع الأصلية من المصدر، معروضة منفصلة عن القيم المحسوبة.'),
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
        const SizedBox(height:12),
        OutlinedButton.icon(key:const Key('chart-data-focus'),
          onPressed:()=>Navigator.pop(context,_index),
          icon:const Icon(Icons.center_focus_strong),label:const Text('عرض الشمعة على الشارت')),
        OutlinedButton.icon(key:const Key('chart-data-range'),
          onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
            builder:(_)=>ChartDataRangePage(data:d,selected:_index))),
          icon:const Icon(Icons.dataset_outlined),label:const Text('إحصاءات النطاق ونسخ CSV')),
      ]))));
  }
}

class ChartDataRangePage extends StatefulWidget{
  const ChartDataRangePage({required this.data,required this.selected,super.key});
  final ChartDataWindow data;
  final int selected;
  @override
  State<ChartDataRangePage> createState()=>_ChartDataRangePageState();
}
class _ChartDataRangePageState extends State<ChartDataRangePage>{
  late int _start=(widget.selected-99).clamp(0,widget.data.count-1).toInt();
  late int _end=widget.selected;
  bool _copying=false;
  bool _sourceStats=false;
  Future<void> _copy()async{
    setState(()=>_copying=true);
    try{
      await Clipboard.setData(ClipboardData(text:widget.data.csv(_start,_end)));
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('تم نسخ النطاق بصيغة CSV')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('تعذر نسخ النطاق')));
    }finally{
      if(mounted)setState(()=>_copying=false);
    }
  }
  @override
  Widget build(BuildContext context){
    final d=widget.data;
    if(d.count==0)return Scaffold(appBar:AppBar(title:const Text('إحصاءات النطاق')),
      body:const Center(child:Text('لا توجد بيانات')));
    final stats=d.statistics(_start,_end,source:_sourceStats);
    final allowed=stats.count<=ChartDataWindow.maxExportRows;
    return RepaintBoundary(key:const Key('chart-range-evidence-root'),
      child:Scaffold(appBar:AppBar(title:const Text('إحصاءات النطاق')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        Text('${d.symbol} · ${d.timeframe} · ${d.priceKind}',textDirection:TextDirection.ltr,
          style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:16),
        Text('من الشمعة ${_start+1} إلى ${_end+1}',key:const Key('chart-range-count')),
        Text(d.timestampAt(_start)??'—',textDirection:TextDirection.ltr),
        Text(d.timestampAt(_end)??'—',textDirection:TextDirection.ltr),
        if(d.count>1)RangeSlider(key:const Key('chart-range-slider'),
          min:0,max:(d.count-1).toDouble(),
          values:RangeValues(_start.toDouble(),_end.toDouble()),
          onChanged:(v)=>setState((){_start=v.start.round();_end=v.end.round();})),
        Wrap(spacing:8,children:[
          for(final count in [10,100,500])ActionChip(label:Text('آخر $count'),
            onPressed:()=>setState((){_end=d.count-1;_start=(d.count-count).clamp(0,_end).toInt();})),
          ActionChip(label:const Text('الكل'),onPressed:()=>setState((){_start=0;_end=d.count-1;})),
        ]),
        if(d.hasSourcePrices)
          SwitchListTile(key:const Key('chart-range-source-prices'),
            title:const Text('إحصاءات الأسعار الأصلية'),
            subtitle:const Text('لا يغير هذا الخيار قيم الشارت أو المؤشرات.'),
            value:_sourceStats,onChanged:(v)=>setState(()=>_sourceStats=v)),
        const Divider(),
        for(final e in <String,double?>{
          'الافتتاح':stats.open,'الأعلى':stats.high,'الأدنى':stats.low,
          'الإغلاق':stats.close,'التغير من افتتاح النطاق (%)':stats.changePercent,
        }.entries)ListTile(dense:true,contentPadding:EdgeInsets.zero,
          title:Text(e.key),trailing:Text(ChartDataWindow.format(e.value),textDirection:TextDirection.ltr)),
        Text('${stats.count} شمعة',key:const Key('chart-range-total')),
        const SizedBox(height:12),
        Text(allowed?(d.hasSourcePrices?'CSV يتضمن OHLC المحسوب والأصلي في أعمدة مستقلة وقيم المؤشرات الظاهرة.':'CSV يتضمن توقيت UTC وOHLC وقيم المؤشرات الظاهرة. القيم الناقصة تبقى فارغة.'):
          'حدد 5000 شمعة أو أقل للنسخ. لا يتم اقتطاع البيانات تلقائيًا.'),
        FilledButton.icon(key:const Key('chart-range-copy'),
          onPressed:allowed&&!_copying?_copy:null,icon:const Icon(Icons.copy),
          label:const Text('نسخ CSV')),
      ]))));
  }
}
