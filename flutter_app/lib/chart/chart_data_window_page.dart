import 'dart:ui' show FontFeature;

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
  Future<void> _jump()async{
    final selected=await showDialog<int>(context:context,builder:(_)=>
      ChartDataJumpDialog(data:widget.data));
    if(mounted&&selected!=null)setState(()=>_index=selected);
  }
  @override
  Widget build(BuildContext context){
    final d=widget.data;
    final gap=d.gapAt(_index);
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
    ]),bottomNavigationBar:d.count==0?null:SafeArea(top:false,
      child:Padding(padding:const EdgeInsets.fromLTRB(12,4,12,8),
        child:Row(children:[
          Expanded(child:OutlinedButton.icon(key:const Key('chart-data-focus'),
            onPressed:()=>Navigator.pop(context,(first:_index,last:_index)),
            icon:const Icon(Icons.center_focus_strong,size:18),label:const Text('على الشارت'))),
          const SizedBox(width:8),
          Expanded(child:OutlinedButton.icon(key:const Key('chart-data-range'),
            onPressed:()async{
              final selected=await Navigator.of(context).push(MaterialPageRoute<ChartDataSelection>(
                builder:(_)=>ChartDataRangePage(data:d,selected:_index)));
              if(context.mounted&&selected!=null)Navigator.pop(context,selected);
            },
            icon:const Icon(Icons.dataset_outlined,size:18),label:const Text('النطاق وCSV'))),
        ]))),
    body:SafeArea(child:d.count==0?const Center(child:Text('لا توجد بيانات موثقة')):
      ListView(key:const Key('chart-data-scroll'),padding:const EdgeInsets.all(16),children:[
        Text('${d.symbol} · ${d.timeframe} · ${d.source}',
          textDirection:TextDirection.ltr,style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        Text(d.replay?'لقطة من الشموع المكشوفة عند فتح النافذة':'لقطة ثابتة من الشموع المحملة عند فتح النافذة'),
        if(d.isProvisional(_index))
          const Text('شمعة قيد التكوين؛ قيمها ليست إغلاقًا نهائيًا.',
            key: Key('chart-data-provisional')),
        if(d.priceKind=='Heikin-Ashi')
          const Text('Heikin-Ashi: القيم المعروضة محسوبة وليست أسعار تنفيذ السوق.'),
        if(d.hasSourcePrices)
          const Text('Source OHLC: أسعار الشموع الأصلية من المصدر، معروضة منفصلة عن القيم المحسوبة.'),
        const SizedBox(height:12),
        _ChartDataTimestamp(d.timestampAt(_index),
          key:const Key('chart-data-time'), missing:'لا يوجد توقيت موثق'),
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
        Wrap(spacing:8,runSpacing:4,children:[
          OutlinedButton.icon(key:const Key('chart-data-jump'),onPressed:_jump,
            icon:const Icon(Icons.search),label:const Text('انتقال دقيق')),
          OutlinedButton.icon(key:const Key('chart-data-compare'),
            onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
              builder:(_)=>ChartDataComparePage(data:d,initial:_index))),
            icon:const Icon(Icons.compare_arrows),label:const Text('مقارنة شمعتين')),
        ]),
        const Divider(),
        for(final e in d.valuesAt(_index).entries)
          if(e.key!=d.volumeColumn||e.value!=null)
            _ChartDataValueRow(
              name: e.key,
              exactValue: ChartDataWindow.format(e.value),
            ),
        if(gap!=null&&(gap.priceGap!=0||(gap.nominalIntervals??0)>1))...[
          const Divider(),
          Text('فحص اتصال الشموع',key:const Key('chart-data-gap-evidence'),
            style:Theme.of(context).textTheme.titleSmall),
          for(final item in <(String,String)>[
            ('إغلاق الشمعة السابقة',ChartDataWindow.format(gap.previousClose)),
            ('افتتاح الشمعة الحالية',ChartDataWindow.format(gap.currentOpen)),
            ('فرق الافتتاح عن الإغلاق',ChartDataWindow.format(gap.priceGap)),
            if(d.timestampAt(_index - 1)!=null)
              ('توقيت الشمعة السابقة UTC',d.timestampAt(_index - 1)!),
            if(gap.elapsedMs!=null)('الفاصل الزمني بالثواني',(gap.elapsedMs!/1000).toString()),
            if(gap.nominalIntervals!=null)('عدد الفترات الزمنية الاسمية',gap.nominalIntervals.toString()),
          ]) _ChartDataValueRow(name: item.$1, exactValue: item.$2,
            labelDirection: TextDirection.rtl),
          const Text('هذه مقارنة بين شمعتين من البيانات المحمّلة، ولا تثبت وحدها فقدان شموع أو إغلاق السوق.'),
        ],
        const SizedBox(height:16),
        const Text('— تعني أن القيمة غير متاحة أو أن المؤشر لم يستكمل فترة التهيئة.'),
        const SizedBox(height:12),
      ]))));
  }
}

