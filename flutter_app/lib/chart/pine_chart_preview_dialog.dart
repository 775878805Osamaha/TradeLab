import 'package:flutter/material.dart';
import 'pine_chart_execution_session.dart';
import 'pine_display_runtime.dart';
import 'pine_runtime_core.dart';
import 'pine_strategy_report_dialog.dart';

/// User-triggered preview inside the existing indicator catalog. It never
/// activates a script, changes Replay state, or publishes real orders/alerts.
class PineChartPreviewDialog extends StatelessWidget {
  const PineChartPreviewDialog({required this.name,required this.result,this.onShowOverlay,this.reportPointSize,this.replay=true,super.key});
  final String name;
  final Future<PineChartPreviewResult> result;
  final ValueChanged<PineChartPreviewResult>? onShowOverlay;
  final double? reportPointSize;
  final bool replay;
  @override
  Widget build(BuildContext context)=>AlertDialog(
    key:const Key('pine-confirmed-preview-dialog'),
    title:Text(name,maxLines:2,overflow:TextOverflow.ellipsis),
    content:SizedBox(width:420,child:FutureBuilder<PineChartPreviewResult>(
      future:result,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done){
          return const Center(child:Padding(padding:EdgeInsets.all(16),child:CircularProgressIndicator()));
        }
        if(snapshot.hasError){
          final e=snapshot.error;
          final message=e is PineRuntimeException?e.code+': '+e.message:'تعذر تجهيز نتيجة المحاكاة.';
          return Text('لم يُشغّل السكربت على الشارت. '+message,key:const Key('pine-preview-error'));
        }
        final data=snapshot.data!;
        return SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(replay ? 'معاينة تاريخية على شموع Replay المكشوفة فقط. لا أوامر أو تنبيهات حقيقية.'
            : 'معاينة تاريخية على الشموع المغلقة عند فتح القائمة. ليست تحديثًا حيًا؛ لا أوامر أو تنبيهات حقيقية.',
            key:const Key('pine-preview-simulation-only')),
          Text('الشموع: '+data.completedBars.toString(),key:const Key('pine-preview-count')),
          for(final p in data.plots) ListTile(dense:true,contentPadding:EdgeInsets.zero,
            title:Text(p.title),trailing:Text(p.values.isEmpty||p.values.last==null?'na':p.values.last.toString())),
          for(final t in data.display.tables) _PineTablePreview(table:t),
          if(data.overlay&&onShowOverlay!=null)TextButton(onPressed:(){onShowOverlay!(data);Navigator.pop(context);},child:const Text('عرض الخطوط والعلامات المدعومة على الشارت')),
          if(data.broker!=null&&reportPointSize!=null)TextButton(onPressed:()=>showDialog<void>(context:context,builder:(_)=>PineStrategyReportDialog(trades:data.broker!.closedTrades,pointSize:reportPointSize!)),child:const Text('نتائج الاستراتيجية')),
          if(data.broker!=null&&reportPointSize==null)const Text('يلزم حجم النقطة الموثق لعرض نتائج النقاط.'),
          Text('التنبيهات التاريخية: '+data.display.events.where((e)=>e.kind=='alert').length.toString()),
          const Text('المعاينة لا تعني أن رسم الشارت أو نتائج الاستراتيجية مطابقة لـ TradingView.'),
        ]));
      })),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إغلاق'))],
  );
}
class _PineTablePreview extends StatelessWidget {
  const _PineTablePreview({required this.table});
  final PineTableSnapshot table;
  double _font(String size)=>switch(size){
    'size.tiny'=>10,'size.small'=>12,'size.large'=>16,'size.huge'=>18,_=>14,
  };
  @override
  Widget build(BuildContext context){
    final bg=table.background==null?null:Color(table.background!.argb);
    final border=table.borderColor==null?Theme.of(context).dividerColor:Color(table.borderColor!.argb);
    return Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(table.position),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Container(
        key:Key('pine-preview-table-'+table.id.toString()),color:bg,
        child:Table(
          defaultColumnWidth:const IntrinsicColumnWidth(),
          border:table.borderWidth==0?null:TableBorder.all(color:border,width:table.borderWidth.toDouble()),
          children:[for(var r=0;r<table.rows;r++)TableRow(children:[
            for(var c=0;c<table.columns;c++)
              Builder(builder:(context){
                final cell=table.cells[(c,r)];
                return Container(
                  color:cell?.background==null?null:Color(cell!.background!.argb),
                  constraints:const BoxConstraints(minWidth:36,maxWidth:240),
                  padding:const EdgeInsets.all(4),
                  child:Text(cell?.text??'',textDirection:TextDirection.ltr,
                    style:TextStyle(fontSize:_font(cell?.size??'size.normal'),
                      color:cell?.textColor==null?null:Color(cell!.textColor!.argb))),
                );
              }),
          ])],
        ),
      )),
    ]));
  }
}
