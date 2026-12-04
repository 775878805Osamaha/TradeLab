import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../chart/reference_parity_lab.dart';

class ReferenceLabScreen extends StatefulWidget {
  const ReferenceLabScreen({super.key});
  @override State<ReferenceLabScreen> createState()=>_ReferenceLabScreenState();
}
class _ReferenceLabScreenState extends State<ReferenceLabScreen>{
  int _cutoff=labCount,_windowEnd=0;
  bool _running=false,_experimental=false;
  String? _error;
  LabResult? _result;
  Future<void> _run() async{
    if(_running)return;
    setState((){_running=true;_result=null;_error=null;});
    try{
      final files=await Future.wait([labV2,labSecurity,labSignals,labSource].map(rootBundle.loadString));
      final result=await compute(runReferenceLab,LabInput(files[0],files[1],files[2],files[3],_cutoff,_experimental));
      if(mounted)setState((){_result=result;_windowEnd=result.completed;});
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_running=false);}
  }
  String _date(int t)=>DateTime.fromMillisecondsSinceEpoch(t,isUtc:true).toIso8601String().substring(0,16).replaceFirst('T',' ');
  String _dir(num? n)=>n==1?'BUY':n==-1?'SELL':n==0?'—':'غير صالح';
  @override Widget build(BuildContext context){
    final result=_result;
    final theme=Theme.of(context);
    return ListView(padding:const EdgeInsets.all(14),children:[
      Text('مختبر المطابقة التاريخية',style:theme.textTheme.headlineSmall),
      const Text('TVC:GOLD · 60m · بيانات TradingView محفوظة محليًا'),
      const SizedBox(height:8),
      const Card(child:Padding(padding:EdgeInsets.all(12),child:Text(
        'وضع اختبار مستقل دون أوامر حقيقية. بيانات 2026 فقط. الإعدادات المالية تجريبية: رأس المال 10000، الكمية 1، قيمة النقطة 1. نتائج الصفقات ليست معتمدة من TradingView.'))),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('تجربة عبور السعر الكسري'),
        subtitle:const Text('اختياري، يستند إلى TLBROKER1؛ لم تُحسم مطابقته لصفقات AHV10. الإيقاف هو الاختبار الصارم.'),
        value:_experimental,onChanged:_running?null:(v)=>setState((){_experimental=v;_result=null;_error=null;})),
      Text('Replay — عدد الشموع المكشوفة: '+_cutoff.toString()),
      Slider(min:1,max:labCount.toDouble(),divisions:labCount-1,value:_cutoff.toDouble(),
        onChanged:_running?null:(v)=>setState((){_cutoff=v.round();_result=null;_error=null;})),
      Wrap(spacing:8,runSpacing:4,children:[31,32,100,1000,labCount].map((n)=>OutlinedButton(
        onPressed:_running?null:()=>setState((){_cutoff=n;_result=null;_error=null;}),
        child:Text(n==labCount?'كل التاريخ':n.toString()))).toList()),
      FilledButton.icon(onPressed:_running?null:_run,icon:const Icon(Icons.play_arrow),
        label:Text(_running?'تنفيذ المحرك…':'تشغيل AHV10 على الشموع المحددة')),
      if(_running)const LinearProgressIndicator(),
      if(_error!=null)SelectableText(_error!,style:TextStyle(color:theme.colorScheme.error)),
      if(result!=null)...[
        const SizedBox(height:12),
        Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(result.blocker==null?'اكتمل التنفيذ التجريبي':'توقف المحرك — لم ينجح القبول',
            style:theme.textTheme.titleMedium),
          Text('شموع مكتملة: '+result.completed.toString()+' / '+_cutoff.toString()),
          Text('الإشارات المرجعية المطابقة في الجزء المنفذ: '+result.matched.toString()+' / '+result.expected.toString()),
          Text('اختلافات حضور الإشارة/القيم: '+result.differences.length.toString()),
          Text('أوامر المحرك: '+result.steps.toString()),
          const Text('تم استثناء إشارة التهيئة 2 يناير 04:00 UTC فقط. لا مقارنة بعد آخر إشارة مرجعية. لا مقارنة لعداد الصفقات.'),
          if(result.blocker!=null)SelectableText(result.blocker!,style:TextStyle(color:theme.colorScheme.error)),
          if(result.blocker==null)Text('صفقات محاكاة غير معتمدة: '+result.trades.length.toString()),
        ]))),
        if(result.completed>0)...[
          Text('شموع وإشارات المحرك',style:theme.textTheme.titleMedium),
          SizedBox(height:260,child:CustomPaint(painter:_ReferencePainter(result,_windowEnd,theme.colorScheme.onSurface),size:Size.infinite)),
          Text(_date(result.bars[_windowEnd-1].timestampMs!)+' UTC',textDirection:TextDirection.ltr),
          Slider(min:1,max:math.max(2,result.completed).toDouble(),value:_windowEnd.toDouble(),
            onChanged:(v)=>setState(()=>_windowEnd=v.round().clamp(1,result.completed).toInt())),
        ],
        Text('أول الاختلافات (UTC)',style:theme.textTheme.titleMedium),
        if(result.differences.isEmpty)const Text('لا اختلافات مرصودة في الجزء المقارن؛ لا يعني ذلك اكتمال المطابقة.'),
        for(final d in result.differences.take(30))
          ListTile(dense:true,title:Text(_date(d.time)),subtitle:Text('المرجع: '+_dir(d.expected)+' | المحرك: '+_dir(d.actual)+
            '\nفرق الستوب: '+(d.stopError?.toStringAsPrecision(6)??'—')+' | الهدف: '+(d.targetError?.toStringAsPrecision(6)??'—'))),
        if(result.blocker==null)...[
          Text('آخر 30 صفقة محاكاة (غير معتمدة)',style:theme.textTheme.titleMedium),
          for(final t in result.trades.reversed.take(30))
            ListTile(dense:true,title:Text(t.entryId+' → '+t.exitId),subtitle:Text(
              _date(result.bars[t.entryBar].timestampMs!)+' → '+_date(result.bars[t.exitBar].timestampMs!)+
              '\n'+t.entryPrice.toStringAsFixed(3)+' → '+t.exitPrice.toStringAsFixed(3)),
              trailing:Text(t.profit.toStringAsFixed(2))),
        ],
        OutlinedButton.icon(onPressed:() async{
          final report=StringBuffer('TradeLab offline AHV10; experimental='+result.experimental.toString()+'\n');
          report.writeln('completed='+result.completed.toString()+' expected='+result.expected.toString()+' matched='+result.matched.toString());
          report.writeln('blocker='+ (result.blocker??'none'));
          for(final d in result.differences){report.writeln([d.time,d.expected,d.actual,d.stopError,d.targetError].join(','));}
          await Clipboard.setData(ClipboardData(text:report.toString()));
          if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('نُسخ التقرير التشخيصي')));
        },icon:const Icon(Icons.copy),label:const Text('نسخ تقرير الفروق')),
      ],
    ]);
  }
}
class _ReferencePainter extends CustomPainter{
  _ReferencePainter(this.result,this.end,this.ink);
  final LabResult result;
  final int end;
  final Color ink;
  @override void paint(Canvas canvas,Size size){
    if(end<1||end>result.bars.length||size.width<=0||size.height<=0)return;
    final start=math.max(0,end-80),bars=result.bars.sublist(start,end);
    final low=bars.map((b)=>b.low).reduce(math.min),high=bars.map((b)=>b.high).reduce(math.max);
    final span=math.max(high-low,.001);
    final dx=size.width/bars.length;
    double y(double price)=>12+(high-price)/span*(size.height-24);
    final p=Paint()..strokeWidth=1;
    for(var i=0;i<=4;i++){
      p.color=ink.withValues(alpha:.15);
      final yy=12+i*(size.height-24)/4;
      canvas.drawLine(Offset(0,yy),Offset(size.width,yy),p);
    }
    for(var j=0;j<bars.length;j++){
      final b=bars[j],x=(j+.5)*dx;
      p.color=b.close>=b.open?const Color(0xff089981):const Color(0xfff23645);
      canvas.drawLine(Offset(x,y(b.high)),Offset(x,y(b.low)),p);
      final top=math.min(y(b.open),y(b.close)),bottom=math.max(y(b.open),y(b.close));
      canvas.drawRect(Rect.fromLTRB(x-dx*.32,top,x+dx*.32,math.max(bottom,top+1)),p);
      final d=result.directions[start+j];
      if(d==1||d==-1){
        p.color=d==1?const Color(0xff089981):const Color(0xfff23645);
        final tip=d==1?y(b.low)+3:y(b.high)-3;
        final path=Path()..moveTo(x,tip)..lineTo(x-5,tip+(d==1?9:-9))..lineTo(x+5,tip+(d==1?9:-9))..close();
        canvas.drawPath(path,p);
      }
    }
  }
  @override bool shouldRepaint(covariant _ReferencePainter old)=>old.result!=result||old.end!=end||old.ink!=ink;
}
