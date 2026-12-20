import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetBundle;

import 'preview34_ui.dart';

/// The archive is independent of the selected market and the risk policy.
class ModelEvidenceButton extends StatelessWidget {
  const ModelEvidenceButton({super.key, this.source});
  final AssetBundle? source;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const Key('open-model-evidence'),
    onPressed: () {
      final bundle = source ?? DefaultAssetBundle.of(context);
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _ModelPage(bundle)),
      );
    },
    icon: const Icon(Icons.query_stats),
    label: Text(previewLabel(context, 'نماذج المخاطر · أرشيف BTC', 'Risk models · BTC archive')),
  );
}

class _ModelPage extends StatefulWidget {
  const _ModelPage(this.source);
  final AssetBundle source;

  @override
  State<_ModelPage> createState() => _ModelState();
}

class _ModelState extends State<_ModelPage> {
  late Future<Map> report = _load();
  String l(String ar, String en) => previewLabel(context, ar, en);

  Future<Map> _load() async {
    final raw = await widget.source.loadString('assets/research/january-risk.json', cache: false);
    return validateModelArchive(raw);
  }

  Widget _bar(String label, num sigma, num maximum) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(children: [
      Row(children: [
        Expanded(child: Text(label)),
        Text('${(100*sigma).toStringAsFixed(4)}%', textDirection: TextDirection.ltr),
      ]),
      const SizedBox(height: 5),
      LinearProgressIndicator(value: sigma/maximum, minHeight: 6),
    ]),
  );

  Widget _content(Map data) {
    final forecast = data['first_forecast'];
    final models = forecast['models'] as Map;
    final frames = data['confluence']['frames'] as Map;
    final regime = data['regime'];
    final baseline = forecast['baseline_sigma'] as num;
    final peak = <num>[baseline, for (final m in models.values)
      if (m['status'] == 'ok') m['next_sigma'] as num].reduce((a,b) => a>b ? a:b);
    final title = Theme.of(context).textTheme.titleMedium;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(data['instrument'], style: title, textDirection: TextDirection.ltr),
      Text(data['through_exclusive'], textDirection: TextDirection.ltr),
      Text(l('تاريخي فقط · نهاية مستبعدة · لا يغيّر حدود المخاطر',
          'Historical only · exclusive end · risk limits unchanged')),
      Text(l('تدريب · فاصل · تحقق (شموع)', 'Training · embargo · validation (bars)')),
      Text('${data["training_bars"]} · ${data["embargo"]} · ${data["validation_bars"]}',
          key: const Key('model-split'), textDirection: TextDirection.ltr),
      const Divider(height: 24),
      Text(l('التذبذب بعد التدريب · أول تقدير','First post-training volatility'), style: title),
      Text('${data["training_bars"]} / ${data["validation_bars"]} · ${l("تدريب / تحقق","train / validation")}'),
      _bar(l('خط الأساس','Baseline'), baseline, peak),
      for (final key in models.keys)
        if (models[key]['status'] == 'ok')
          _bar(key, models[key]['next_sigma'], peak)
        else
          Text('$key · ${models[key]["status"]}'),
      const Divider(height: 24),
      Text(l('حالات HMM · آخر توزيع مرشّح','HMM · last filtered distribution'), style: title),
      if (regime['status'] == 'ok')
        for (final e in (data['validation']['last_posterior'] as List).asMap().entries)
          _bar('S${e.key}', e.value, 1)
      else
        Text('HMM · ${regime["status"]}'),
      for (final d in regime['diagnostics'])
        Text('Seed ${d["seed"]} · ${d["status"]} · ${d["iterations"]}', textDirection: TextDirection.ltr),
      Text(l('ثبات الحالات عبر التهيئات غير مثبت','Cross-seed stability unproven')),
      const Divider(height: 24),
      Text(l('كالمان · المستوى والميل عند الإغلاق','Kalman · closing level and slope'), style: title),
      for (final e in frames.entries)
        ListTile(contentPadding: EdgeInsets.zero,
          leading: Icon(e.value['slope'] > 0 ? Icons.trending_up :
              e.value['slope'] < 0 ? Icons.trending_down : Icons.trending_flat),
          title: Text('${e.key} · ${e.value["filtered_level"].toStringAsFixed(2)} · Δ ${e.value["slope"].toStringAsFixed(3)}',
            textDirection: TextDirection.ltr),
          subtitle: Text(e.value['last_close'], textDirection: TextDirection.ltr)),
      SelectableText(data['archive_sha256'], textDirection: TextDirection.ltr),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: const BackButton(key: Key('model-back')),
      title: Text(l('نماذج المخاطر','Risk models'))),
    body: SafeArea(child: FutureBuilder<Map>(future: report, builder: (_, result) {
      if (result.hasError) {
        return Center(child: TextButton(
          onPressed: () => setState(() => report = _load()),
          child: Text(l('التقرير غير متاح · إعادة المحاولة','Report unavailable · Retry'))));
      }
      return result.hasData ? _content(result.requireData) : const LinearProgressIndicator();
    })),
  );
}

