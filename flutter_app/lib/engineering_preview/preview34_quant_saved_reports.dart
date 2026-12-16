import 'dart:async';

import 'package:flutter/material.dart';

import 'preview34_quant_report_store.dart';
import 'preview34_quant_report_comparison.dart';
import 'preview34_ui.dart';

String _time(int ms) {
  final iso =
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
  return '${iso.substring(0, 10)} ${iso.substring(11, 16)} UTC';
}

String _returnText(double value) =>
    '${value > 0 ? '+' : ''}${(100 * value).toStringAsFixed(3)}%';

class Preview34QuantSavedReports extends StatelessWidget {
  const Preview34QuantSavedReports({super.key, required this.reports});
  final PreviewQuantReportStore reports;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    return Scaffold(
      key: const Key('preview-quant-saved-reports'),
      backgroundColor: p.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
            title: l('التقارير المحفوظة', 'Saved reports'),
            allowTwoTitleLines: true,
            actions: [
              ListenableBuilder(
                listenable: reports,
                builder: (context, _) => PreviewAction(
                  key: const Key('preview-quant-saved-compare'),
                  label: l('مقارنة تقريرين', 'Compare two reports'),
                  icon: Icons.compare_arrows,
                  onPressed: reports.reports.length < 2 || reports.writing
                      ? null
                      : () {
                          if (ModalRoute.of(context)?.isCurrent != true ||
                              reports.reports.length < 2 || reports.writing) return;
                          Navigator.of(context).push<void>(MaterialPageRoute(
                            builder: (_) => Preview34QuantReportComparison(store: reports),
                          ));
                        },
                ),
              ),
              PreviewAction(
                  key: const Key('preview-quant-saved-back'),
                  label: l('رجوع', 'Back'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.pop(context)),
            ]),
        Expanded(
            child: ListenableBuilder(
          listenable: reports,
          builder: (context, _) => ListView(
            key: const Key('preview-quant-saved-list'),
            padding: const EdgeInsets.all(12),
            children: [
              Text(
                  l('ملخصات تاريخية على هذا الجهاز. ليست أسعارًا مباشرة.',
                      'Historical summaries on this device. Not live quotes.'),
                  style: TextStyle(color: p.muted)),
              const SizedBox(height: 11),
              switch (reports.state) {
                PreviewQuantReportState.loading ||
                PreviewQuantReportState.unread =>
                  Text(l('جارٍ فتح التقارير…', 'Opening saved reports…'),
                      style: TextStyle(color: p.ink)),
                PreviewQuantReportState.unavailable => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          l('التخزين المحلي غير متاح. لم تُستبدل التقارير.',
                              'Local storage is unavailable. Reports have not been replaced.'),
                          key: const Key('preview-quant-saved-unavailable'),
                          style: TextStyle(color: p.ink)),
                      TextButton(
                          key: const Key('preview-quant-saved-retry'),
                          onPressed: () => unawaited(reports.load()),
                          child: Text(l('إعادة المحاولة', 'Retry'))),
                    ],
                  ),
                PreviewQuantReportState.ready when reports.reports.isEmpty =>
                  Text(l('لا توجد تقارير محفوظة بعد.', 'No saved reports yet.'),
                      key: const Key('preview-quant-saved-empty'),
                      style: TextStyle(color: p.ink)),
                PreviewQuantReportState.ready => Column(
                    children: [
                      for (final entry in reports.reports)
                        _savedRow(context, entry),
                    ],
                  ),
              },
            ],
          ),
        )),
      ])),
    );
  }

  Widget _savedRow(BuildContext context, PreviewQuantReport report) {
    final p = PreviewPalette.of(context);
    final window = report.window;
    final scope = '${window.interval}-${window.firstClose}-${window.lastClose}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: p.layer,
            border: Border.all(color: p.line),
            borderRadius: BorderRadius.circular(8)),
        child: PreviewTapRegion(
          key: ValueKey('preview-quant-report-$scope'),
          label: 'BTCUSDT / ETHUSDT · ${window.interval}',
          value: _time(window.lastClose),
          onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => _SavedReportDetails(store: reports, id: window.id),
          )),
          child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BTCUSDT / ETHUSDT · ${window.interval}',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: p.ink)),
                    const SizedBox(height: 5),
                    Text(
                        previewLabel(context, 'آخر إغلاق في التقرير',
                            'Last close in report'),
                        style: TextStyle(color: p.muted, fontSize: 11)),
                    Text(_time(window.lastClose),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(color: p.ink, fontSize: 12)),
                  ])),
        ),
      ),
    );
  }
}