// Only presentation changes: navigation/Clipboard/CSV still use the exact
// canonical UTC timestamp. If an ISO timestamp does not fit, break only at
// the date/time boundary. Even then the full timestamp remains accessible.
class _ChartDataTimestamp extends StatelessWidget {
  const _ChartDataTimestamp(this.utc, {this.missing = '—', super.key});

  final String? utc;
  final String missing;

  @override
  Widget build(BuildContext context) {
    final stamp = utc;
    if (stamp == null) return Text(missing);
    return LayoutBuilder(builder: (context, constraints) {
      final style = DefaultTextStyle.of(context).style.merge(
        const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      );
      double measure(String value) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final split = stamp.indexOf('T');
      final fits = measure(stamp) <= constraints.maxWidth;
      final parts = !fits && split > 0
          ? [stamp.substring(0, split), stamp.substring(split + 1)]
          : [stamp];
      Widget line(String part) => Text(
        part,
        textDirection: TextDirection.ltr,
        style: style,
        maxLines: 1,
        softWrap: false,
      );
      final content = parts.length == 1
          ? line(parts.single)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              textDirection: TextDirection.ltr,
              children: [for (final part in parts) line(part)],
            );
      return Semantics(
        label: stamp,
        container: true,
        textDirection: TextDirection.ltr,
        excludeSemantics: true,
        child: Align(
          alignment: Alignment.centerLeft,
          child: parts.any((part) => measure(part) > constraints.maxWidth)
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: content,
                )
              : content,
        ),
      );
    });
  }
}

// Keep the numeric lexeme exact (including sign/exponent), independent of
// surrounding UI direction. An unusually long value remains swipeable rather
// than truncated or broken mid-number. Clipboard/CSV still use the model.
class _ChartDataValueRow extends StatelessWidget {
  const _ChartDataValueRow({required this.name, required this.exactValue,
    this.labelDirection});

  final String name;
  final String exactValue;
  final TextDirection? labelDirection;

  @override
  Widget build(BuildContext context) {
    final translated = switch (name) {
      'Base asset volume' => 'حجم التداول بالعملة الأساسية',
      'Broker tick count' => 'عدد تحديثات السعر لدى الوسيط',
      _ => name,
    };
    final label = Text(translated,
      textDirection: labelDirection ??
          (translated == name ? TextDirection.ltr : TextDirection.rtl));
    final value = _ExactChartNumber(
      exactValue,
      valueKey: ValueKey('chart-data-$name'),
      scrollKey: ValueKey('chart-data-value-scroll-$name'),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: LayoutBuilder(builder: (context, constraints) {
        return _compactChartValues(context, constraints)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [label, const SizedBox(height: 3), value],
              )
            : Row(children: [
                Expanded(child: label),
                const SizedBox(width: 12),
                Expanded(child: value),
              ]);
      }),
    );
  }
}

bool _compactChartValues(BuildContext context, BoxConstraints constraints) =>
    constraints.maxWidth < 340 *
        (MediaQuery.textScalerOf(context).scale(14) / 14);

class _ExactChartNumber extends StatelessWidget {
  const _ExactChartNumber(this.value, {this.valueKey, this.scrollKey});

