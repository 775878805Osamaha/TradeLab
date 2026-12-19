import 'package:flutter/material.dart';

import 'preview34_quant_report_delta.dart';
import 'preview34_quant_report_store.dart';
import 'preview34_ui.dart';

String _utc(int ms) {
  final utc = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  final iso = utc.toIso8601String();
  return '${iso.substring(0, 10)} ${iso.substring(11, 16)} UTC';
}

PreviewQuantObservation _observation(PreviewQuantWindow window) => (
  interval: window.interval,
  samples: window.samples,
  btc: window.btc,
  eth: window.eth,
  correlation: window.correlation,
);

class Preview34QuantReportComparison extends StatefulWidget {
  const Preview34QuantReportComparison({super.key, required this.store});
  final PreviewQuantReportStore store;

  @override
  State<Preview34QuantReportComparison> createState() =>
      _Preview34QuantReportComparisonState();
}

class _Preview34QuantReportComparisonState
    extends State<Preview34QuantReportComparison> {
  PreviewQuantReport? _a, _b;
  bool _choosing = false;
  bool _retired = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_verifySelection);
  }

  @override
  void didUpdateWidget(covariant Preview34QuantReportComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) {
      oldWidget.store.removeListener(_verifySelection);
      _retired = _a != null || _b != null;
      _a = _b = null;
      widget.store.addListener(_verifySelection);
    }
  }

  bool _admitted(PreviewQuantReport report) =>
      report.window.isValid &&
      widget.store.reports.any((entry) => identical(entry, report));

  void _verifySelection() {
    final a = _a, b = _b;
    final lostA = a != null && !_admitted(a);
    final lostB = b != null && !_admitted(b);
    if (!lostA && !lostB) return;
    setState(() {
      if (lostA) _a = null;
      if (lostB) _b = null;
      _retired = true;
    });
  }

  @override
  void dispose() {
    widget.store.removeListener(_verifySelection);
    super.dispose();
  }

  Future<void> _choose(bool first) async {
    final store = widget.store;
    if (_choosing ||
        store.writing ||
        store.state != PreviewQuantReportState.ready ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    _choosing = true;
    final slot = first ? 'A' : 'B';
    final active = first ? _a : _b;
    try {
      final selected = await showPreviewPanel<PreviewQuantReport>(
        context,
        previewLabel(context, 'اختر التقرير $slot', 'Choose report $slot'),
        Builder(
          builder: (panel) => ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final other = first ? _b : _a;
              final rows = store.reports.where(
                (entry) => !identical(entry, other) && entry.window.isValid,
              );
              if (rows.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    previewLabel(
                      context,
                      'لا توجد تقارير أخرى.',
                      'No other reports are available.',
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in rows)
                    PreviewRow(
                      key: ValueKey((
                        'quant-compare-pick',
                        slot,
                        entry.window.id,
                      )),
                      title:
                          '${entry.window.interval} · ${_utc(entry.window.lastClose)}',
                      titleDirection: TextDirection.ltr,
                      subtitle: previewLabel(
                        context,
                        'من ${_utc(entry.window.firstClose)}',
                        'From ${_utc(entry.window.firstClose)}',
                      ),
                      onTap: store.writing
                          ? null
                          : () {
                              if (ModalRoute.of(panel)?.isCurrent == true) {
                                Navigator.of(panel).pop(entry);
                              }
                            },
                      trailing: identical(entry, active)
                          ? const Padding(
                              padding: EdgeInsetsDirectional.only(end: 12),
                              child: Icon(Icons.check, size: 18),
                            )
                          : null,
                    ),
                ],
              );
            },
          ),
        ),
        fitContent: true,
        waitForDismissal: true,
      );
      if (!mounted ||
          selected == null ||
          !identical(store, widget.store) ||
          store.writing ||
          !_admitted(selected) ||
          identical(selected, first ? _b : _a) ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      setState(() {
        if (first) {
          _a = selected;
        } else {
          _b = selected;
        }
        _retired = false;
      });
    } finally {
      _choosing = false;
    }
  }

  String _number(double value, int places, {bool signed = false}) {
    if (!value.isFinite) return '—';
    final text = value.toStringAsFixed(places);
    if (double.tryParse(text) == 0) return 0.toStringAsFixed(places);
    return signed && value > 0 ? '+$text' : text;
  }

  Widget _card(
    BuildContext context,
    String slot,
    PreviewQuantReport? report,
    bool canChoose,
  ) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final w = report?.window;
    String logReturn(double value) => (value * 100).isFinite
        ? '${_number(value * 100, 3, signed: true)}%'
        : l('غير متاح', 'Unavailable');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.layer,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PreviewAction(
              key: ValueKey('quant-compare-slot-$slot'),
              label: w == null
                  ? l('اختر التقرير $slot', 'Choose report $slot')
                  : l('بدّل التقرير $slot', 'Change report $slot'),
              showLabel: true,
              selected: w != null,
              icon: Icons.playlist_add,
              contentAlignment: AlignmentDirectional.centerStart,
              onPressed: canChoose ? () => _choose(slot == 'A') : null,
            ),
            if (w != null) ...[
              Text(
                'Binance Spot · ${w.interval}',
                textDirection: TextDirection.ltr,
              ),
              Text(
                l(
                  'أول وآخر إغلاق · أزواج العوائد: ${w.samples}',
                  'First and last close · ${w.samples} return pairs',
                ),
                style: TextStyle(fontSize: 11, color: p.muted),
              ),
              Text(
                '${_utc(w.firstClose)}\n${_utc(w.lastClose)}',
                key: ValueKey('quant-compare-window-$slot'),
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(height: 6),
              Text(
                'BTCUSDT · ${logReturn(w.btc)}',
                textDirection: TextDirection.ltr,
              ),
              Text(
                'ETHUSDT · ${logReturn(w.eth)}',
                textDirection: TextDirection.ltr,
              ),
              Text(l('ارتباط بيرسون المرصود', 'Observed Pearson correlation')),
              Text(
                w.correlation == null
                    ? l('غير معرّف: التباين صفري', 'Undefined: zero variance')
                    : _number(w.correlation!, 4),
                key: ValueKey('quant-compare-correlation-$slot'),
                textDirection: w.correlation == null ? null : TextDirection.ltr,
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      String l(String ar, String en) => previewLabel(context, ar, en);
      final p = PreviewPalette.of(context);
      final a = _a != null && _admitted(_a!) ? _a : null;
      final b = _b != null && _admitted(_b!) ? _b : null;
      final ready =
          widget.store.state == PreviewQuantReportState.ready &&
          !widget.store.writing;
      final delta = a == null || b == null
          ? null
          : previewQuantReportDelta(
              _observation(a.window),
              _observation(b.window),
            );
      String result(double? value, int places) => value == null
          ? l('غير متاح', 'Unavailable')
          : _number(value, places, signed: true);
      return Scaffold(
        key: const Key('preview-quant-report-comparison'),
        backgroundColor: p.surface,
        body: SafeArea(
          child: Column(
            children: [
              PreviewChromeBar(
                title: l('مقارنة التقارير', 'Compare reports'),
                allowTwoTitleLines: true,
                actions: [
                  PreviewAction(
                    key: const Key('quant-compare-reset'),
                    label: l('مسح الاختيار', 'Clear comparison'),
                    icon: Icons.restart_alt,
                    onPressed: a == null && b == null && !_retired
                        ? null
                        : () => setState(() {
                            _a = _b = null;
                            _retired = false;
                          }),
                  ),
                  PreviewAction(
                    key: const Key('quant-compare-back'),
                    label: l('رجوع', 'Back'),
                    icon: Icons.arrow_back,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const Key('quant-compare-scroll'),
                  padding: const EdgeInsets.all(12),
                  // Only two report cards and one summary: keep rows mounted
                  // while the viewport scrolls between selections and results.
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l(
                          'عوائد لوغاريتمية تاريخية. لا تنبؤ ولا تسعير مباشر.',
                          'Historical log returns. No prediction or live quotes.',
                        ),
                      ),
                      if (_retired)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            l(
                              'لم يعد أحد الاختيارات متاحًا. اختر تقريرًا آخر.',
                              'A selection is no longer available. Choose a report again.',
                            ),
                            key: const Key('quant-compare-retired'),
                          ),
                        ),
                      const SizedBox(height: 8),
                      _card(
                        context,
                        'A',
                        a,
                        ready &&
                            widget.store.reports.any(
                              (report) => !identical(report, b),
                            ),
                      ),
                      const SizedBox(height: 8),
                      _card(
                        context,
                        'B',
                        b,
                        ready &&
                            widget.store.reports.any(
                              (report) => !identical(report, a),
                            ),
                      ),
                      if (a != null && b != null) ...[
                        const SizedBox(height: 10),
                        if (delta == null)
                          Text(
                            l(
                              'لا تُعرض الفروق إلا عند تطابق الفريم وعدد أزواج العوائد.',
                              'Deltas require the same timeframe and number of return pairs.',
                            ),
                            key: const Key('quant-compare-incomparable'),
                          )
                        else ...[
                          Text(
                            l(
                              'الفروق الحسابية (B − A)',
                              'Arithmetic differences (B − A)',
                            ),
                          ),
                          Text(
                            l(
                              'عوائد BTC وETH بالنقاط المئوية؛ فرق الارتباط بلا وحدة.',
                              'BTC and ETH returns in percentage points; correlation is unitless.',
                            ),
                          ),
                          Text(
                            'BTCUSDT: ${result(delta.btcPercentagePoints, 3)}',
                            key: const Key('quant-compare-delta-btc'),
                            textDirection: TextDirection.ltr,
                          ),
                          Text(
                            'ETHUSDT: ${result(delta.ethPercentagePoints, 3)}',
                            key: const Key('quant-compare-delta-eth'),
                            textDirection: TextDirection.ltr,
                          ),
                          Text(
                            '${l("فرق الارتباط", "Correlation difference")}: '
                            '${delta.correlation == null ? result(null, 4) : "\u2066${result(delta.correlation, 4)}\u2069"}',
                            key: const Key('quant-compare-delta-correlation'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
