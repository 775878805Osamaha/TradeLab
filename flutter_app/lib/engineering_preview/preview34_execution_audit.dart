import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle;
import 'package:flutter/material.dart';

import 'preview34_ui.dart';
import 'preview34_model_evidence.dart';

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

  Future<Map> _load() => readExecutionAudit(widget.bundle);

  void _inspect(Map row) {
    final trace = row['trace'] as Map;
    final prices = trace['prices'] as List;
    final diff = row['difference'];
    final stop = row['kind'] == 'stop_limit';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .9,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(children: [
              Expanded(child: Text('${row["kind"]} · ${row["qty"]} ETH',
                style: Theme.of(context).textTheme.titleLarge)),
              const CloseButton(key: Key('close-trace')),
            ]),
            Text(l('تجربة اصطناعية · كل حدث بسعر واحد',
                'Synthetic test · one price per event')),
            if (diff != null) ...[
              const Divider(),
              Text(stop
                ? l('تفعّل أمر الشراء عند تجاوز 105. بقي الحد 104 معلّقًا حتى الهبوط من 106 إلى 103.',
                    'Both triggered above 105. The 104 buy limit rested until the drop from 106 to 103.')
                : l('انتظر أمر الشراء المحدد عند 95 حتى هبط السعر من 99 إلى 93.',
                    'The 95 buy limit rested through the gap from 99 to 93.')),
              Text(l('سجّل Pine السعر الأفضل المتاح وسجّل Nautilus الحد. توقيت التنفيذ متطابق. لا يختبر هذا ترتيب الأسعار داخل الشمعة.',
                  'Pine improved the fill to the available price. Nautilus used the limit at the same event. Intrabar ordering is untested.')),
            ],
            const SizedBox(height: 12),
            for (final i in List<int>.generate(prices.length, (i) => i))
              Container(
                key: ValueKey('event-$i'),
                padding: const EdgeInsets.all(10),
                color: diff?['bar'] == i
                  ? Theme.of(context).colorScheme.secondaryContainer
                  : Colors.transparent,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('#$i   ${prices[i]} USDT', textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleSmall),
                  if (trace['activated'].contains(i))
                    Text(l('تفعيل Pine', 'Pine triggered')),
                  for (final event in trace['events'])
                    if (event[1] == i) Text('Nautilus · ${event[0]}'),
                  for (final engine in ['pine', 'nautilus'])
                    for (final f in trace[engine]['fills'])
                      if (f[0] == i)
                        Text('$engine · ${f[1]} ${f[2]} @ ${f[3]} · ${l("رسوم","fee")} ${f[4]}',
                          textDirection: TextDirection.ltr),
                ]),
              ),
            const Divider(),
            Text(l('النقد النهائي والرصيد المعاد بناؤه حسب الحدث',
                'Final cash and reconstructed equity by event')),
            for (final engine in ['pine','nautilus'])
              SelectableText('$engine · ${trace[engine]["cash"]} USDT',
                textDirection: TextDirection.ltr),
            const SizedBox(height: 8),
            Directionality(textDirection: TextDirection.ltr, child: Table(
              key: const Key('trace-equity'),
              columnWidths: const {0: FixedColumnWidth(32)},
              children: [
                const TableRow(children: [Text('#'), Text('Pine'), Text('Nautilus')]),
                for (var i = 0; i < prices.length; i++)
                  TableRow(
                    decoration: BoxDecoration(color: diff?['bar'] == i
                        ? Theme.of(context).colorScheme.secondaryContainer
                        : Colors.transparent),
                    children: [
                      Text('$i'),
                      for (final name in ['pine','nautilus'])
                        Text(trace[name]['equity'][i].toString()),
                    ],
                  ),
              ],
            )),
          ],
        ),
      ),
    );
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
          ModelEvidenceButton(source: widget.bundle),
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
          Text(l('Freqtrade مستبعد من التجربة بسبب تبعية أمنية غير مؤهلة. لا نعدّ Native محركًا مستقلًا.',
            'Freqtrade excluded due to an unqualified dependency. Native independence unproven.')),
          for(final r in [...differences,...cases.where((r)=>r['difference']==null)])
            ListTile(contentPadding:EdgeInsets.zero,
              key: ValueKey('trace-${r["kind"]}-${r["qty"]}-${r["ticks"]}'),
              onTap: () => _inspect(r),
              trailing: const Icon(Icons.chevron_right),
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

Future<Map> readExecutionAudit(AssetBundle source) async {
    final data = jsonDecode(await source.loadString(
      'assets/research/execution-audit.json', cache:false)) as Map;
    final s = data['training'] as Map;
    final c = s['comparison'] as Map;
    final family = c['family_status_counts'] as Map;
    final cases = data['synthetic'] as List;
    if (s['stage'] != 'offline_training_screen_only' ||
        c['all_configurations_match'] != true ||
        c['status_counts']['matched'] != s['screened_configurations'] ||
        family.values.fold<int>(0,(sum,r)=>sum+(r['matched'] as int)) != s['screened_configurations'] ||
        cases.length != 11 || cases.any((r)=>!r.containsKey('difference') || r['trace'] is! Map ||
          r['trace']['prices']?.length != 6 || r['trace']['events'] is! List ||
          r['trace']['activated'] is! List || ['pine','nautilus'].any((k)=>
              r['trace'][k]['equity']?.length != 6 || r['trace'][k]['fills'] is! List)  ||
          (r['difference'] != null && r['difference']['field'] != 'price'))) {
      throw const FormatException('Incomplete evidence');
    }
    final seen = <String>{};
    for (final r in cases) {
      final trace = r['trace'];
      final kind = r['kind'];
      final a = trace['pine']['fills'] as List;
      final b = trace['nautilus']['fills'] as List;
      final difference = r['difference'];
      final count = kind == 'cancel' ? 0 : 2;
      if (!seen.add('$kind/${r["qty"]}/${r["ticks"]}') ||
          a.length != count || b.length != count ||
          trace['events'].any((e) => e is! List || e.length != 2) ||
          [a,b].any((fills) => fills.any((f) => f is! List || f.length != 5)) ||
          ['pine','nautilus'].any((name) =>
              trace[name]['cash'] == null || trace[name]['equity'] is! List)) {
        throw const FormatException('Invalid execution trace');
      }
      for (var i = 0; i < count; i++) {
        final left = double.tryParse(a[i][3].toString());
        final right = double.tryParse(b[i][3].toString());
        if (a[i][0] != b[i][0] || a[i][1] != b[i][1] ||
            left == null || right == null || !left.isFinite || !right.isFinite ||
            (left != right) != (i == 0 && difference != null)) {
          throw const FormatException('Order event mismatch');
        }
      }
      if (difference != null &&
          (count == 0 || !['limit','stop_limit'].contains(kind) ||
           difference['bar'] != a.first[0] || difference['fill'] != 0 ||
           difference['left'] != a.first[3] || difference['right'] != b.first[3])) {
        throw const FormatException('Unverified gap');
      }
    }
    return data;
  }