class _SavedReportDetails extends StatefulWidget {
  const _SavedReportDetails({required this.store, required this.id});
  final PreviewQuantReportStore store;
  final PreviewQuantWindowId id;

  @override
  State<_SavedReportDetails> createState() => _SavedReportDetailsState();
}

class _SavedReportDetailsState extends State<_SavedReportDetails> {
  bool _error = false;
  bool _deleting = false;

  Future<void> _delete() async {
    if (_deleting) return;
    setState(() => _deleting = true);
    final outcome = await widget.store.remove(widget.id);
    if (!mounted) return;
    if (outcome == PreviewQuantReportResult.removed) {
      if (ModalRoute.of(context)?.isCurrent == true)
        Navigator.of(context).pop();
    } else {
      setState(() {
        _error = true;
        _deleting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    Widget field(String label, String value, {Key? key, bool ltr = true}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 11, color: p.muted)),
            Text(value,
                key: key,
                textDirection: ltr ? TextDirection.ltr : null,
                style: TextStyle(
                    fontSize: 14, color: p.ink, fontWeight: FontWeight.w600)),
          ]),
        );
    return Scaffold(
      key: const Key('preview-quant-report-details'),
      backgroundColor: p.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
            title: l('تقرير المقارنة', 'Comparison report'),
            actions: [
              PreviewAction(
                  key: const Key('preview-quant-report-back'),
                  label: l('رجوع', 'Back'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.pop(context)),
            ]),
        Expanded(
            child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final saved = widget.store.reports
                .where((r) => r.window.id == widget.id)
                .firstOrNull;
            final w = saved?.window;
            return ListView(
              key: const Key('preview-quant-report-scroll'),
              padding: const EdgeInsets.all(12),
              children: [
                if (w == null ||
                    saved == null ||
                    widget.store.state != PreviewQuantReportState.ready)
                  Text(
                      l('لا يمكن قراءة هذا التقرير.',
                          'This report cannot be read.'),
                      style: TextStyle(color: p.ink))
                else ...[
                  Text('Binance Spot · ${w.interval}',
                      textDirection: TextDirection.ltr,
                      textAlign: Directionality.of(context) == TextDirection.rtl
                          ? TextAlign.right
                          : TextAlign.left,
                      style: TextStyle(
                          color: p.ink,
                          fontSize: 19,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 5),
                  Text(
                      l('تاريخي فقط. لا يتغير بعد الحفظ ولا يمثل سعرًا آنيًا.',
                          'Historical only. It does not update after saving and is not a live quote.'),
                      style: TextStyle(color: p.muted)),
                  const SizedBox(height: 5),
                  field(l('أول وآخر إغلاق', 'First and last close'),
                      '${_time(w.firstClose)}\n${_time(w.lastClose)}',
                      key: const Key('preview-quant-report-scope')),
                  field(l('وقت الحفظ على الجهاز', 'Pinned on this device'),
                      _time(saved.pinnedAtUtc),
                      key: const Key('preview-quant-report-pinned')),
                  field(l('أزواج العوائد / الشموع', 'Return pairs / candles'),
                      '${w.samples} / ${w.samples + 1}'),
                  field('BTCUSDT · ln(Cₙ/C₀)', _returnText(w.btc)),
                  field('ETHUSDT · ln(Cₙ/C₀)', _returnText(w.eth)),
                  field(
                      l('ارتباط بيرسون للعوائد', 'Pearson return correlation'),
                      w.correlation?.toStringAsFixed(4) ??
                          l('غير معرّف: التباين صفري',
                              'Undefined: zero variance'),
                      ltr: w.correlation != null,
                      key: const Key('preview-quant-report-correlation')),
                  OutlinedButton(
                    key: const Key('preview-quant-report-delete'),
                    onPressed: _deleting ? null : _delete,
                    child:
                        Text(l('حذف التقرير المحفوظ', 'Delete saved report')),
                  ),
                ],
                if (_error)
                  Text(
                      l('تعذر تأكيد الحذف. راجع التقارير المحفوظة.',
                          'Deletion could not be confirmed. Review saved reports.'),
                      style: TextStyle(color: p.muted)),
              ],
            );
          },
        )),
      ])),
    );
  }
}
