import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle;
import 'package:flutter/material.dart';

import 'preview34_ui.dart';

/// A read-only historical report with an explicitly separate test tab.
/// The report cannot start a strategy or affect any account.
class ExecutionAuditButton extends StatelessWidget {
  const ExecutionAuditButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('execution-audit-open'),
    tooltip: previewLabel(context,'مقارنة المحركات','Engine evidence'),
    icon: const Icon(Icons.compare_arrows),
    onPressed: () {
      final bundle = DefaultAssetBundle.of(context);
      Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _ExecutionAudit(bundle),
      ));
    },
  );
}

class _ExecutionAudit extends StatefulWidget {
  const _ExecutionAudit(this.bundle);
  final AssetBundle bundle;

  @override
  State<_ExecutionAudit> createState() => _AuditState();
}

class _AuditState extends State<_ExecutionAudit> {
  late Future<Map> report = _load();

  Future<Map> _load() async {
    final data = jsonDecode(await widget.bundle.loadString(
      'assets/research/execution-audit.json', cache:false)) as Map;
    final s = data['training'] as Map;
    final c = s['comparison'] as Map;
    final family = c['family_status_counts'] as Map;
    final cases = data['synthetic'] as List;
    if (s['stage'] != 'offline_training_screen_only' ||
        c['all_configurations_match'] != true ||
        c['status_counts']['matched'] != s['screened_configurations'] ||
        family.values.fold<int>(0,(sum,r)=>sum+(r['matched'] as int)) != s['screened_configurations'] ||
        cases.length != 11 || cases.any((r)=>!r.containsKey('difference') ||
          (r['difference'] != null && r['difference']['field'] != 'price'))) {
      throw const FormatException('Incomplete evidence');
    }
    return data;
  }

  String l(String ar,String en)=>previewLabel(context,ar,en);

  @override
  Widget build(BuildContext context) => DefaultTabController(length:2,child:Scaffold(
    appBar: AppBar(
      leading: const BackButton(key:Key('audit-close')),
      title: Text(l('مقارنة المحركات','Engine evidence')),
      bottom: TabBar(tabs:[
        Tab(text:l('تدريب تاريخي','Historical training')),
        Tab(key:const Key('audit-tests'),text:l('اختبارات اصطناعية','Synthetic tests')),
      ]),
    ),
    body: SafeArea(child:FutureBuilder<Map>(future:report,builder:(context,snapshot){
      if (snapshot.hasError) {
        return Center(child:TextButton.icon(icon:const Icon(Icons.refresh),
          onPressed:()=>setState(()=>report=_load()),
          label:Text(l('تعذر فتح الدليل · إعادة المحاولة','Evidence unavailable · Retry'))));
      }
      if (!snapshot.hasData) return const Center(child:CircularProgressIndicator());
      final data = snapshot.data!;
      final s = data['training'];
      final c = s['comparison'];
      final family = c['family_status_counts'] as Map;
      final cases = data['synthetic'] as List;
      final differences = cases.where((r)=>r['difference']!=null).toList();
      final style = Theme.of(context).textTheme;
      final names = {
        'sma_cross':l('تقاطع المتوسطات','SMA cross'),
        'time_series_momentum':l('الزخم الزمني','Time series momentum'),
        'donchian_breakout':l('اختراق دونشيان','Donchian breakout'),
        'mean_reversion':l('العودة للمتوسط','Mean reversion'),
        'atr_range_expansion':l('اتساع المدى','ATR range expansion'),
      };
      return TabBarView(children:[
        ListView(padding:const EdgeInsets.all(16),children:[
          Text('BINANCE · BTCUSDT · Spot · 1h',style:style.titleMedium),
          Text('${s["train_start"].substring(0,16)} - ${s["train_end_exclusive"].substring(0,16)} UTC',
            textDirection:TextDirection.ltr),
          Text(l('حد النهاية مستبعد · تدريب فقط','Exclusive end · training only')),
          const SizedBox(height:16),
          Text('${c["status_counts"]["matched"]} / ${s["screened_configurations"]}',
            key:const Key('family-count'),style:style.headlineMedium),
          Text('VectorBT ${s["vectorbt_version"]} × TradeLab · ${s["train_bars"]} ${l("شمعة","bars")}'),
          Text(l('تطابق الحسابات لا يقيس الربحية. لا توجد نتائج تحقق هنا.',
            'Agreement measures calculations only. No validation or profitability claim.')),
          const Divider(height:26),
          for(final key in family.keys)
            ListTile(dense:true,contentPadding:EdgeInsets.zero,
              title:Text(names[key] ?? key.toString()),
              trailing:Text('${family[key]["matched"]}',style:style.titleMedium)),
          const Divider(),
          Text('${l("أحداث الأوامر","Order events")} · ${c["matched_order_events"]}'),
          Text('${l("قيم الرصيد","Equity observations")} · ${c["matched_equity_observations"]}'),
          Text(l('افتتاح الشمعة التالية · حجم 10% · رسوم وانزلاق 0.15% لكل جانب',
              'Next open · 10% allocation · fees and slippage 0.15% per side')),
          ExpansionTile(title:Text(l('بصمة أرشيف البيانات','Archive SHA-256')),
            children:[SelectableText(s['archive_sha256'],textDirection:TextDirection.ltr)]),
        ]),
        ListView(padding:const EdgeInsets.all(16),children:[
          Text('Pine Broker × NautilusTrader ${data["nautilus"]}',style:style.titleMedium),
          Text(l('اختبارات اصطناعية فقط · ETHUSDT · فارق صفري · سعر واحد لكل حدث',
              'Synthetic ETHUSDT only · zero spread · one price per event')),
          Text('${l("اختلافات","Differences")} · \u2066${differences.length} / ${cases.length}\u2069',
            style:style.titleLarge,key:const Key('difference-count')),
          Text(l('في فجوات الاختبار نفّذ Pine بالسعر المتاح الأفضل، وسجّل Nautilus سعر الحد. الرصيد معاد بناؤه من التنفيذ.',
            'On these gaps Pine filled at the improved price and Nautilus recorded the limit. Equity was reconstructed from fills.')),
          for(final r in [...differences,...cases.where((r)=>r['difference']==null)])
            ListTile(contentPadding:EdgeInsets.zero,
              title:Text('${r["kind"]} · ${r["qty"]} ETH · ${r["ticks"]} tick',textDirection:TextDirection.ltr),
              leading:Icon(r['difference']==null ? Icons.check_circle_outline : Icons.compare_arrows),
              subtitle:r['difference']==null ? Text(l('تطابق ضمن النطاق','Matched in scope')) :
                Text('#${r["difference"]["bar"]} · Pine ${r["difference"]["left"]} / Nautilus ${r["difference"]["right"]}',
                  textDirection:TextDirection.ltr)),
        ]),
      ]);
    })),
  ));
}
