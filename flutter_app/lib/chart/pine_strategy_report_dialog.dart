import 'package:flutter/material.dart';
import 'pine_broker_emulator.dart';
import 'pine_strategy_metrics.dart';

/// Modal actual closed-trade report. Never reserves chart height. A caller
/// must supply the true point unit, not infer it from a tick or currency.
class PineStrategyReportDialog extends StatelessWidget {
  const PineStrategyReportDialog({required this.trades,required this.pointSize,super.key});
  final List<PineBrokerTrade> trades;
  final double pointSize;
  @override Widget build(BuildContext context){
    final m=PineStrategyMetrics.from(trades,pointSize);
    String n(double value)=>value.isInfinite?'∞':value.toStringAsFixed(2);
    return AlertDialog(title:const Text('نتائج الاستراتيجية — محاكاة تاريخية'),
      content:SizedBox(width:440,height:400,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('صافي النقاط: ${n(m.netPoints)}'),
        Text('نسبة النجاح: ${n(m.winRate)}%'),
        Text('عامل الربح: ${m.profitFactor==null?'—':n(m.profitFactor!)}'),
        Text('أكبر تراجع للصفقات المغلقة: ${n(m.maxClosedDrawdown)} نقطة'),
        Text('الصفقات: ${trades.length} · ربح ${m.wins} · خسارة ${m.losses} · تعادل ${m.breakeven}'),
        const Divider(),
        const Text('قائمة الصفقات المغلقة'),
        Expanded(child:ListView.builder(itemCount:trades.length,itemBuilder:(context,i){
          final t=trades[i],pts=(t.exitPrice-t.entryPrice)*t.size.sign/pointSize;
          return ListTile(dense:true,title:Text('${t.entryId} · ${t.size>0?'BUY':'SELL'} · ${n(pts)} نقطة'),
            subtitle:Text('${t.entryPrice} → ${t.exitPrice} | ${t.entryBar} → ${t.exitBar}'));
        })),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إغلاق'))]);
  }
}