  final String value;
  final Key? valueKey;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: SingleChildScrollView(
      key: scrollKey,
      scrollDirection: Axis.horizontal,
      primary: false,
      child: SelectableText(value,
        key: valueKey,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()])),
    ),
  );
}

class ChartDataRangePage extends StatefulWidget{
  const ChartDataRangePage({required this.data,required this.selected,super.key});
  final ChartDataWindow data;
  final int selected;
  @override
  State<ChartDataRangePage> createState()=>_ChartDataRangePageState();
}
class _ChartDataRangePageState extends State<ChartDataRangePage>{
  late int _end=widget.selected.clamp(0,widget.data.count>0?widget.data.count-1:0).toInt();
  late int _start=(_end-99).clamp(0,_end).toInt();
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
    final provisional = d.isProvisional(_end);
    final allowed = d.canExportRange(_start,_end);
    return RepaintBoundary(key:const Key('chart-range-evidence-root'),
      child:Scaffold(appBar:AppBar(title:const Text('إحصاءات النطاق')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        Text('${d.symbol} · ${d.timeframe} · ${d.priceKind}',textDirection:TextDirection.ltr,
          style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:16),
        Text('من الشمعة ${_start+1} إلى ${_end+1}',key:const Key('chart-range-count')),
        _ChartDataTimestamp(d.timestampAt(_start),
          key:const Key('chart-range-start-time')),
        _ChartDataTimestamp(d.timestampAt(_end),
          key:const Key('chart-range-end-time')),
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
        }.entries)_ChartDataValueRow(name: e.key,
          exactValue: ChartDataWindow.format(e.value),
          labelDirection: TextDirection.rtl),
        Text('${stats.count} شمعة',key:const Key('chart-range-total')),
        const SizedBox(height:12),
        if(provisional)...[
          const Text('النطاق يشمل شمعة قيد التكوين. تصدير CSV متاح للشموع المغلقة فقط.',
            key: Key('chart-range-provisional')),
          if(d.closedCount>0)
            TextButton(key: const Key('chart-range-closed-only'),
              onPressed: ()=>setState(() {
                _end=d.closedCount-1;
                if(_start>_end)_start=_end;
              }),
              child: const Text('اختيار الشموع المغلقة')),
        ] else Text(allowed?(d.hasSourcePrices?'CSV يتضمن OHLC المحسوب والأصلي في أعمدة مستقلة وقيم المؤشرات الظاهرة.':'CSV يتضمن توقيت UTC وOHLC وقيم المؤشرات الظاهرة. القيم الناقصة تبقى فارغة.'):
          'حدد 5000 شمعة أو أقل للنسخ. لا يتم اقتطاع البيانات تلقائيًا.'),
        OutlinedButton.icon(key:const Key('chart-range-focus'),
          onPressed:()=>Navigator.pop(context,(first:_start,last:_end)),
          icon:const Icon(Icons.fit_screen_outlined),
          label:const Text('عرض النطاق على الشارت')),
        FilledButton.icon(key:const Key('chart-range-copy'),
          onPressed:allowed&&!_copying?_copy:null,icon:const Icon(Icons.copy),
          label:const Text('نسخ CSV')),
      ]))));
  }
}

class ChartDataJumpDialog extends StatefulWidget {
  const ChartDataJumpDialog({required this.data,super.key});
  final ChartDataWindow data;
  @override
  State<ChartDataJumpDialog> createState()=>_ChartDataJumpDialogState();
}
class _ChartDataJumpDialogState extends State<ChartDataJumpDialog>{
  bool _utc=false;
  String _input='';
  @override
  Widget build(BuildContext context){
    final d=widget.data;
    final index=d.indexFromNumber(_input);
    final matches=_utc?d.indicesAtUtc(_input):<int>[if(index!=null)index];
    return AlertDialog(title:const Text('انتقال دقيق'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('البحث بتوقيت UTC'),
          value:_utc,onChanged:(v)=>setState(()=>_utc=v)),
        TextField(key:const Key('chart-data-jump-input'),
          keyboardType:_utc?TextInputType.text:TextInputType.number,
          textDirection:TextDirection.ltr,onChanged:(v)=>setState(()=>_input=v),
          decoration:InputDecoration(labelText:_utc?'2024-01-01T12:00:00Z':'رقم الشمعة من 1 إلى ${d.count}')),
        if(matches.isEmpty&&_input.isNotEmpty)
          const Text('لا توجد شمعة مطابقة ضمن البيانات المتاحة'),
        if(matches.length>1)...[
          const Text('توجد عدة شموع بالتوقيت نفسه. اختر رقم الشمعة:'),
          for(final i in matches)ListTile(title:Text('${i+1}'),
            onTap:()=>Navigator.pop(context,i)),
        ],
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
        FilledButton(key:const Key('chart-data-jump-apply'),
          onPressed:matches.length==1?()=>Navigator.pop(context,matches.single):null,
          child:const Text('انتقال'))]);
  }
}

