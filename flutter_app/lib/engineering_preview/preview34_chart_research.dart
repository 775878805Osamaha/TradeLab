import '../data/secure_record_queue.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_execution_audit.dart';
import 'ep40_structure_view.dart';
import 'preview34_model_evidence.dart';
import 'preview34_indicator_studies.dart';
import 'preview34_ui.dart';
import '../paper/paper_desk_execution.dart' show PaperPortfolioSnapshot;
import 'preview34_quant_native_report_store.dart';
import 'preview34_quant_saved_runs.dart';
import 'preview34_research_series.dart';

/// Fixed chart snapshot. Optional read ports are never mounted during Replay.
class ChartResearch extends StatelessWidget {
  const ChartResearch({super.key, required this.symbol, required this.interval,
    required this.source, required this.step, required this.bars,
    required this.studies, required this.replay, this.readPortfolio, this.readRuns, this.readAgents,
    this.storage = const FlutterSecureStorage()});
  final FlutterSecureStorage storage;
  final Future<(PaperPortfolioSnapshot, bool)> Function()? readPortfolio;
  final Future<List<QuantNativeSavedRun>> Function()? readRuns;
  final Future<Widget?> Function(bool Function() current)? readAgents;
  final String symbol, interval, source;
  final int step;
  final List<PineChartCandle> bars;
  final List<Preview34Study> studies;
  final bool replay;

  @override
  Widget build(BuildContext context) {
    // Retire controllers, pending report reads and transient answers together.
    // A rewind must never reuse the previous cursor's State, even on one route.
    return _ResearchSession(this, key: ValueKey((
      symbol, interval, step, source, replay, storage,
      bars.firstOrNull?.openUtcMs, bars.length, _EvidenceWindow(bars, studies),
    )));
  }
}

// Freeze the values used by all selectable windows, including corrections
// at an unchanged timestamp. A later update cannot revive an earlier read.
class _EvidenceWindow {
  _EvidenceWindow(List<PineChartCandle> bars, List<Preview34Study> studies)
      : rows = [for (final b in bars.skip(math.max(0, bars.length - 256)))
          (b.openUtcMs, b.closeUtcMs, b.confirmed, b.candle.open, b.candle.high,
            b.candle.low, b.candle.close, b.candle.sourceVolume),
          for (final study in studies)
            if (study.rows.isNotEmpty && study.rows.last.bar == bars.length - 1)
              for (final entry in study.rows.last.values.asMap().entries)
                (study.item.id, study.currentOnly, entry.key, entry.value),
        ];
  final List<Record> rows;
  @override
  bool operator ==(Object other) => other is _EvidenceWindow && listEquals(rows, other.rows);
  @override
  int get hashCode => Object.hashAll(rows);
}

class _ResearchSession extends StatefulWidget {
  const _ResearchSession(this.snapshot, {required super.key});
  final ChartResearch snapshot;

  @override
  State<_ResearchSession> createState() => _ResearchState();
}

class _ResearchState extends State<_ResearchSession> {
  ChartResearch get snapshot => widget.snapshot;
  FlutterSecureStorage get storage => snapshot.storage;
  late final Future<Map> archive = DefaultAssetBundle.of(context).loadString('assets/research/january-risk.json').then(validateModelArchive);
  late final Future<String> comparison = DefaultAssetBundle.of(context).loadString('assets/research/close-control.json');
  final query = TextEditingController();
  final notes = <String>[];
  int length = 20;
  int _engine = 0;

  String _difference(Map row) {
    final diff = row['first_vs_pine'];
    if (diff == null) return t('توافق مع الوسيط ضمن 1e-8','Matches broker within 1e-8');
    final field = diff['field'];
    final cause = switch(field) {
      'fee' => t('الرسوم','Fees'),
      'bar' => t('توقيت التنفيذ','Execution timing'),
      'price' => t('سعر التنفيذ','Fill price'),
      'size' => t('كمية التنفيذ','Fill quantity'),
      'side' => t('جهة التنفيذ','Side'),
      'fill_count' => t('عدد التنفيذات','Fill count'),
      'cash' => t('الرصيد النقدي','Cash'),
      'reconstructed_drawdown' => t('التراجع','Drawdown'),
      _ => '$field',
    };
    return '$cause · ${t("شمعة","Bar")} ${diff["bar"] ?? "—"} · '
        '${diff["left"] ?? "—"} / ${diff["right"] ?? "—"}';
  }

