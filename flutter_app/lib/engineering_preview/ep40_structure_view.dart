import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import 'ep40_structure.dart';
import 'preview34_ui.dart';

/// Mounted only on the assistant's admitted raw Spot 3m snapshot. Replay and
/// the normal view have identical inputs here. No callback can navigate to
/// trading, inspect reports or change the chart's cursor.
class Ep40StructureView extends StatefulWidget {
  const Ep40StructureView({super.key, required this.bars});
  final List<PineChartCandle> bars;

  @override
  State<Ep40StructureView> createState()=>_StructureState();
}

class _StructureState extends State<Ep40StructureView> {
  bool _expanded=false;
  int? _chosen;
  String l(String ar,String en)=>previewLabel(context,ar,en);
  String _time(int t)=>DateTime.fromMillisecondsSinceEpoch(t,isUtc:true)
      .toIso8601String().substring(0,16).replaceFirst('T',' ');
  String _value(double? value)=>value?.toStringAsPrecision(8)??'—';
  String _side(int n)=>n>0?l('صاعد','Up'):n<0?l('هابط','Down'):l('محايد','Flat');

  @override
  Widget build(BuildContext context) {
    final bars=widget.bars;
    if (bars.length<3) return const SizedBox.shrink();
    final last=bars.length-1;
    final index=math.min(last,_chosen??last);
    return ExpansionTile(
      key: const Key('ep40-structure'),
      tilePadding:EdgeInsets.zero,
      title:Text(l('تحليل البنية والسيناريوهات','Structure and scenarios')),
      subtitle:Text(l('إغلاقات ٣ و١٥ دقيقة · دراسة محلية','3m and 15m closes · Local study')),
      onExpansionChanged:(open)=>setState(()=>_expanded=open),
      children: _expanded ? [
        if (last>2) Row(children:[
          IconButton(key:const Key('ep40-structure-back'),
            tooltip:l('الإغلاق السابق','Previous close'),
            onPressed:index<=2?null:()=>setState(()=>_chosen=index-1),
            icon:const Icon(Icons.chevron_left)),
          Expanded(child:Slider(key:const Key('ep40-structure-cursor'),min:2,
            max:last.toDouble(),value:index.toDouble(),divisions:last-2,
            onChanged:(v)=>setState(()=>_chosen=v.round()))),
          IconButton(key:const Key('ep40-structure-next'),
            tooltip:l('الإغلاق التالي','Next close'),
            onPressed:index>=last?null:()=>setState(()=>_chosen=index+1),
            icon:const Icon(Icons.chevron_right)),
        ]),
        _details(index),
        if (index!=last) TextButton(onPressed:()=>setState(()=>_chosen=null),
            child:Text(l('آخر إغلاق ظاهر','Latest visible close'))),
      ] : const [],
    );
  }