class ChartDataComparePage extends StatefulWidget{
  const ChartDataComparePage({required this.data,required this.initial,super.key});
  final ChartDataWindow data;
  final int initial;
  @override
  State<ChartDataComparePage> createState()=>_ChartDataComparePageState();
}
class _ChartDataComparePageState extends State<ChartDataComparePage>{
  late int _second=widget.initial.clamp(0,widget.data.count>0?widget.data.count-1:0).toInt();
  late int _first=(_second-1).clamp(0,_second).toInt();
  Widget _selector(String title,int index,ValueChanged<int> update)=>Row(children:[
    Expanded(child:Text('$title: ${index+1}')),
    IconButton(tooltip:'السابق',onPressed:index==0?null:()=>update(index-1),
      icon:const Icon(Icons.chevron_left)),
    IconButton(tooltip:'التالي',onPressed:index+1>=widget.data.count?null:()=>update(index+1),
      icon:const Icon(Icons.chevron_right)),
    IconButton(tooltip:'اختيار شمعة',onPressed:()async{
      final n=await showDialog<int>(context:context,builder:(_)=>ChartDataJumpDialog(data:widget.data));
      if(mounted&&n!=null)update(n);
    },icon:const Icon(Icons.search)),
  ]);
  @override
  Widget build(BuildContext context){
    final d=widget.data;
    if(d.count==0)return Scaffold(appBar:AppBar(title:const Text('مقارنة شمعتين')),
      body:const Center(child:Text('لا توجد بيانات')));
    return Scaffold(appBar:AppBar(title:const Text('مقارنة شمعتين')),
      body:SafeArea(child:Column(children:[
        Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Column(children:[
          _selector('A',_first,(i)=>setState(()=>_first=i)),
          _ChartDataTimestamp(d.timestampAt(_first),
            key:const Key('chart-compare-a-time')),
          _selector('B',_second,(i)=>setState(()=>_second=i)),
          _ChartDataTimestamp(d.timestampAt(_second),
            key:const Key('chart-compare-b-time')),
          Text('الفرق B − A · ${d.priceKind}'),
          if(d.isProvisional(_first)||d.isProvisional(_second))
            const Text('المقارنة تشمل شمعة قيد التكوين.'),
        ])),
        const Divider(),
        Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[
          for(final e in d.compare(_first,_second).entries)
            Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(
              crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Text(e.key,textDirection:TextDirection.ltr,style:const TextStyle(fontWeight:FontWeight.w600)),
                const SizedBox(height:6),
                LayoutBuilder(builder: (context, constraints) {
                  final cells = <Widget>[
                    for (final item in
                        [('A',e.value.first),('B',e.value.second),('Δ',e.value.delta)])
                      Padding(padding: const EdgeInsets.all(4), child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(item.$1, textDirection: TextDirection.ltr),
                          _ExactChartNumber(ChartDataWindow.format(item.$2),
                            valueKey: ValueKey('chart-compare-${e.key}-${item.$1}')),
                        ],
                      )),
                  ];
                  return _compactChartValues(context, constraints)
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cells)
                      : Row(textDirection: TextDirection.ltr, crossAxisAlignment: CrossAxisAlignment.start,
                          children: [for (final cell in cells) Expanded(child: cell)]);
                }),
              ]))),
        ])),
      ])));
  }
}
