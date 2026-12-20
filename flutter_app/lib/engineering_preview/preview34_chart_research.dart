import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_indicator_studies.dart';
import 'preview34_ui.dart';

/// A fixed snapshot. Never query a live service or the unrevealed replay tail.
class ChartResearch extends StatefulWidget {
  const ChartResearch({super.key, required this.symbol, required this.interval,
    required this.source, required this.step, required this.bars,
    required this.studies, required this.replay});
  final String symbol, interval, source;
  final int step;
  final List<PineChartCandle> bars;
  final List<Preview34Study> studies;
  final bool replay;

  @override
  State<ChartResearch> createState() => _ResearchState();
}

class _ResearchState extends State<ChartResearch> {
  static const storage = FlutterSecureStorage();
  late final Future<String> archive = DefaultAssetBundle.of(context).loadString('assets/research/january-risk.json');
  late final Future<String> comparison = DefaultAssetBundle.of(context).loadString('assets/research/close-control.json');
  final query = TextEditingController();
  final notes = <String>[];
  int length = 20;
  bool failed = false, busy = true;
  String get scope => 'research.v1.${widget.symbol}.${widget.interval}';
  String t(String ar, String en) => previewLabel(context, ar, en);

  @override
  void initState() {
    super.initState();
    restore();
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> restore() async {
    try {
      if (!widget.replay) {
        final raw = await storage.read(key: scope);
        if (raw != null) notes.addAll((jsonDecode(raw) as List).take(20).cast<String>());
      }
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> ask(String question, String answer, String stamp) async {
    if (busy || question.trim().isEmpty) return;
    query.clear();
    setState(() {
      busy = true;
      notes.insert(0, '$question\n$answer\n$stamp');
      if (notes.length > 20) notes.removeLast();
    });
    if (!widget.replay && !failed) {
      try {
        await storage.write(key: scope, value: jsonEncode(notes));
      } catch (_) {
        failed = true;
      }
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bars = widget.bars.skip(math.max(0, widget.bars.length-length)).toList();
    final title = AppBar(
      leading: Navigator.canPop(context)
          ? const BackButton(key: Key('research-back')) : null,
      title: Text(t('مساعد الشارت', 'Chart assistant')),
    );
    if (bars.length < 2 || bars.asMap().entries.any((entry) {
      final b = entry.value;
      final c = b.candle;
      return !b.confirmed || b.closeUtcMs-b.openUtcMs != widget.step ||
          entry.key > 0 && bars[entry.key-1].closeUtcMs != b.openUtcMs ||
          [c.open,c.high,c.low,c.close].any((v) => !v.isFinite || v <= 0) ||
          c.high < math.max(c.open,c.close) || c.low > math.min(c.open,c.close);
    })) {
      return Scaffold(appBar: title, body: Center(child: Text(t(
        'شموع غير مؤكدة أو فجوة في البيانات', 'Unconfirmed bars or invalid grid'))));
    }
    final last = bars.last.candle.close;
    final change = 100*(last/bars.first.candle.close-1);
    final returns = [for (int i=1; i<bars.length; i++)
      bars[i].candle.close/bars[i-1].candle.close-1];
    final mean = returns.reduce((a,b)=>a+b)/returns.length;
    final sigma = returns.length < 2 ? null : 100*math.sqrt(
      returns.fold<double>(0,(s,r)=>s+(r-mean)*(r-mean))/(returns.length-1));
    final volumes = bars.map((b)=>b.candle.sourceVolume);
    final volume = volumes.any((v)=>v==null || !v.isFinite || v < 0)
        ? null : volumes.fold<double>(0,(s,v)=>s+v!);
    final stamp = '${widget.symbol} · ${widget.interval} · ${bars.length} × '
        '${DateTime.fromMillisecondsSinceEpoch(bars.last.closeUtcMs,isUtc:true).toIso8601String()}\n${widget.source}';
    final trend = '${t("تغيّر الإغلاق","Close change")}  ${change.toStringAsFixed(3)}%';
    final risk = '${t("انحراف العائد لكل شمعة","Return SD per bar")}  ${sigma == null ? "—" : "${sigma.toStringAsFixed(4)}%"}';
    final flow = '${t("إجمالي الحجم","Total volume")}  ${volume?.toStringAsPrecision(6) ?? "—"}';
    final pine = [for (final study in widget.studies)
      if (study.rows.isNotEmpty && study.rows.last.bar == widget.bars.length-1)
        for (final e in study.rows.last.values.asMap().entries)
          '${study.item.panelPlots[e.key]}  ${e.value?.toStringAsPrecision(6) ?? "—"}'];
    final ideas = <String,String>{
      t('الاتجاه','Trend'): '$trend\n${t("آخر إغلاق","Last close")}  $last',
      t('الحجم','Volume'): flow,
      t('التذبذب','Volatility'): risk,
      'Pine': pine.isEmpty ? t('لا قراءات مؤكدة للوحة المؤشرات','No confirmed panel readings') : pine.join('\n'),
      t('فرضية','Hypothesis'): '$trend\n$risk\n${t("اختبر استمرار اتجاه التغير بعد شمعة مقابل عينة زمنية مستقلة بعد التكاليف.","Test one-bar continuation against an independent chronological sample after costs.")}',
    };
    void submit(String q) {
      final answers = [for (final e in ideas.entries)
        if (q.toLowerCase().contains(e.key.toLowerCase())) e.value];
      ask(q, answers.isEmpty ? t('اختر موضوعًا من الأزرار أدناه','Choose one of the topics below') : answers.join('\n'), stamp);
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(appBar: title, body: SafeArea(child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(widget.replay ? 'Replay · ${t("جلسة مؤقتة","Session only")}' :
            t('تحليل محلي  ·  إغلاقات مؤكدة','Local analysis  ·  Confirmed closes'),
            style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(stamp,textDirection: TextDirection.ltr),
        Wrap(spacing: 8,children: [for (final n in [10,20,50,100])
          if (n <= widget.bars.length) ChoiceChip(label: Text('$n'),selected: length==n,
            onSelected: (_)=>setState(()=>length=n))]),
        Card(margin: const EdgeInsets.symmetric(vertical: 12),child: Padding(
          padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$last',style: Theme.of(context).textTheme.headlineMedium),
              Text(trend,style: TextStyle(color: colors.primary)),
              const Divider(),Text(flow),Text(risk),...pine.map((s)=>Text(s)),
            ]))),
        Text(t('لقطة تاريخية محدودة. الشرطة تعني نقص البيانات.',
          'Historical snapshot. A dash indicates missing data.')),
        const SizedBox(height: 12),
        TextField(controller: query,maxLength: 120,onSubmitted: submit,
          decoration: InputDecoration(border: const OutlineInputBorder(),
            hintText: t('اسأل عن الاتجاه أو الحجم','Ask about trend or volume'),
            suffixIcon: IconButton(icon: const Icon(Icons.send_outlined),
              onPressed: busy ? null : ()=>submit(query.text)))),
        Wrap(spacing: 8,children: [for (final topic in ideas.keys)
          ActionChip(key: ValueKey('ask-$topic'),label: Text(topic),
            onPressed: busy ? null : ()=>submit(topic))]),
        if (failed) Text(t('تعذر حفظ السجل محليًا','Local history unavailable')),
        for (final note in notes) Card(child: Padding(padding: const EdgeInsets.all(12),
          child: Text(note))),
        if (!widget.replay) ExpansionTile(
          key: const Key('archived-risk'),
          title: Text(t('دراسة مستقلة · يناير 2025','Independent study · January 2025')),
          subtitle: const Text('BTCUSDT · Spot · 3m · ARCH / HMM'),
          children: [FutureBuilder<String>(
            future: archive,
            builder: (_, snapshot) {
              if (snapshot.hasError) return Text(t('تعذر فتح التقرير','Report unavailable'));
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final data = jsonDecode(snapshot.data!) as Map;
              final forecast = data['first_forecast'];
              final models = forecast['models'] as Map;
              final regime = data['regime'];
              final frames = data['confluence']['frames'] as Map;
              return Column(children: [
                Text('${data["instrument"]}\n${data["through_exclusive"]}'),
                Text('${t("تدريب","Training")} ${data["training_bars"]} · ${t("تحقق","Validation")} ${data["validation_bars"]}'),
                Text(t('تقدير أول شمعة بعد التدريب','First forecast after training')),
                for (final name in models.keys)
                  ListTile(title: Text(name), trailing: Text(models[name]['status']=='ok'
                    ? '${(100*models[name]["next_sigma"]).toStringAsFixed(4)}%'
                    : models[name]['status'])),
                for (final fit in regime['diagnostics'])
                  ListTile(title: Text('HMM · ${fit["seed"]}'),subtitle: Text('Δ ${fit["delta"]}'),
                    trailing: Text(fit['status'])),
                Text(t('عدد الشموع حسب الحالة المرشحة','Filtered state counts')),
                Text('${data["validation"]?["filtered_counts"] ?? "—"}'),
                Text(t('لم تثبت استدامة التصنيفات عبر التهيئات','Cross-seed stability unproven')),
                const Divider(),
                Text(t('توافق الفريمات · مرشح كالمان','Frame alignment · Kalman')),
                for (final frame in frames.keys)
                  ListTile(
                    title: Text('$frame · RSI ${frames[frame]["rsi"].toStringAsFixed(2)} · ${frames[frame]["trend"]}'),
                    subtitle: Text('${frames[frame]["last_close"]}'),
                    trailing: Text(frames[frame]['filtered_level'].toStringAsFixed(2))),
              ]);
            })]),
        if (!widget.replay) ExpansionTile(
          key: const Key('close-control'),
          title: Text(t('مقارنة التنفيذ','Engine comparison')),
          subtitle: const Text('BTCUSDT · Spot · 1h · 2025-01-01 UTC'),
          children: [FutureBuilder<String>(
            future: comparison,
            builder: (_, snapshot) {
              if (snapshot.hasError) return Text(t('تعذر فتح التقرير','Report unavailable'));
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final data = jsonDecode(snapshot.data!) as Map;
              return Column(children: [
                Text(t('محاكاة 48 ساعة · وحدة واحدة · رسوم 0.1% لكل جانب · دون انزلاق أو فارق',
                  '48 hours · 1 BTC · 0.1% per side · zero spread and slippage')),
                for (final r in data['results'])
                  ListTile(title: Text(r['engine']),
                    subtitle: Text(r['first_vs_pine']==null
                      ? t('توافق مع الوسيط ضمن 1e-8','Matches broker within 1e-8')
                      : '${r["first_vs_pine"]}'),
                    trailing: Text('${double.parse(r["reconstructed_net"]).toStringAsFixed(5)} USDT')),
                Text(t('الإشارات ثابتة. منحنى Nautilus معاد من التنفيذ. لم يُختبر Native أو Freqtrade هنا.',
                  'Fixed signals. Nautilus equity reconstructed. Native and Freqtrade excluded.')),
              ]);
            })]),
      ],
    )));
  }
}