/// Shared by the chart assistant and the read-only risk page.
Map validateModelArchive(String raw) {
    final data = jsonDecode(raw) as Map;
    final forecast = data['first_forecast'];
    final frames = data['confluence']['frames'] as Map;
    final regime = data['regime'];
    // This archive is a fixed January study. A shifted cutoff must not
    // re-label an older forecast as a more recent market observation.
    const intervals = {'3m': 3, '15m': 15, '30m': 30, '1h': 60};
    final origin = DateTime.utc(2025);
    final end = DateTime.utc(2025, 1, 25, 19, 12);
    final minutes = end.difference(origin).inMinutes;
    final confluence = data['confluence'];
    bool sameUtc(dynamic raw, DateTime expected) {
      final time = raw is String ? DateTime.tryParse(raw) : null;
      return time != null && time.isUtc && time == expected &&
          (raw == expected.toIso8601String() ||
           raw == expected.toIso8601String().replaceFirst('.000Z', 'Z') ||
           raw == expected.toIso8601String().replaceFirst('.000Z', '+00:00'));
    }
    if (data['instrument'] != 'BINANCE:BTCUSDT spot 3m' ||
        data['role'] != 'research_only' ||
        jsonEncode(confluence['market']) != '["binance","BTCUSDT","spot"]' ||
        !sameUtc(data['through_exclusive'], end) ||
        !sameUtc(confluence['as_of'], end) ||
        data['training_bars'] != 8928 || data['embargo'] != 3 ||
        data['validation_bars'] != 2973 || forecast['observations'] != 8927 ||
        frames.length != intervals.length ||
        intervals.entries.any((entry) {
          final frame = frames[entry.key];
          final count = minutes ~/ entry.value;
          return frame is! Map || frame['bars'] != count ||
              !sameUtc(frame['last_close'],
                  origin.add(Duration(minutes: count * entry.value)));
        })) {
      throw const FormatException('Inconsistent study scope');
    }
    bool valid(dynamic x) => x is num && x.isFinite;
    if (data['archive_sha256'] != 'ed3cebe2573d1249a306c43a7a9fe0e895787698004e6f0a1e1e02b3461a64b3' ||
        forecast['unit'] != 'decimal_return' || !valid(forecast['baseline_sigma']) ||
        forecast['baseline_sigma'] <= 0 || frames.isEmpty ||
        frames.values.any((f) => f['provenance'] != data['archive_sha256'] || f['status'] != 'closed' || !valid(f['filtered_level']) ||
            !valid(f['slope'])) ||
        (forecast['models'] as Map).values.any((m) => m['status'] == 'ok' &&
            (!valid(m['next_sigma']) || m['next_sigma'] < 0)) ||
        regime['diagnostics'] is! List) {
      throw const FormatException('Incomplete risk archive');
    }
    if (regime['status'] != 'ok') {
      return data;
    }
    {
      final p = data['validation']['last_posterior'] as List;
      final rows = regime['checkpoint']['transition'] as List;
      if (rows.length != p.length || rows.any((row) => row is! List ||
          row.length != p.length || row.any((x) => !valid(x) || x < 0 || x > 1) ||
          (row.cast<num>().reduce((a,b) => a+b)-1).abs() > 1e-6) ||
          p.isEmpty || p.any((x) => !valid(x) || x < 0 || x > 1) ||
          (p.cast<num>().reduce((a,b) => a+b)-1).abs() > 1e-6 ||
          !regime['diagnostics'].any((d) => d['seed'] == regime['seed'] && d['status'] == 'ok')) {
        throw const FormatException('Unqualified posterior');
      }
    }
    return data;
  }