  Widget _details(int index) {
    final Ep40Structure s;
    try {
      s=Ep40Structure.at(widget.bars,index);
    } on FormatException {
      return Text(l('تعذر التحقق من إغلاقات الفترة أو أحجامها.',
        'The selected closes or volumes could not be verified.'));
    }
    final colors=Theme.of(context).colorScheme;
    final type=Theme.of(context).textTheme;
    final time=s.rows.last.closeUtcMs;
    final f=s.base, higher=s.slow;
    String when(int i)=>_time(s.rows[i].closeUtcMs);
    String band(double lo,double hi)=>lo==hi?_value(lo):'${_value(lo)} … ${_value(hi)}';
    Widget header(String text)=>Padding(padding:const EdgeInsets.only(top:12,bottom:4),
        child:Text(text,style:type.titleSmall?.copyWith(color:colors.primary)));
    Widget number(String name,String value)=>Padding(padding:const EdgeInsets.symmetric(vertical:3),
        child:Wrap(alignment:WrapAlignment.spaceBetween,spacing:12,runSpacing:2,children:[
          Text(name,style:type.bodyMedium),Text(value,textDirection:TextDirection.ltr,
              style:type.bodyMedium?.copyWith(fontWeight:FontWeight.w600)),
        ]));
    final counts=<Ep40EventType,int>{};
    for (final e in s.events) {
      counts[e.kind]=(counts[e.kind]??0)+1;
    }
    String feature(Ep40EventType k)=>switch(k){
      Ep40EventType.imbalance=>l('فجوة القيمة العادلة','Fair value gap'),
      Ep40EventType.sweep=>l('سحب السيولة','Liquidity sweep'),
      Ep40EventType.block=>l('كتلة أوامر','Order block'),
      Ep40EventType.change=>l('تغيّر تسليم السعر','CISD'),
    };
    String agreement(Ep40Frame a,Ep40Frame b){
      final directions={a.trend,a.momentum,b.trend,b.momentum};
      if (directions.containsAll([-1,1])) return l('تعارض','Conflict');
      if (s.rvol==null) return l('حجم غير كافٍ','Insufficient volume');
      if (directions.length==1 && !directions.contains(0) && s.rvol!>=1.2) {
        return l('توافق مع ارتفاع الحجم','Aligned with elevated volume');
      }
      return l('قراءة مختلطة','Mixed');
    }
    return Container(
      width:double.infinity,
      padding:const EdgeInsets.all(12),
      decoration:BoxDecoration(color:colors.surfaceContainerLow,borderRadius:BorderRadius.circular(14)),
      child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('${_time(time)} UTC  ·  ${s.rows.length} × 3m',
            textDirection:TextDirection.ltr,key:const Key('ep40-structure-at'),style:type.labelLarge),
        Text(l('تعتمد النتائج على آخر ٢٠٠ شمعة ظاهرة كحد أقصى. تُستبعد الشمعة المفتوحة.',
          'Uses up to 200 visible closed bars. The open candle is excluded.'),style:type.bodySmall),
        header(l('بنية تشان','Chan structure')),
        if (s.pivot case final p?) ...[
          number(p.top?l('آخر قمة','Latest top'):l('آخر قاع','Latest bottom'),_value(p.price)),
          number(l('إغلاق التأكيد','Confirmation close'),when(p.known)),
        ] else Text(l('لم يتأكد انعطاف بعد','No confirmed turn yet')),
        if (s.swing case final pen?) ...[
          number(l('آخر ضربة مؤكدة','Last confirmed stroke'),
              '${_value(pen.start.price)} → ${_value(pen.end.price)}'),
          number(l('وقت تأكيد الضربة','Stroke confirmed at'),when(pen.confirmed)),
        ],
        header(l('أحداث السيولة والبنية','Liquidity and structure events')),
        Wrap(spacing:12,runSpacing:4,children:[
          for (final k in Ep40EventType.values) Text('${feature(k)}  ${counts[k]??0}',style:type.labelMedium)
        ]),
        for(final e in s.events.reversed.take(4))
          number('${feature(e.kind)} · ${_side(e.up?1:-1)}',
              '${when(e.at)}   ${band(e.low,e.high)}'),
        if (f!=null) ...[
          header(l('مقارنة الأطر','Interval comparison')),
          number('3m  EMA 14 · RSI 14','${_value(f.ema)} · ${f.rsi.toStringAsFixed(2)}'),
          if (higher!=null) ...[
            number('15m  EMA 14 · RSI 14','${_value(higher.ema)} · ${higher.rsi.toStringAsFixed(2)}'),
            number(l('آخر إغلاق ربع ساعة','Last 15m close'),_time(higher.at)),
            Text(agreement(f,higher),key:const Key('ep40-structure-agreement')),
          ] else Text(l('يلزم ٢٩ إغلاقًا كاملًا لفترة ربع الساعة.',
              'Requires 29 complete 15m bars.')),
          number(l('الحجم النسبي · ٢٠','Relative volume · 20'),_value(s.rvol)),
          number('3m  ATR 14',_value(f.atr)),
          number(l('نطاق الـ١٤ السابقة','Previous 14 bars'),band(f.low,f.high)),
          if (s.anchor case final anchor?) ...[
            number(l('ارتكاز كسر النطاق','Range breakout close'),when(anchor)),
            number('AVWAP · HLC3',_value(s.vwap)),
          ],
          header(l('سيناريوهات النطاق التاريخية','Historical range scenarios')),
          Text(l('يشترط إغلاقًا لاحقًا يتجاوز الحد. المستويات حسابية ولا تُرسل أي أمر.',
            'Requires a later close beyond the trigger. These levels cannot place orders.'),
              style:type.bodySmall),
          if (s.levels.isEmpty) Text(l('لا توجد مستويات صالحة','No valid levels')),
          for(final v in s.levels) ...[
            const Divider(),
            number(v.up?l('إغلاق أعلى من','Close above'):l('إغلاق أدنى من','Close below'),
                _value(v.trigger)),
            number(l('حد الإيقاف الافتراضي','Hypothetical stop'),_value(v.stop)),
            number(l('المستويان المرجعيان','Reference levels'),
                '${_value(v.target1)} · ${_value(v.target2)}'),
            number(l('إبطال السيناريو','Invalidation'),_value(v.invalidation)),
          ],
        ] else Text(l('تحتاج السيناريوهات إلى ٢٩ إغلاقًا متتاليًا.',
          'Scenarios need 29 consecutive closes.')),
      ]),
    );
  }
}
