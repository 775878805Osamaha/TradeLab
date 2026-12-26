part of 'preview_deep_backtest.dart';

/// Both reports must be supplied by the same symbol, frame and Pine revision
/// capability. This comparison does not authenticate a receipt or rerun Pine.
enum PreviewComparisonBlock { scope, provenance, malformed }

typedef PreviewReportPair = ({String saved, String current});

final class PreviewReportComparison {
  const PreviewReportComparison._({
    this.block,
    this.sameReceipt = false,
    this.pairs = const [],
    this.shared = 0,
    this.onlySaved = 0,
    this.onlyCurrent = 0,
    this.equityDifferences = 0,
    this.drawdowns = 0,
    this.drawdownDifferences = 0,
    this.firstDifferenceUtc,
  });

  final PreviewComparisonBlock? block;
  final bool sameReceipt;
  final List<PreviewReportPair> pairs;
  final int shared, onlySaved, onlyCurrent;
  final int equityDifferences, drawdowns, drawdownDifferences;
  final DateTime? firstDifferenceUtc;
  int get fieldDifferences => pairs.where((p) => p.saved != p.current).length;
}

bool _comparableResult(PreviewDeepCoverage coverage, PreviewDeepReceipt receipt) {
  final broker = receipt.broker;
  if (broker == null || previewDeepSummaryJson(coverage, receipt) == null) {
    return false;
  }
  final maximum = double.parse(broker.maxDrawdown);
  final terminal = double.parse(broker.equity);
  if (!maximum.isFinite || !terminal.isFinite ||
      !double.parse(broker.netProfit).isFinite ||
      !double.parse(broker.openProfit).isFinite) {
    return false;
  }
  final points = broker.equityCurve;
  if (points.isEmpty) return true;
  final start = receipt.window.start.millisecondsSinceEpoch;
  final end = receipt.window.end.millisecondsSinceEpoch;
  final step = coverage.interval.inMilliseconds;
  if (points.length > 256 || points.length > receipt.processed ||
      points.first.openMs != start || points.last.openMs != end - step ||
      points.last.equity != terminal) {
    return false;
  }
  var previous = start - step;
  for (final point in points) {
    final dd = point.drawdown;
    if (point.openMs <= previous || (point.openMs - start) % step != 0 ||
        !point.equity.isFinite ||
        (dd != null && (!dd.isFinite || dd < 0 || dd > maximum))) {
      return false;
    }
    previous = point.openMs;
  }
  return true;
}

PreviewReportComparison comparePreviewDeepReports(
  PreviewDeepCoverage coverage,
  PreviewDeepReceipt saved,
  PreviewDeepReceipt current,
) {
  if (saved.window != current.window || saved.processed != current.processed) {
    return const PreviewReportComparison._(block: PreviewComparisonBlock.scope);
  }
  final sa = saved.marketProvenance, ca = current.marketProvenance;
  if (sa == null || ca == null || !sa.valid || !ca.valid ||
      sa.archiveSha256 != ca.archiveSha256 || sa.marketSha256 != ca.marketSha256) {
    return const PreviewReportComparison._(block: PreviewComparisonBlock.provenance);
  }
  if (!_comparableResult(coverage, saved) || !_comparableResult(coverage, current)) {
    return const PreviewReportComparison._(block: PreviewComparisonBlock.malformed);
  }

  final s = saved.broker!, c = current.broker!;
  final a = s.equityCurve, b = c.equityCurve;
  var i = 0, j = 0, shared = 0, ddCount = 0, ddDiff = 0, equityDiff = 0;
  DateTime? first;
  while (i < a.length && j < b.length) {
    final left = a[i], right = b[j];
    if (left.openMs < right.openMs) {
      i++;
      continue;
    }
    if (left.openMs > right.openMs) {
      j++;
      continue;
    }
    shared++;
    final hasDd = left.drawdown != null && right.drawdown != null;
    final ddChanged = hasDd && left.drawdown != right.drawdown;
    if (hasDd) ddCount++;
    if (ddChanged) ddDiff++;
    if (left.equity != right.equity) equityDiff++;
    if (ddChanged || left.equity != right.equity) {
      first ??= DateTime.fromMillisecondsSinceEpoch(left.openMs, isUtc: true);
    }
    i++;
    j++;
  }

  // Compare the terminal strings without converting to binary floating point.
  return PreviewReportComparison._(
    sameReceipt: saved.sha256 == current.sha256,
    pairs: List.unmodifiable([
      (saved: s.fills.toString(), current: c.fills.toString()),
      (saved: s.closedTrades.toString(), current: c.closedTrades.toString()),
      (saved: s.equity, current: c.equity),
      (saved: s.netProfit, current: c.netProfit),
      (saved: s.openProfit, current: c.openProfit),
      (saved: s.maxDrawdown, current: c.maxDrawdown),
    ]),
    shared: shared, onlySaved: a.length - shared, onlyCurrent: b.length - shared,
    equityDifferences: equityDiff, drawdowns: ddCount,
    drawdownDifferences: ddDiff, firstDifferenceUtc: first,
  );
}