  Widget _receipt(Map row) {
    String metric(String key, int digits, [double factor=1]) {
      final v = double.tryParse(row[key].toString());
      return v != null && v.isFinite ? (v*factor).toStringAsFixed(digits) : '—';
    }
    return Column(key:ValueKey('receipt-${row["engine"]}'),children:[
      Text('${row["engine"]} · ${t("سجل التنفيذ المحفوظ","Saved executions")}',
        style:Theme.of(context).textTheme.titleMedium),
      for(final f in row['fills'])
        ListTile(dense:true,
          title:Text('${f[1]=="buy" ? t("شراء","Buy") : t("بيع","Sell")} · ${f[2]} BTC × ${f[3]}'),
          subtitle:Text('${DateTime.fromMillisecondsSinceEpoch(row["start_ms"]+(f[0]+1)*3600000,isUtc:true).toIso8601String().substring(0,16).replaceFirst("T"," ")} UTC',
            textDirection:TextDirection.ltr),
          trailing:Text('${t("رسوم","Fee")}\n${double.parse(f[4].toString()).toStringAsFixed(5)}')),
      Wrap(spacing:16,runSpacing:8,children:[
        Text('${t("النقد","Cash")} · ${metric("cash",5)} USDT'),
        Text('${t("أقصى تراجع","Max drawdown")} · ${metric("reconstructed_drawdown",5,100)}%'),
        Text('Linux · ${metric("elapsed_s_including_imports",4)} s · ${metric("linux_process_peak_kib",1,1/1024)} MiB'),
      ]),
      Text(t("الزمن يشمل تحميل المكتبات، والذاكرة ذروة العملية. لا تصلح الأرقام لترتيب المحركات.",
          "Timing includes imports. Memory is process peak. These figures cannot rank the engines.")),
    ]);
  }
  String? _restoredNotes;
  bool failed = false, busy = true;
  String get scope => 'research.v1.${snapshot.symbol}.${snapshot.interval}';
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
    if (!busy) setState(() => busy = true);
    try {
      if (!snapshot.replay) {
        final key = scope;
        final store = storage;
        final raw = await SecureRecordQueue.run(key, () => store.read(key: key));
        if (!mounted) return;
        final restored = <String>[];
        if (raw != null) {
          final decoded = jsonDecode(raw);
          if (decoded is! List || decoded.length > 20 || decoded.any((entry) => entry is! String)) {
            throw const FormatException('Invalid chart history');
          }
          restored.addAll(decoded.cast<String>());
        }
        _restoredNotes = raw;
        notes..clear()..addAll(restored);
        failed = false;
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
    if (!snapshot.replay && !failed) {
      try {
        final key = scope;
        final next = jsonEncode(notes);
        await SecureRecordQueue.replace(storage, key, _restoredNotes, next,
            () => mounted && scope == key && !snapshot.replay);
        _restoredNotes = next;
      } catch (_) {
        failed = true;
      }
    }
    if (mounted) setState(() => busy = false);
  }

  bool _reading = false;

  Future<void> _agents() async {
    final read = snapshot.readAgents;
    if (read == null || snapshot.replay || _reading || busy) return;
    var live = true;
    final close = snapshot.bars.lastOrNull?.closeUtcMs;
    bool current() => live && mounted && !snapshot.replay &&
        close != null && snapshot.bars.lastOrNull?.closeUtcMs == close;
    setState(() => _reading = true);
    try {
      final report = await read(current).timeout(const Duration(seconds: 15));
      if (!current()) return;
      if (report == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t(
          'لا يوجد تقرير مكتمل يطابق الرمز والفريم ونسخة الاستراتيجية.',
          'No completed report matches this market, interval and script revision.'))));
        return;
      }
      await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => report));
    } on Object {
      if (current()) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:
        Text(t('تعذر التحقق من تقرير الوكلاء.', 'Agent report unavailable.'))));
    } finally {
      // A timed-out provider can still complete. Its lease must never revive
      // when the next report request starts on the same chart.
      live = false;
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _askGaps(String question) async {
    if (snapshot.replay || busy || _reading) return;
    setState(() => _reading = true);
    try {
      final report = await readExecutionAudit(DefaultAssetBundle.of(context));
      if (!mounted || snapshot.replay) return;
      final rows = report['synthetic'] as List;
      final diff = rows.where((r) => r['difference'] != null).toList();
      final text = [
        t('اختبار اصطناعي مستقل عن السوق المفتوح',
            'Synthetic test separate from the open market'),
        '\u2066Pine × NautilusTrader ${report["nautilus"]} · ${diff.length} / ${rows.length}\u2069',
        for (final r in diff)
          '\u2066${r["kind"]} · ${r["qty"]} ETH · #${r["difference"]["bar"]} · Pine ${r["difference"]["left"]} / Nautilus ${r["difference"]["right"]}\u2069',
        if (diff.isNotEmpty)
          t('اختلف سعر الدخول عند عبور الحد. اتفق توقيت التنفيذ. لا تكشف التجربة ترتيب الأسعار داخل شمعة.',
            'Entry prices diverged across the limit. Fill times agreed. Intrabar ordering remains unknown.'),
      ];
      await ask(question, text.join('\n'),
          'ETHUSDT · execution-audit.json · SIM · 1s');
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t('تعذّر التحقق من سجل التنفيذ','Execution evidence unavailable'))));
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  // A separate archived study can never supply a price for the open chart.
  Future<void> _askArchive(String question) async {
    if (snapshot.replay || busy || _reading) return;
    setState(()=>_reading=true);
    try {
      final data = await archive;
      if (!mounted || snapshot.replay) return;
      final models = data['first_forecast']['models'] as Map;
      final frames = data['confluence']['frames'] as Map;
      final fits = data['regime']['diagnostics'] as List;
      final List? state = data['regime']['status'] == 'ok'
          ? (data['validation']['last_posterior'] as List)
          : null;
      final response = <String>[
        t('أرشيف مستقل عن الشارت الحالي · يناير 2025','Separate historical study · January 2025'),
        t('تذبذب أول شمعة بعد التدريب','First post-training volatility'),
        for (final name in models.keys)
          if (models[name]['status']=='ok')
            '$name  ${(100*models[name]["next_sigma"]).toStringAsFixed(4)}%'
          else '$name  ${models[name]["status"]}',
        t('حالة HMM في نهاية التحقق','HMM at validation end'),
        if (state!=null)
          [for(final (i,value) in state.indexed) 'S$i ${(value*100).toStringAsFixed(2)}%'].join('  '),
        for (final fit in fits)
          if (fit['status']!='ok') 'HMM ${fit["seed"]} · ${fit["status"]}',
        t('ثبات التصنيف غير مثبت. النسب تخص الحالات فقط.',
          'State stability unproven. Percentages refer to states only.'),
        for(final key in frames.keys)
          if (frames[key]['status']=='closed' && frames[key]['provenance']==data['archive_sha256'])
            '$key · Kalman ${frames[key]["filtered_level"].toStringAsFixed(2)} · RSI ${frames[key]["rsi"].toStringAsFixed(2)}\n${frames[key]["last_close"]}',
      ];
      // Isolate numeric observations from the surrounding Arabic paragraph.
      String isolate(String line) => '\u2066$line\u2069';
      final lines = response.expand((line)=>line.split('\n')).map((line)=>
          RegExp(r'^[A-Za-z0-9]').hasMatch(line) ? isolate(line) : line);
      await ask(question,lines.join('\n'),
        isolate('${data["instrument"]} · < ${data["through_exclusive"]}') +
          '\n' + isolate('SHA-256 ${data["archive_sha256"].substring(0,12)}...'));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text(t('تعذرت قراءة الدراسة','Study unavailable'))));
    } finally {
      if (mounted) setState(()=>_reading=false);
    }
  }

  Future<void> _readEvidence({required bool portfolio}) async {
    if (snapshot.replay || _reading || busy) return;
    if (portfolio ? snapshot.readPortfolio == null : snapshot.readRuns == null) return;
    setState(() => _reading = true);
    try {
      if (portfolio) {
        final (book, halted) = await snapshot.readPortfolio!().timeout(const Duration(seconds: 12));
        if (!mounted) return;
        String amount(double? value) => value?.toStringAsFixed(2) ?? '—';
        await showPreviewPanel<void>(context,t('مخاطر المحفظة الافتراضية','Paper portfolio risk'),
          Padding(padding: const EdgeInsets.all(16),child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,children: [
              Text('SQLite · ${DateTime.fromMillisecondsSinceEpoch(book.asOfMs,isUtc:true).toIso8601String()}',
                textDirection: TextDirection.ltr),
              ListTile(leading: Icon(halted ? Icons.lock : Icons.policy_outlined),
                title: Text(halted ? t('الإيقاف الطارئ مفعّل','Emergency stop active') :
                    t('كل عملية تتطلب مراجعة المخاطر','Risk review required for each operation'))),
              for (final (label,value) in [
                (t('حقوق الحساب','Equity'),book.equity),
                (t('إجمالي التعرض','Gross exposure'),book.grossExposure),
                (t('الربح المحقق','Realized P&L'),book.realized),
                (t('المحقق اليوم','Realized today'),book.dailyRealized),
                (t('غير المحقق','Unrealized P&L'),book.unrealized),
                (t('التراجع','Drawdown'),book.drawdown),
              ]) ListTile(dense:true,title:Text(label), trailing:Text(amount(value),textDirection:TextDirection.ltr)),
              if (book.missingSymbols.isNotEmpty)
                Text('${t("أسعار غير متاحة","Missing quotes")} · ${book.missingSymbols.join(", ")}'),
              for (final pos in book.positions)
                ListTile(title:Text('${pos.symbol} × ${pos.quantity}'),
                  subtitle:Text('${pos.entry} → ${pos.mark ?? "—"}\n'
                    'SL ${pos.stop ?? "—"} · TP ${pos.target ?? "—"}\n'
                    '${t("رسوم الدخول المتبقية","Remaining entry fee")} · ${pos.remainingEntryFee ?? "—"}'),
                  isThreeLine:true,
                  trailing:Text(amount(pos.unrealized))),
            ])),fitContent:true);
      } else {
        final reports = await snapshot.readRuns!().timeout(const Duration(seconds: 12));
        if (!mounted) return;
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => Preview34QuantSavedRuns(runs:reports,current:()=> mounted && !snapshot.replay)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:
          Text(t('تعذر التحقق من المصدر. أعد فتح الشارت وحاول مجددًا.',
                 'Evidence unavailable. Reopen the chart and retry.'))));
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bars = snapshot.bars.skip(math.max(0, snapshot.bars.length-length)).toList();
    final title = AppBar(
      leading: Navigator.canPop(context)
          ? const BackButton(key: Key('research-back')) : null,
      title: Text(t('مساعد الشارت', 'Chart assistant')),
      actions: [
        if (!snapshot.replay) const ExecutionAuditButton(),
        if (!snapshot.replay && snapshot.readAgents != null)
          IconButton(key: const Key('research-agents'),
            tooltip: t('مراجعة مناظرة الوكلاء المحفوظة', 'Review saved agent debate'),
            onPressed: _reading || busy ? null : _agents,
            icon: const Icon(Icons.groups_outlined)),
        if (!snapshot.replay && snapshot.readPortfolio != null)
          IconButton(key:const Key('research-portfolio'), tooltip:t('مخاطر المحفظة','Portfolio risk'),
            onPressed:_reading || busy ? null : ()=>_readEvidence(portfolio:true),
            icon:const Icon(Icons.shield_outlined)),
        if (!snapshot.replay && snapshot.readRuns != null)
          IconButton(key:const Key('research-runs'),tooltip:t('تقارير الاستراتيجيات','Strategy reports'),
            onPressed:_reading || busy ? null : ()=>_readEvidence(portfolio:false),
            icon:const Icon(Icons.folder_open_outlined)),
      ],
    );
    if (snapshot.step <= 0 || bars.length < 2 || bars.asMap().entries.any((entry) {
      final b = entry.value;
      final c = b.candle;
      return !b.confirmed || b.closeUtcMs-b.openUtcMs != snapshot.step ||
          entry.key > 0 && bars[entry.key-1].closeUtcMs != b.openUtcMs ||
          [c.open,c.high,c.low,c.close].any((v) => !v.isFinite || v <= 0) ||
          c.high < math.max(c.open,c.close) || c.low > math.min(c.open,c.close);
    })) {
      return Scaffold(appBar: AppBar(title: Text(t('مساعد الشارت', 'Chart assistant'))),
        body: Center(child: Text(t(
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
    final stamp = '${snapshot.symbol} · ${snapshot.interval} · ${bars.length} × '
        '${DateTime.fromMillisecondsSinceEpoch(bars.last.closeUtcMs,isUtc:true).toIso8601String()}\n${snapshot.source}';
    final trend = '${t("تغيّر الإغلاق","Close change")}  ${change.toStringAsFixed(3)}%';
    final risk = '${t("انحراف العائد لكل شمعة","Return SD per bar")}  ${sigma == null ? "—" : "${sigma.toStringAsFixed(4)}%"}';
    final flow = '${t("إجمالي الحجم","Total volume")}  ${volume?.toStringAsPrecision(6) ?? "—"}';
    final pine = [for (final study in snapshot.studies)
      if (study.rows.isNotEmpty && study.rows.last.bar == snapshot.bars.length-1)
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
      if (_reading || q.trim().isEmpty) return;
      if (!snapshot.replay && RegExp('execution gap|fill gap|فجوات التنفيذ|اختلاف التنفيذ',caseSensitive:false).hasMatch(q)) {
        _askGaps(q);
        return;
      }
      if (!snapshot.replay && RegExp(r'\b(?:(?:GJR-)?GARCH|EGARCH|ARCH|HMM|Kalman)\b|كالمان|غارْ?ش|دراسة يناير',
          caseSensitive:false).hasMatch(q)) {
        _askArchive(q);
        return;
      }
      if (!snapshot.replay && snapshot.readPortfolio != null &&
          RegExp('portfolio|المحفظة',caseSensitive:false).hasMatch(q)) {
        _readEvidence(portfolio:true);
        return;
      }
      if (!snapshot.replay && snapshot.readAgents != null &&
          RegExp('agent debate|risk veto|الوكلاء|مناظرة|فيتو',caseSensitive:false).hasMatch(q)) {
        _agents();
        return;
      }
      if (!snapshot.replay && snapshot.readRuns != null &&
          RegExp('backtest|تقارير|استراتيجي',caseSensitive:false).hasMatch(q)) {
        _readEvidence(portfolio:false);
        return;
      }
      final answers = [for (final e in ideas.entries)
        if (q.toLowerCase().contains(e.key.toLowerCase())) e.value];
      ask(q, answers.isEmpty ? t('اختر موضوعًا من الأزرار أدناه','Choose one of the topics below') : answers.join('\n'), stamp);
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(appBar: title, body: SafeArea(child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(snapshot.replay ? 'Replay · ${t("جلسة مؤقتة","Session only")}' :
            t('تحليل محلي  ·  إغلاقات مؤكدة','Local analysis  ·  Confirmed closes'),
            style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(stamp,textDirection: TextDirection.ltr),
        Wrap(spacing: 8,children: [for (final n in [10,20,50,100])
          if (n <= snapshot.bars.length) ChoiceChip(label: Text('$n'),selected: length==n,
            onSelected: (_)=>setState(()=>length=n))]),
        Card(margin: const EdgeInsets.symmetric(vertical: 12),child: Padding(
          padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$last',style: Theme.of(context).textTheme.headlineMedium),
              Text(trend,style: TextStyle(color: colors.primary)),
              ResearchSeries(key: ValueKey((snapshot.symbol,snapshot.interval,bars.length)),
                values: [for (final b in bars) b.candle.close],
                labels: [for (final b in bars)
                  DateTime.fromMillisecondsSinceEpoch(b.closeUtcMs,isUtc:true).toIso8601String().substring(5,16).replaceFirst('T',' ')]),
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
        if (snapshot.step==180000 && snapshot.symbol.startsWith('BINANCE:'))
          Ep40StructureView(bars:snapshot.bars.length<=256?snapshot.bars:
              snapshot.bars.sublist(snapshot.bars.length-256)),
        if (!snapshot.replay)
          TextButton.icon(key:const Key('ask-study'),icon:const Icon(Icons.history),
            label:Text(t('تفسير دراسة يناير 2025','Explain the January 2025 study')),
            onPressed:busy || _reading ? null : ()=>_askArchive(t('دراسة يناير','January study'))),
        if (!snapshot.replay)
          TextButton.icon(key: const Key('ask-gaps'), icon: const Icon(Icons.compare_arrows),
            label: Text(t('فجوات التنفيذ التجريبية','Explain synthetic execution gaps')),
            onPressed: busy || _reading ? null : () => _askGaps(t('فجوات التنفيذ','Execution gaps'))),
        if (_reading) const LinearProgressIndicator(),
        if (failed) TextButton.icon(
          key: const Key('research-reload'),
          onPressed: busy ? null : restore,
          icon: const Icon(Icons.refresh),
          label: Text(t('تعذر الحفظ. استعادة السجل المحفوظ بدل الإجابات المؤقتة',
              'Not saved. Replace temporary answers with saved history')),
        ),
        if (notes.isNotEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(snapshot.replay
                ? t('إجابات موضع الإعادة الحالي', 'Answers at this Replay close')
                : t('سجل المحادثة لهذا الرمز والفاصل', 'History for this symbol and interval'),
                key: const Key('research-history-scope'),
                style: Theme.of(context).textTheme.titleSmall)),
        for (final (i,note) in notes.indexed) Card(key: ValueKey('answer-$i'),child: Padding(padding: const EdgeInsets.all(12),
          child: Text(note))),
        if (!snapshot.replay) ExpansionTile(
          key: const Key('archived-risk'),
          title: Text(t('دراسة مستقلة · يناير 2025','Independent study · January 2025')),
          subtitle: const Text('BTCUSDT · Spot · 3m · ARCH / HMM'),
          children: [FutureBuilder<Map>(
            future: archive,
            builder: (_, snapshot) {
              if (snapshot.hasError) return Text(t('تعذر فتح التقرير','Report unavailable'));
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final data = snapshot.requireData;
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
                if (regime['status'] != 'ok')
                  Text('HMM · ${regime["status"]}')
                else ...[
                Text(t('احتمالات آخر حالة مرشّحة','Last filtered state probabilities')),
                for (final e in (data['validation']['last_posterior'] as List).asMap().entries)
                  ListTile(dense:true, title:Text('S${e.key} · ${(100*e.value).toStringAsFixed(2)}%'),
                    subtitle:LinearProgressIndicator(value:e.value),
                    trailing:Text('P(S→S) ${(regime["checkpoint"]["transition"][e.key][e.key]*100).toStringAsFixed(3)}%')),
                Text(t('عدد الشموع حسب الحالة المرشحة','Filtered state counts')),
                Text('${data["validation"]?["filtered_counts"] ?? "—"}'),
                Text(t('لم تثبت استدامة التصنيفات عبر التهيئات','Cross-seed stability unproven')),
                ],
                const Divider(),
                Text(t('توافق الفريمات · مرشح كالمان','Frame alignment · Kalman')),
                for (final frame in frames.keys)
                  ListTile(
                    title: Text('$frame · RSI ${frames[frame]["rsi"].toStringAsFixed(2)} · ${frames[frame]["trend"]}'),
                    subtitle: Text('${frames[frame]["last_close"]}\nΔ ${frames[frame]["slope"].toStringAsFixed(3)} · ε ${frames[frame]["innovation"].toStringAsFixed(3)}'),
                    trailing: Text(frames[frame]['filtered_level'].toStringAsFixed(2))),
              ]);
            })]),
        if (!snapshot.replay) ExpansionTile(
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
                Text(t('رصيد المحاكاة من عمليات التنفيذ · USDT','Reconstructed equity · USDT')),
                ResearchSeries(key:const Key('execution-equity'),
                  values: [for (final v in data['results'][_engine]['reconstructed_equity']) double.parse(v.toString())],
                  labels: [for (int i=0;i<48;i++) DateTime.fromMillisecondsSinceEpoch(
                    data['results'][_engine]['start_ms']+(i+1)*3600000,isUtc:true).toIso8601String().substring(5,16).replaceFirst('T',' ')]),
                for (final (i,r) in (data['results'] as List).indexed)
                  ListTile(key:ValueKey('engine-${r["engine"]}'),
                    selected:i==_engine, onTap:()=>setState(()=>_engine=i),
                    title:Text(r['engine']),subtitle:Text(_difference(r)),
                    trailing:Text('${double.parse(r["reconstructed_net"]).toStringAsFixed(5)} USDT')),
                _receipt(data['results'][_engine]),
                Text(t('الإشارات ثابتة. منحنى Nautilus معاد من التنفيذ. لم يُختبر Native أو Freqtrade هنا.',
                  'Fixed signals. Nautilus equity reconstructed. Native and Freqtrade excluded.')),
              ]);
            })]),
      ],
    )));
  }
}
