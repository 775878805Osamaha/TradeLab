import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_native_report_store.dart';
import 'preview34_ui.dart';
import 'preview_deep_backtest.dart';

/// Owner-local retained Pine outcomes; no access to a worker or broker.
class Preview34QuantSavedRuns extends StatefulWidget {
  const Preview34QuantSavedRuns({
    super.key,
    required this.runs,
    required this.current,
    this.retirement,
  });

  final List<QuantNativeSavedRun> runs;
  final bool Function() current;
  final ValueListenable<bool>? retirement;

  @override
  State<Preview34QuantSavedRuns> createState() =>
      _Preview34QuantSavedRunsState();
}

class _Preview34QuantSavedRunsState extends State<Preview34QuantSavedRuns> {
  QuantNativeSavedRun? _selected;

  bool get _active =>
      mounted && widget.retirement?.value != true && widget.current();

  Widget _content(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final active = _active;
    final selected = _selected;
    return SafeArea(
      child: Column(
        children: [
          PreviewChromeBar(
            title: l('نتائج Pine المحفوظة', 'Saved Pine runs'),
            allowTwoTitleLines: true,
            actions: [
              PreviewAction(
                key: const Key('quant-saved-runs-back'),
                label: l('رجوع', 'Back'),
                icon: Icons.arrow_back,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              key: const Key('quant-saved-runs-list'),
              padding: const EdgeInsets.all(12),
              children: [
                if (!active)
                  Text(
                    l(
                      'انتهت الجلسة. ارجع ثم افتح النتائج مجددًا.',
                      'This session ended. Go back and reopen saved runs.',
                    ),
                    key: const Key('quant-saved-runs-retired'),
                  )
                else ...[
                  Text(
                    l(
                      'نتائج محاكاة محفوظة على هذا الجهاز. تُعرض فقط للإصدارات الموجودة حاليًا في مساحة Pine.',
                      'Simulated results stored on this device. Only script revisions in the current Pine workspace are shown.',
                    ),
                  ),
                  const SizedBox(height: WorkbenchSpace.gap),
                  if (widget.runs.isEmpty)
                    Text(
                      l(
                        'لا توجد نتائج محفوظة تطابق مساحة Pine الحالية.',
                        'No saved results match the current Pine workspace.',
                      ),
                      key: const Key('quant-saved-runs-empty'),
                    ),
                  for (final (index, run) in widget.runs.indexed) ...[
                    WorkbenchSurface(
                      key: ValueKey('quant-saved-run-$index'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Semantics(
                            expanded: identical(selected, run),
                            child: PreviewRow(
                              key: ValueKey('quant-saved-run-open-$index'),
                              title: run.strategyTitle,
                              onTap: () {
                                if (!_active) return;
                                setState(
                                  () => _selected =
                                      identical(selected, run) ? null : run,
                                );
                              },
                            ),
                          ),
                          Text(
                            [
                              'Binance Spot',
                              run.symbol,
                              run.interval,
                            ].join(' · '),
                            textDirection: TextDirection.ltr,
                          ),
                          _utc(
                            l('بداية النطاق UTC', 'Window start (UTC)'),
                            run.receipt.window.start,
                          ),
                          if (identical(selected, run)) _details(context, run),
                        ],
                      ),
                    ),
                    const SizedBox(height: WorkbenchSpace.gap),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _utc(String label, DateTime value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Text(value.toIso8601String(), textDirection: TextDirection.ltr),
        ],
      );

  Widget _details(BuildContext context, QuantNativeSavedRun run) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final receipt = run.receipt;
    final broker = receipt.broker!;
    Widget metric(String name, Object value) => Padding(
          padding: const EdgeInsetsDirectional.only(top: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name),
              Text(
                '$value',
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        );
    return Column(
      key: const Key('quant-saved-run-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: WorkbenchSpace.gap),
        _utc(
          l('نهاية النطاق غير المشمولة UTC', 'Window end, exclusive (UTC)'),
          receipt.window.end,
        ),
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            metric(
              l('الشموع المعالجة', 'Candles processed'),
              receipt.processed,
            ),
            metric(l('التنفيذات المحاكاة', 'Simulated fills'), broker.fills),
            metric(l('الصفقات المغلقة', 'Closed trades'), broker.closedTrades),
            metric(
              l('صافي الربح المحاكى', 'Simulated net profit'),
              broker.netProfit,
            ),
            metric(l('رصيد المحاكاة', 'Simulated equity'), broker.equity),
            metric(l('أقصى تراجع', 'Maximum drawdown'), broker.maxDrawdown),
          ],
        ),
        const SizedBox(height: WorkbenchSpace.gap),
        if (broker.equityCurve.isNotEmpty)
          PreviewDeepEquityCurve(
            key: ObjectKey(run),
            points: broker.equityCurve,
          )
        else
          Text(
            l(
              'لا يوجد منحنى محفوظ لهذه النتيجة.',
              'No curve was retained for this result.',
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final retirement = widget.retirement;
    return Scaffold(
      key: const Key('quant-native-saved-runs'),
      backgroundColor: PreviewPalette.of(context).surface,
      body: retirement == null
          ? _content(context)
          : ValueListenableBuilder<bool>(
              valueListenable: retirement,
              builder: (context, _, __) => _content(context),
            ),
    );
  }
}