class _ReportComparisonTile extends StatelessWidget {
  const _ReportComparisonTile({required this.result});
  final PreviewReportComparison result;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final d = result;
    final title = l('مقارنة بالتشغيل الحالي', 'Compare with current run');
    const key = Key('deep-saved-comparison');
    if (d.block case final reason?) {
      return PreviewRow(key: key, title: title, subtitle: switch (reason) {
        PreviewComparisonBlock.scope =>
          l('اختلفت الفترة أو عدد الشموع.', 'Different period or candle count.'),
        PreviewComparisonBlock.provenance =>
          l('بصمات السوق أو الأرشيف مختلفة أو مفقودة.',
            'Market or archive fingerprints differ or are missing.'),
        PreviewComparisonBlock.malformed =>
          l('تعذّر التحقق من ملخص أو عينات.', 'Summary or sample validation failed.'),
      });
    }
    final names = [
      l('التنفيذات', 'Fills'), l('الصفقات المغلقة', 'Closed trades'),
      l('حقوق الملكية', 'Equity'), l('صافي الربح', 'Net profit'),
      l('الربح المفتوح', 'Open profit'), l('أقصى تراجع', 'Max drawdown'),
    ];
    return ExpansionTile(
      key: key,
      title: Text(title),
      subtitle: Text(l('اختلافات القيم النصية ${d.fieldDifferences} من 6',
        'Exact field differences ${d.fieldDifferences} of 6')),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
      children: [
        Text(d.sameReceipt
          ? l('بصمتا التقريرين متطابقتان.', 'Receipt hashes match.')
          : l('بصمتا التقريرين مختلفتان.', 'Receipt hashes differ.')),
        Text(l('المحفوظ ثم الحالي من اليسار إلى اليمين',
          'Saved → current, left to right')),
        for (final (index, pair) in d.pairs.indexed) ...[
          Text(names[index], style: Theme.of(context).textTheme.labelLarge),
          Text('${pair.saved} ${pair.saved == pair.current ? '=' : '→'} ${pair.current}',
            key: Key('deep-compare-field-$index'), textDirection: TextDirection.ltr),
        ],
        const Divider(),
        Text(l('اختلافات حقوق الملكية ${d.equityDifferences} من ${d.shared} عينة مشتركة',
          'Equity differences ${d.equityDifferences} of ${d.shared} shared samples')),
        Text(l('اختلافات التراجع ${d.drawdownDifferences} من ${d.drawdowns} عينة متاحة في كليهما',
          'Drawdown differences ${d.drawdownDifferences} of ${d.drawdowns} available in both')),
        Text(l('عينات في المحفوظ فقط ${d.onlySaved} وفي الحالي فقط ${d.onlyCurrent}',
          'Saved only ${d.onlySaved} • Current only ${d.onlyCurrent}')),
        if (d.firstDifferenceUtc case final time?) ...[
          Text(l('أول اختلاف في العينات المشتركة عند افتتاح شمعة UTC',
            'First shared sample difference at bar open UTC')),
          Text(time.toIso8601String(), textDirection: TextDirection.ltr),
        ],
        Text(l('تقتصر المقارنة على العينات المشتركة دون استيفاء. إجمالي الرسوم غير متاح.',
          'Only shared timestamps are compared. No interpolation. Fee total unavailable.')),
      ],
    );
  }
}
