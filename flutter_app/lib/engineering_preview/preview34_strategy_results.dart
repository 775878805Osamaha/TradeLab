import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_chart_session.dart';
import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_strategy_ledger_csv.dart';
import '../pine_runtime/pine_ledger_exit_days.dart';
import '../pine_runtime/pine_workspace.dart';
import 'ep40_ahv10.dart';
import 'preview34_broker_prefix.dart';
import 'preview34_ui.dart';
import 'preview_deep_backtest.dart';
import 'preview_monthly_risk.dart';

typedef Preview34TradeCandleFocus = ({
  PineWorkspaceLane lane,
  PineChartCandle candle,
});

Future<Preview34TradeCandleFocus?> showPreview34StrategyResults(
  BuildContext context,
  List<PineWorkspaceLane> lanes, {
  bool showAnnualResearch = false,
  PreviewDeepDriver? Function(PineWorkspaceScript script)? deepDriverFor,
  Future<PreviewDeepDriver?> Function(
    PineWorkspaceScript script,
    PreviewDeepCancellation cancellation,
  )?
  discoverDeepDriverFor,
  ValueChanged<PreviewDeepReceipt>? onDeepVerified,
  PreviewDeepReportAccess? Function(PineWorkspaceScript)? reportAccessFor,
  bool Function(Preview34TradeCandleFocus)? canLocateTradeCandle,
}) => showModalBottomSheet<Preview34TradeCandleFocus>(
  context: context,
  showDragHandle: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (sheetContext) => FractionallySizedBox(
    heightFactor: .88,
    child: Preview34StrategyResults(
      lanes: lanes,
      showAnnualResearch: showAnnualResearch,
      deepDriverFor: deepDriverFor,
      discoverDeepDriverFor: discoverDeepDriverFor,
      onDeepVerified: onDeepVerified,
      reportAccessFor: reportAccessFor,
      onLocateTradeCandle: canLocateTradeCandle == null
          ? null
          : (focus) {
              if (!canLocateTradeCandle(focus) ||
                  ModalRoute.of(sheetContext)?.isCurrent != true) return false;
              Navigator.of(sheetContext).pop(focus);
              return true;
            },
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  ),
);

class Preview34StrategyResults extends StatefulWidget {
  const Preview34StrategyResults({
    super.key,
    required this.lanes,
    this.showAnnualResearch = false,
    this.onDismiss,
    this.deepDriverFor,
    this.discoverDeepDriverFor,
    this.onDeepVerified,
    this.reportAccessFor,
    this.onLocateTradeCandle,
  });
  final List<PineWorkspaceLane> lanes;
  final bool showAnnualResearch;
  final VoidCallback? onDismiss;
  final PreviewDeepDriver? Function(PineWorkspaceScript script)? deepDriverFor;
  final Future<PreviewDeepDriver?> Function(
    PineWorkspaceScript script,
    PreviewDeepCancellation cancellation,
  )?
  discoverDeepDriverFor;
  final ValueChanged<PreviewDeepReceipt>? onDeepVerified;
  final PreviewDeepReportAccess? Function(PineWorkspaceScript)? reportAccessFor;
  final bool Function(Preview34TradeCandleFocus)? onLocateTradeCandle;

  @override
  State<Preview34StrategyResults> createState() =>
      _Preview34StrategyResultsState();
}

typedef _VerifiedReport = ({
  PineStrategyReport report,
  PineCloseMetrics metrics,
  PineMonthlyRisk? monthlyRisk,
  ({String low, String high}) equityRange,
  List<PineChartCandle> candles,
  String symbol,
  String timeframe,
  PineRunCoverage? ownerCoverage,
  int companionRows,
  bool compareHistoricalCloses,
});

String _label(BuildContext context, String ar, String en) =>
    Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

String _display(double value) {
  if (value == 0) return '0';
  final raw = value.toStringAsPrecision(8);
  final parts = raw.split('e');
  final head = parts.first;
  final amount = head.contains('.')
      ? head.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
      : head;
  return parts.length == 1 ? amount : '${amount}e${parts.last}';
}

String _metric(double value) {
  if (!value.isFinite) return '—';
  if (value != 0 && value.abs() < 0.005) return _display(value);
  return value.toStringAsFixed(2);
}

Text _sourceText(String value, {TextStyle? style}) => Text(
  value,
  textDirection: TextDirection.ltr,
  style: (style ?? const TextStyle()).copyWith(
    fontFeatures: const [FontFeature.tabularFigures()],
  ),
);

Color _pnlColor(BuildContext context, String source) {
  final p = PreviewPalette.of(context);
  final value = double.tryParse(source);
  if (value == null || !value.isFinite || value == 0) return p.ink;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return value > 0
      ? (dark ? const Color(0xff52ceb3) : const Color(0xff086d5b))
      : (dark ? const Color(0xffff858b) : const Color(0xffb52432));
}

class _Preview34StrategyResultsState extends State<Preview34StrategyResults> {
  final _cache = Expando<_VerifiedReport>('validated strategy result');
  final _sourcePins = Expando<String>('immutable strategy source');
  String? _selectedId;
  int _page = 0;
  Future<void> _chooseStrategy(
    List<PineWorkspaceLane> lanes,
    PineWorkspaceLane active,
  ) async {
    final chosen = await showPreviewPanel<String>(
      context,
      _label(context, 'اختيار الاستراتيجية', 'Choose strategy'),
      Builder(
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final lane in lanes)
              _ResultControl(
                key: ValueKey(('strategy-lane-option', lane.script.id)),
                label: lane.script.title,
                selected: lane.script.id == active.script.id,
                onPressed: () => Navigator.of(sheet).pop(lane.script.id),
              ),
          ],
        ),
      ),
      fitContent: true,
    );
    if (!mounted ||
        chosen == null ||
        chosen == active.script.id ||
        !widget.lanes.any(
          (lane) =>
              lane.script.kind == PineLaneKind.strategy &&
              lane.script.id == chosen,
        ))
      return;
    setState(() {
      _selectedId = chosen;
      _page = 0;
    });
  }

  _VerifiedReport? _verified(PineWorkspaceLane lane) {
    final run = lane.run;
    if (run == null || lane.error != null || !lane.script.enabled) return null;
    // A complete broker receipt from another script is still the wrong
    // result for this lane, even if candle timestamps match exactly.
    final pin = _sourcePins[lane.script] ??= sha256
        .convert(utf8.encode(lane.script.source))
        .toString();
    if (run.result.sourceSha256 != pin ||
        !run.matchesInputs(lane.script.inputs)) {
      return null;
    }
    final stored = _cache[run];
    if (stored != null) return stored;
    try {
      verifyPreview34BrokerPrefix(run.result, run.revealed);
      final report = PineStrategyReport.fromResult(run.result);
      if (report == null ||
          report.equity.any(
            (point) => point.timeUtcMs.abs() > 8640000000000000,
          )) {
        return null;
      }
      return _cache[run] = (
        report: report,
        metrics: report.closeMetrics,
        monthlyRisk: report.monthlyRisk(run.revealed),
        equityRange: report.observedEquityRange,
        candles: run.revealed,
        symbol: run.symbol,
        timeframe: run.timeframe,
        ownerCoverage: run.ownerCoverage,
        companionRows: run.companionRows,
        compareHistoricalCloses: run.result.cursor['mode'] == 'historical',
      );
    } on FormatException {
      return null;
    } on TypeError {
      // A malformed receipt cannot produce a partial report.
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lanes = widget.lanes
        .where((lane) => lane.script.kind == PineLaneKind.strategy)
        .toList(growable: false);
    final selected =
        lanes.where((lane) => lane.script.id == _selectedId).firstOrNull ??
        lanes.firstOrNull;
    final verified = selected == null ? null : _verified(selected);
    String tr(String ar, String en) => _label(context, ar, en);
    final p = PreviewPalette.of(context);
    final type = Theme.of(context).textTheme;
    final tabs = [
      tr('نظرة عامة', 'Overview'),
      tr('حقوق الحساب', 'Equity'),
      tr('الصفقات والتنفيذات', 'Trades & fills'),
    ];
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: ColoredBox(
        color: p.surface,
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.onDismiss != null)
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 30,
                    height: 3,
                    decoration: BoxDecoration(
                      color: p.muted,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: PreviewHeading(
                        title: tr('مختبر الاستراتيجية', 'Strategy Tester'),
                        subtitle: tr(
                          'محاكاة محلية عند إغلاق الشموع، لا صفقات حقيقية.',
                          'Local candle-close simulation. No live trades.',
                        ),
                        size: PreviewHeadingSize.page,
                      ),
                    ),
                    PreviewAction(
                      key: const ValueKey('strategy-deep-backtest'),
                      label: tr(
                        'الاختبار التاريخي الموسّع',
                        'Deep Backtesting',
                      ),
                      icon: Icons.history,
                      onPressed: () => showPreviewDeepBacktest(
                        context,
                        driver: selected == null
                            ? null
                            : widget.deepDriverFor?.call(selected.script),
                        discoverDriver:
                            selected == null ||
                                widget.discoverDeepDriverFor == null
                            ? null
                            : (cancellation) => widget.discoverDeepDriverFor!(
                                selected.script,
                                cancellation,
                              ),
                        strategyTitle: selected?.script.title,
                        onVerified: widget.onDeepVerified,
                        reportAccess: selected == null ? null :
                            widget.reportAccessFor?.call(selected.script),
                      ),
                    ),
                    if (widget.onDismiss case final dismiss?)
                      PreviewAction(
                        label: tr('إغلاق النتائج', 'Close results'),
                        icon: Icons.close,
                        onPressed: dismiss,
                      ),
                  ],
                ),
              ),
              if (selected != null)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                  child: lanes.length > 1
                      ? _ResultControl(
                          key: const ValueKey('strategy-lane-picker'),
                          label: selected.script.title,
                          selected: false,
                          onPressed: () => _chooseStrategy(lanes, selected),
                        )
                      : Text(
                          selected.script.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: type.titleSmall?.copyWith(
                            color: p.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              if (verified != null)
                _ResultRail(
                  labels: tabs,
                  compactLabels: [
                    tr('ملخص', 'Stats'),
                    tr('الحقوق', 'Equity'),
                    tr('الصفقات', 'Trades'),
                  ],
                  selected: _page,
                  keyPrefix: 'strategy-view',
                  onSelected: (index) => setState(() => _page = index),
                ),
              Expanded(
                child: verified == null
                    ? ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          _Notice(
                            selected == null
                                ? tr(
                                    'لا توجد استراتيجية مُشغّلة على هذا الشارت.',
                                    'No strategy is running on this chart.',
                                  )
                                : tr(
                                    'لا توجد بيانات محاكاة مؤكدة للعرض.',
                                    'No confirmed simulation results to show.',
                                  ),
                          ),
                          if (widget.showAnnualResearch) const Ep40Ahv10Link(),
                        ],
                      )
                    : _ResultPages(
                        key: ObjectKey(verified.report),
                        report: verified,
                        showAnnualResearch: widget.showAnnualResearch && verified.compareHistoricalCloses,
                        selected: _page,
                        onLocateTradeCandle: selected != null &&
                                widget.onLocateTradeCandle != null
                            ? (candle) => widget.onLocateTradeCandle!((
                                  lane: selected, candle: candle,
                                ))
                            : null,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Geometry/paint is owned by the preview rather than Material's tab theme.
// Create data-heavy pages only when selected. Keep revisited pages mounted
// for scroll/scrub state; their animations are paused offstage.
class _ResultPages extends StatefulWidget {
  const _ResultPages({
    super.key,
    required this.report,
    required this.showAnnualResearch,
    required this.selected,
    this.onLocateTradeCandle,
  });

  final _VerifiedReport report;
  final bool showAnnualResearch;
  final int selected;
  final bool Function(PineChartCandle)? onLocateTradeCandle;

  @override
  State<_ResultPages> createState() => _ResultPagesState();
}

class _ResultPagesState extends State<_ResultPages> {
  final _visited = <int>{};

  @override
  void initState() {
    super.initState();
    _visited.add(widget.selected);
  }

  @override
  void didUpdateWidget(covariant _ResultPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visited.add(widget.selected);
  }

  Widget _page(int index) => switch (index) {
    0 => _Summary(widget.report, widget.showAnnualResearch),
    1 => _Equity(widget.report.report,
        compareHistoricalCloses: widget.report.compareHistoricalCloses),
    _ => _LedgerPane(
      report: widget.report.report,
      candles: widget.report.candles,
      onLocateTradeCandle: widget.onLocateTradeCandle,
    ),
  };

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (var i = 0; i < 3; i++)
        if (_visited.contains(i))
          Visibility(
            key: ValueKey(i),
            visible: i == widget.selected,
            maintainState: true,
            child: _page(i),
          ),
    ],
  );
}

final _railWordBoundary = RegExp(r'\s+');

class _ResultRail extends StatelessWidget {
  const _ResultRail({
    required this.labels,
    this.compactLabels,
    required this.selected,
    required this.keyPrefix,
    required this.onSelected,
  });
  final List<String> labels;
  final List<String>? compactLabels;
  final int selected;
  final String keyPrefix;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    assert(labels.isNotEmpty);
    assert(compactLabels == null || compactLabels!.length == labels.length);
    final p = PreviewPalette.of(context);
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final labelStyle = DefaultTextStyle.of(context).style.merge(
      const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );

    int requiredLines(List<String> captions, double room, {int? budget}) {
      final painter = TextPainter(
        textDirection: direction, textScaler: scaler, locale: locale, maxLines: budget,
      );
      try {
        var lines = 2;
        for (final caption in captions) {
          painter.text = TextSpan(text: caption, style: labelStyle);
          painter.layout(maxWidth: math.max(1.0, room));
          if (budget != null && painter.didExceedMaxLines) return budget + 1;
          lines = math.max(lines, painter.computeLineMetrics().length);
        }
        return lines;
      } finally {
        painter.dispose();
      }
    }

    bool fits(List<String> captions, double room) {
      if (room <= 0 || requiredLines(captions, room, budget: 2) > 2) {
        return false;
      }
      // Text can split a single long word across two lines without
      // reporting ellipsis. Prefer the compact caption or another row.
      final wordPainter = TextPainter(
        textDirection: direction, textScaler: scaler, locale: locale,
      );
      try {
        for (final caption in captions) {
          for (final word in caption.split(_railWordBoundary)) {
            if (word.isEmpty) continue;
            wordPainter.text = TextSpan(text: word, style: labelStyle);
            wordPainter.layout();
            if (wordPainter.width > room) return false;
          }
        }
        return true;
      } finally {
        wordPainter.dispose();
      }
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            var columns = labels.length;
            var labelsToShow = labels;
            var horizontalPadding = 10.0;
            final fitsFullRow = width / columns >= 44 &&
                fits(labels, width / columns - 2 * horizontalPadding);
            if (!fitsFullRow) {
              horizontalPadding = 4;
              labelsToShow = compactLabels ?? labels;
              while (columns > 1 &&
                  (width / columns < 44 ||
                      !fits(labelsToShow, width / columns - 2 * horizontalPadding))) {
                columns--;
              }
            }
            final controlWidth = width / columns;
            // At extreme text scaling a single column can require another
            // line. Preserve the whole label rather than clipping it.
            final lines = fitsFullRow ? 2 :
                requiredLines(labelsToShow, controlWidth - 2 * horizontalPadding);
            return Column(
              children: [
                for (var first = 0; first < labels.length; first += columns)
                  Row(
                    children: [
                      for (var i = first;
                          i < math.min(first + columns, labels.length);
                          i++)
                        SizedBox(
                          width: controlWidth,
                          child: _ResultControl(
                            key: ValueKey('$keyPrefix-$i'),
                            label: labels[i],
                            visibleLabel: labelsToShow[i],
                            horizontalPadding: horizontalPadding,
                            selected: selected == i,
                            labelLines: lines,
                            onPressed: () => onSelected(i),
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ResultControl extends StatelessWidget {
  const _ResultControl({
    super.key,
    required this.label,
    this.visibleLabel,
    this.horizontalPadding = 10,
    this.selected,
    this.labelLines = 1,
    required this.onPressed,
  });

  final String label;
  final String? visibleLabel;
  final double horizontalPadding;
  final bool? selected;
  final int labelLines;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => PreviewAction(
    label: label,
    visibleLabel: visibleLabel,
    horizontalPadding: horizontalPadding,
    showLabel: true,
    labelLines: labelLines,
    labelAlignment: TextAlign.center,
    flatSelection: labelLines > 1,
    tabIndicator: labelLines > 1,
    selected: selected,
    onPressed: onPressed,
  );
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    super.key,
    required this.title,
    required this.body,
    this.trailing,
    this.footer,
  });
  final Widget title, body;
  final Widget? trailing, footer;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final type = Theme.of(context).textTheme;
    final row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle.merge(
                  style: (type.titleSmall ?? const TextStyle()).copyWith(
                    color: p.ink,
                  ),
                  child: title,
                ),
                const SizedBox(height: 4),
                DefaultTextStyle.merge(
                  style: (type.bodySmall ?? const TextStyle()).copyWith(
                    color: p.muted,
                  ),
                  child: body,
                ),
              ],
            ),
          ),
          if (trailing case final value?) ...[
            const SizedBox(width: 10),
            Flexible(
              child: DefaultTextStyle.merge(
                style: (type.titleSmall ?? const TextStyle()).copyWith(
                  color: p.ink,
                ),
                child: value,
              ),
            ),
          ],
        ],
      );
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: footer == null ? row : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row,
          const SizedBox(height: 4),
          DefaultTextStyle.merge(
            style: (type.bodySmall ?? const TextStyle()).copyWith(color: p.muted),
            child: footer!,
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.layer,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(message, style: TextStyle(color: p.muted)),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary(this.verified, this.showAnnualResearch);
  final bool showAnnualResearch;
  final _VerifiedReport verified;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final report = verified.report;
    final metrics = verified.metrics;
    final owner = verified.ownerCoverage;
    final confirmedRows = report.equity.length;
    final finalPoint = report.equity.last;
    final fields = [
      (tr('حقوق الحساب', 'Equity'), finalPoint.equity),
      (tr('ربح المراكز المفتوحة', 'Open profit'), finalPoint.openProfit),
      (tr('الصفقات المغلقة', 'Closed trades'), '${report.closed.length}'),
      (tr('تنفيذات الأوامر', 'Order fills'), '${report.fills.length}'),
      (
        tr('رابحة / خاسرة / متعادلة', 'Won / lost / flat'),
        '${metrics.wins} / ${metrics.losses} / ${metrics.flat}',
      ),
      (
        tr('نسبة الصفقات الرابحة', 'Winning trades %'),
        metrics.winRatePercent == null
            ? '—'
            : '${metrics.winRatePercent!.toStringAsFixed(2)}%',
      ),
      (
        tr('معامل الربح الصافي للصفقات', 'Closed-trade net profit factor'),
        metrics.netProfitFactor == null
            ? '—'
            : _metric(metrics.netProfitFactor!),
      ),
      (
        tr('أقصى تراجع عند الإغلاق', 'Maximum close drawdown'),
        _metric(metrics.amount),
      ),
      if (metrics.percent case final percent?)
        (
          tr('أقصى نسبة تراجع عند الإغلاق', 'Maximum close drawdown %'),
          '${_metric(percent)}%',
        ),
    ];
    final theme = Theme.of(context);
    final p = PreviewPalette.of(context);
    return ListView(
      key: const Key('strategy-overview-scroll'),
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          key: const ValueKey('strategy-verified-overview'),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: p.accent, width: 3),
              bottom: BorderSide(color: p.line),
            ),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 2, 6, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sourceText(
                '${verified.symbol} · ${verified.timeframe}',
                style: theme.textTheme.labelMedium?.copyWith(color: p.muted),
              ),
              const SizedBox(height: 6),
              Text(
                tr('صافي الربح المحقق', 'Realized net profit'),
                style: theme.textTheme.labelLarge?.copyWith(color: p.muted),
              ),
              _sourceText(
                finalPoint.netProfit,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: _pnlColor(context, finalPoint.netProfit),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                owner == null
                    ? tr(
                        'محاكاة · $confirmedRows شمعة مؤكدة',
                        'Simulation · $confirmedRows confirmed closes',
                      )
                    : tr(
                        'معاينة الملف · $confirmedRows من ${owner.chartRows} شمعة مؤكدة',
                        'Local preview · $confirmedRows of ${owner.chartRows} confirmed closes',
                      ),
                key: const ValueKey('strategy-preview-coverage'),
                style: theme.textTheme.labelSmall?.copyWith(color: p.muted),
              ),
              if (owner != null && owner.companionRows != 0)
                Text(
                  tr(
                    'شموع التغذيات التكميلية المستخدمة: ${verified.companionRows} من ${owner.companionRows}',
                    'Companion candles admitted: ${verified.companionRows} of ${owner.companionRows}',
                  ),
                  key: const ValueKey('strategy-companion-coverage'),
                  style: theme.textTheme.labelSmall?.copyWith(color: p.muted),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _MetricCell(
                label: tr('أدنى حقوق حساب', 'Lowest equity'),
                value: verified.equityRange.low,
                key: const ValueKey('strategy-low-equity'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MetricCell(
                label: tr('أعلى حقوق حساب', 'Highest equity'),
                value: verified.equityRange.high,
                key: const ValueKey('strategy-high-equity'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final columns = width >= 740
                ? 3
                : width >= 300
                ? 2
                : 1;
            final tile = (width - 8 * (columns - 1)) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, value) in fields)
                  SizedBox(
                    width: tile,
                    child: _MetricCell(
                      label: label,
                      value: value,
                      horizontal: columns == 1,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        PreviewRow(
          key: const Key('strategy-direction-breakdown'),
          title: tr('نتائج الصفقات حسب الاتجاه', 'Trade results by direction'),
          subtitle: tr('الكل والشراء والبيع على الصفقات المغلقة المؤكدة',
              'All, long and short confirmed closed trades'),
          onTap: () => showPreviewPanel<void>(
            context,
            tr('نتائج الصفقات حسب الاتجاه', 'Trade results by direction'),
            _DirectionBreakdown(report.directionBreakdown),
            fitContent: true,
          ),
        ),
        const SizedBox(height: 10),
        PreviewRow(
          key: const Key('strategy-monthly-risk'),
          title: tr('العائد المعدّل بالمخاطر', 'Risk-adjusted returns'),
          subtitle: verified.monthlyRisk != null
              ? tr('${verified.monthlyRisk!.count} أشهر UTC مكتملة', '${verified.monthlyRisk!.count} complete UTC months')
              : tr('تحتاج إلى شهرين مكتملين ومتتاليين', 'Requires two complete, consecutive months'),
          onTap: () => showPreviewPanel<void>(
            context,
            tr('العائد المعدّل بالمخاطر', 'Risk-adjusted returns'),
            PreviewMonthlyRiskDetails(verified.monthlyRisk),
            fitContent: true,
          ),
        ),
        const SizedBox(height: 10),
        PreviewRow(
          key: const Key('strategy-closed-trade-performance'),
          title: tr('متوسطات الصفقات المغلقة', 'Closed-trade averages'),
          subtitle: tr('صافي النتائج المؤكدة بعد الرسوم',
              'Confirmed net results after fees'),
          onTap: () => showPreviewPanel<void>(
            context,
            tr('متوسطات الصفقات المغلقة', 'Closed-trade averages'),
            _ClosedTradePerformance(report.closedTradePerformance),
            fitContent: true,
          ),
        ),
        const SizedBox(height: 10),
        PreviewRow(
          key: const Key('strategy-close-exposure'),
          title: tr('المراكز عند الإغلاقات المرصودة', 'Positions at observed closes'),
          subtitle: tr('حجم المركز بعد التنفيذ، وليس مدة بقائه مفتوحًا',
              'Post-fill position size, not time in market'),
          onTap: () => showPreviewPanel<void>(
            context,
            tr('المراكز عند الإغلاقات المرصودة', 'Positions at observed closes'),
            _CloseExposure(report.closeExposure),
            fitContent: true,
          ),
        ),
        if (showAnnualResearch) const Ep40Ahv10Link(),
        const SizedBox(height: 12),
        Text(
          tr(
            'التراجع محسوب من أول إغلاق مرصود حتى موضع العرض، ولا يمثل تراجعًا داخل الشمعة. الشرطة تعني أن المقياس غير متاح.',
            'Drawdown starts at the first observed close in this view. It does not measure intrabar drawdown. A dash means unavailable.',
          ),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _CloseExposure extends StatelessWidget {
  const _CloseExposure(this.metrics);
  final PineCloseExposure? metrics;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final m = metrics;
    final exposed = m == null ? null : m.longCloses + m.shortCloses;
    final observed = m == null ? null : m.longCloses + m.shortCloses + m.flatCloses;
    String count(int? n) => n?.toString() ?? '—';
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 12),
      child: Column(
        key: const Key('strategy-close-exposure-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _MetricCell(
            key: const Key('strategy-close-exposure-coverage'),
            label: tr('إغلاقات بمركز مفتوح من الإغلاقات المرصودة',
                'Exposed closes / observed closes'),
            value: m == null ? '—' : '$exposed / $observed',
          ),
          _MetricCell(label: tr('مركز شراء', 'Long'),
              value: count(m?.longCloses)),
          _MetricCell(label: tr('مركز بيع', 'Short'),
              value: count(m?.shortCloses)),
          _MetricCell(label: tr('بلا مركز', 'Flat'),
              value: count(m?.flatCloses)),
          const SizedBox(height: 10),
          Text(
            m == null
                ? tr('حجم المركز غير متاح في بعض سجلات الإغلاق.',
                    'Position size is unavailable in some close receipts.')
                : tr('يُحصى المركز بعد التنفيذ عند كل إغلاق مؤكد. لا تُحتسب الفجوات أو مدة المركز داخل الشمعة.',
                    'One post-fill sample per confirmed close. Gaps and intrabar holding durations are not counted.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ClosedTradePerformance extends StatelessWidget {
  const _ClosedTradePerformance(this.metrics);
  final PineClosedTradePerformance? metrics;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 12),
      child: Column(
        key: const Key('strategy-closed-trade-average-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _MetricCell(
            key: const Key('strategy-closed-average-win'),
            label: tr('متوسط صافي الصفقة الرابحة', 'Average net win'),
            value: metrics?.averageNetWin ?? '—',
          ),
          _MetricCell(
            key: const Key('strategy-closed-average-loss'),
            label: tr('متوسط صافي الصفقة الخاسرة', 'Average net loss'),
            value: metrics?.averageNetLoss ?? '—',
          ),
          _MetricCell(
            key: const Key('strategy-closed-expectancy'),
            label: tr('متوسط الصافي لكل صفقة مغلقة',
                'Net expectancy per closed trade'),
            value: metrics?.netPerClosedTrade ?? '—',
          ),
          const SizedBox(height: 14),
          Text(
            tr(
              'القيم بعملة الحساب وبعد الرسوم. الصفقات المحايدة تدخل في متوسط كل الصفقات فقط. الشرطة تعني أن المتوسط غير متاح.',
              'Account-currency amounts after fees. Flat trades count only in the all-trades average. A dash means the average is unavailable.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _DirectionBreakdown extends StatefulWidget {
  const _DirectionBreakdown(this.stats);
  final PineTradeDirectionBreakdown? stats;

  @override
  State<_DirectionBreakdown> createState() => _DirectionBreakdownState();
}

class _DirectionBreakdownState extends State<_DirectionBreakdown> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final p = PreviewPalette.of(context);
    final stats = widget.stats;
    if (stats == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: _Notice(tr('لا يتوفر اتجاه موثّق لكل صفقة في هذا التقرير.',
            'Verified direction is unavailable for one or more trades.')),
      );
    }
    final result = [stats.all, stats.longs, stats.shorts][_page];
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResultRail(
            labels: [tr('الكل', 'All'), tr('شراء', 'Long'), tr('بيع', 'Short')],
            selected: _page,
            keyPrefix: 'strategy-direction',
            onSelected: (index) => setState(() => _page = index),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tr('صفقات المحاكاة المغلقة فقط، بعد العمولات.',
                'Closed simulation trades only, after commissions.'),
              style: TextStyle(color: p.muted),
            ),
          ),
          if (result.count == 0)
            _Notice(tr('لا توجد صفقات مغلقة في هذه الفئة.',
                'There are no closed trades in this group.'))
          else ...[
            for (final (key, label, value) in [
              ('net', tr('صافي الربح والخسارة', 'Net P&L'), result.net),
              ('count', tr('عدد الصفقات', 'Trades'), '${result.count}'),
              ('outcomes', tr('رابحة / خاسرة / متعادلة', 'Won / lost / flat'),
                  '${result.wins} / ${result.losses} / ${result.flat}'),
              ('win', tr('صافي الصفقات الرابحة', 'Winning trades net'), result.winningNet),
              ('loss', tr('خسارة الصفقات الخاسرة', 'Losing trades net loss'), result.losingNet),
              ('factor', tr('معامل الربح الصافي', 'Net profit factor'),
                  result.profitFactor == null ? '—' : _metric(result.profitFactor!)),
            ])
              _MetricCell(key: ValueKey('strategy-direction-$key'),
                  label: label, value: value, horizontal: true),
          ],
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    super.key,
    required this.label,
    required this.value,
    this.horizontal = false,
  });
  final String label, value;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final type = Theme.of(context).textTheme;
    final caption = Text(
      label,
      style: type.labelMedium?.copyWith(color: p.muted),
    );
    final number = _sourceText(
      value,
      style: type.titleSmall?.copyWith(
        color: p.ink,
        fontWeight: FontWeight.w600,
      ),
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.line)),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(0, 7, 0, 4),
      child: horizontal
          ? Row(
              children: [
                Expanded(flex: 3, child: caption),
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: number,
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [caption, const SizedBox(height: 4), number],
            ),
    );
  }
}

const _equityPlotInset = 8.0;

class _Equity extends StatefulWidget {
  const _Equity(this.report, {required this.compareHistoricalCloses});
  final PineStrategyReport report;
  final bool compareHistoricalCloses;
  List<PineEquityPoint> get points => report.equity;

  @override
  State<_Equity> createState() => _EquityState();
}

class _EquityState extends State<_Equity> {
  int? _selected;
  int? _reference;
  bool _drawdown = false;
  late _EquityGeometry _equityGeometry = _EquityGeometry.from(points);
  _EquityGeometry? _drawdownGeometry;
  _EquityGeometry get _geometry => _drawdown
      ? _drawdownGeometry ??= _EquityGeometry.from(
          points,
          values: widget.report.closeDrawdownAmounts
              .map((amount) => -amount)
              .toList(),
        )
      : _equityGeometry;
  List<PineEquityPoint> get points => widget.points;

  @override
  void didUpdateWidget(covariant _Equity oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Do not keep a selection when Replay changes the confirmed prefix.
    if (!identical(oldWidget.points, points)) {
      _selected = null;
      _reference = null;
      _drawdown = false;
      _equityGeometry = _EquityGeometry.from(points);
      _drawdownGeometry = null;
    }
  }

  void _select(int index) {
    if (_selected == index) return;
    setState(() => _selected = index);
  }

  void _seekPlot(double x, double width) {
    if (width <= 2 * _equityPlotInset) return;
    final fraction = ((x - _equityPlotInset) / (width - 2 * _equityPlotInset))
        .clamp(0.0, 1.0);
    final start = points.first.timeUtcMs;
    final target = (points.last.timeUtcMs - start) * fraction;
    // Select an actual observed close in UTC time, not an interpolated
    // value, and not an ordinal slot (market/session gaps can be unequal).
    var low = 0;
    var high = points.length - 1;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (points[middle].timeUtcMs - start < target) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final after = points[low].timeUtcMs - start;
    final before = low == 0 ? after : points[low - 1].timeUtcMs - start;
    _select(low > 0 && target - before <= after - target ? low - 1 : low);
  }

  String _utc(int ms) {
    final value = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return value
        .toIso8601String()
        .replaceFirst('T', ' ')
        .replaceFirst('Z', ' UTC');
  }

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final theme = Theme.of(context);
    final p = PreviewPalette.of(context);
    final index = _selected;
    final selected = index == null ? null : points[index];
    final pin = widget.compareHistoricalCloses ? _reference : null;
    final reference = pin == null ? null : points[pin];
    final comparison = index == null || pin == null
        ? null : widget.report.compareObservedCloses(pin, index);
    final geometry = _geometry;
    final traceColor = _drawdown ? _pnlColor(context, '-1') : p.accent;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _ResultRail(
          labels: [
            tr('حقوق الحساب', 'Equity'),
            tr('التراجع عند الإغلاق', 'Close drawdown'),
          ],
          selected: _drawdown ? 1 : 0,
          keyPrefix: 'strategy-curve',
          onSelected: (view) => setState(() => _drawdown = view == 1),
        ),
        const SizedBox(height: 8),
        Text(
          _drawdown
              ? tr('التراجع من القمة المرصودة', 'Drawdown from observed peak')
              : tr('منحنى حقوق الحساب عند الإغلاق', 'Equity at candle close'),
          style: theme.textTheme.titleMedium,
        ),
        Text(
          tr(
            'نقاط الإغلاق المؤكدة: ${points.length}',
            'Confirmed closes: ${points.length}',
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: _drawdown
              ? tr(
                  'منحنى التراجع عند الإغلاق',
                  'Confirmed close drawdown curve',
                )
              : tr(
                  'منحنى حقوق الحساب عند إغلاق الشمعة',
                  'Confirmed candle-close equity curve',
                ),
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              key: const ValueKey('strategy-equity-gesture'),
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTapUp: (details) =>
                  _seekPlot(details.localPosition.dx, box.maxWidth),
              onHorizontalDragStart: (details) =>
                  _seekPlot(details.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (details) =>
                  _seekPlot(details.localPosition.dx, box.maxWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.layer,
                  border: Border.all(color: p.line),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 178,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        key: const ValueKey('strategy-equity-trace'),
                        child: CustomPaint(
                          painter: _EquityTrace(geometry, traceColor, p.line),
                        ),
                      ),
                      // Keep the composited layer present even when empty;
                      // first selection must not change the trace's layer tree.
                      IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('strategy-equity-marker'),
                            painter: _EquityMarker(
                              geometry, traceColor, p.ink, index, pin,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            _ResultControl(
              key: const ValueKey('strategy-equity-previous'),
              label: tr('الإغلاق السابق', 'Previous close'),
              onPressed: index == 0
                  ? null
                  : () =>
                        _select(index == null ? points.length - 1 : index - 1),
            ),
            _ResultControl(
              key: const ValueKey('strategy-equity-next'),
              label: tr('الإغلاق التالي', 'Next close'),
              onPressed: index == points.length - 1
                  ? null
                  : () => _select(index == null ? 0 : index + 1),
            ),
          ],
        ),
        if (selected != null)
          Semantics(
            container: true,
            liveRegion: true,
            child: _ResultTile(
              key: const ValueKey('strategy-equity-sample'),
              title: Text(tr('الإغلاق المحدد', 'Selected close')),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sourceText(_utc(selected.timeUtcMs)),
                  Text(
                    "${tr('صافي الربح المحقق', 'Realized net profit')}: "
                    "\u2066${selected.netProfit}\u2069",
                  ),
                  Text(
                    "${tr('ربح المراكز المفتوحة', 'Open profit')}: "
                    "\u2066${selected.openProfit}\u2069",
                  ),
                ],
              ),
              trailing: _sourceText(
                _drawdown
                    ? _metric(geometry.values[index!].abs())
                    : selected.equity,
              ),
            ),
          ),
        if (selected != null && widget.compareHistoricalCloses && points.length > 1)
          Wrap(
            spacing: 8,
            children: [
              _ResultControl(
                key: const ValueKey('strategy-equity-set-reference'),
                label: tr('تثبيت الإغلاق مرجعًا للمقارنة', 'Pin close as comparison reference'),
                visibleLabel: tr('تثبيت مرجع', 'Pin reference'),
                onPressed: pin == index ? null : () => setState(() {
                  _reference = index;
                }),
              ),
              if (reference != null)
                _ResultControl(
                  key: const ValueKey('strategy-equity-clear-reference'),
                  label: tr('إزالة مرجع المقارنة', 'Clear comparison reference'),
                  visibleLabel: tr('إزالة المرجع', 'Clear reference'),
                  onPressed: () => setState(() => _reference = null),
                ),
            ],
          ),
        if (reference != null)
          _ResultTile(
            key: const ValueKey('strategy-equity-close-comparison'),
            title: Text(tr('مقارنة إغلاقين مرصودين', 'Compare observed closes')),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('إغلاق المرجع', 'Reference close')),
                _sourceText(_utc(reference.timeUtcMs)),
                _sourceText(reference.equity),
                if (selected != null && pin != index) ...[
                  Text(tr('الإغلاق المحدد', 'Selected close')),
                  _sourceText(_utc(selected.timeUtcMs)),
                  _sourceText(selected.equity),
                ],
                if (pin == index)
                  Text(tr('اختر إغلاقًا آخر للمقارنة.', 'Select another close to compare.'))
                else if (comparison == null)
                  Text(tr('تعذّر مقارنة القيم المؤكدة.', 'The confirmed values cannot be compared.'))
                else ...[
                  Text(tr('المحدد ناقص المرجع · فرق القيم فقط',
                          'Selected minus reference · value differences only')),
                  for (final (id, title, amount) in [
                    ('equity', tr('فرق حقوق الحساب', 'Equity difference'), comparison.equity),
                    ('net', tr('فرق الربح المحقق', 'Realized profit difference'), comparison.netProfit),
                    ('open', tr('فرق الربح المفتوح', 'Open profit difference'), comparison.openProfit),
                  ])
                    KeyedSubtree(
                      key: ValueKey('strategy-equity-close-delta-$id'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title),
                          _sourceText(amount),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        _ResultTile(
          title: Text(tr('أول إغلاق مرصود', 'First observed close')),
          body: _sourceText(_utc(points.first.timeUtcMs)),
          trailing: _sourceText(points.first.equity),
        ),
        _ResultTile(
          title: Text(tr('آخر إغلاق مرصود', 'Latest observed close')),
          body: _sourceText(_utc(points.last.timeUtcMs)),
          trailing: _sourceText(points.last.equity),
        ),
      ],
    );
  }
}

class _ExecutionCostsPane extends StatefulWidget {
  const _ExecutionCostsPane({required this.report, required this.header});
  final PineStrategyReport report;
  final Widget header;

  @override
  State<_ExecutionCostsPane> createState() => _ExecutionCostsPaneState();
}

class _ExecutionCostsPaneState extends State<_ExecutionCostsPane> {
  late final _audit = widget.report.executionCostAudit;
  int _group = 0;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final p = PreviewPalette.of(context);
    final audit = _audit;
    final selected = switch (_group) {
      1 => audit?.buys,
      2 => audit?.sells,
      _ => audit?.all,
    };
    final allocated = audit?.closedAllocation;
    final first = widget.report.equity.first.timeUtcMs;
    final last = widget.report.equity.last.timeUtcMs;
    String utc(int stamp) {
      final iso = DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true)
          .toIso8601String();
      return '${iso.split('.').first.replaceFirst('T', ' ')} UTC';
    }

    Widget value(String key, String label, String amount) => _MetricCell(
          label: label,
          value: amount,
          horizontal: true,
          key: ValueKey(key),
        );
    return ListView(
      key: const ValueKey('strategy-fees-scroll'),
      padding: const EdgeInsets.all(16),
      children: [
        widget.header,
        const SizedBox(height: 10),
        Text(tr('تدقيق عمولات التنفيذ', 'Execution fee audit'),
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        _sourceText('${utc(first)}\n${utc(last)}',
            style: TextStyle(color: p.muted)),
        if (audit == null)
          _Notice(tr('لا توجد إيصالات عمولة صالحة لهذا النطاق.',
              'No valid fee receipts for this window.'))
        else ...[
          if (audit.buys != null)
            _ResultRail(
              labels: [tr('الكل', 'All'), tr('شراء', 'Buy'), tr('بيع', 'Sell')],
              selected: _group,
              keyPrefix: 'strategy-fees-group',
              onSelected: (group) => setState(() => _group = group),
            )
          else
            _Notice(tr('اتجاهات بعض التنفيذات غير متاحة؛ يظهر الإجمالي فقط.',
                'Some fill sides are unavailable; only the total is shown.')),
          if (selected != null) ...[
            value('strategy-fees-paid',
                tr('عمولات التنفيذ المسددة', 'Paid fill fees'), selected.fees),
            value(
                'strategy-fees-fills',
                tr('التنفيذات في النطاق', 'Fills in this scope'),
                '${selected.count}'),
            value(
                'strategy-fees-nonzero',
                tr('تنفيذات بعمولة غير صفرية', 'Fills with a fee'),
                '${selected.feeBearing}'),
          ],
          const SizedBox(height: 12),
          Text(
              tr('عمولات كل الصفقات المغلقة',
                  'Fees allocated to all closed trades'),
              style: Theme.of(context).textTheme.titleMedium),
          if (allocated == null)
            _Notice(tr('تخصيص العمولات غير متاح في بعض الإيصالات.',
                'Fee allocation is unavailable in some receipts.'))
          else ...[
            value('strategy-fees-closes',
                tr('الصفقات المغلقة', 'Closed trades'), '${allocated.count}'),
            value('strategy-fees-entry', tr('عمولة الدخول', 'Entry allocation'),
                allocated.entryFees),
            value('strategy-fees-exit', tr('عمولة الخروج', 'Exit allocation'),
                allocated.exitFees),
            value(
                'strategy-fees-combined',
                tr('إجمالي العمولة المخصصة', 'Total allocated fees'),
                allocated.combinedFees),
          ],
          const SizedBox(height: 9),
          Text(
              tr('التخصيص ليس رسومًا إضافية. لا يُستنتج الانزلاق السعري من الأسعار المنفذة.',
                  'Allocation is not an additional charge. Slippage is not inferred from fill prices.'),
              style: TextStyle(color: p.muted)),
        ],
      ],
    );
  }
}

/// Receipt-backed candidates, not a fill-to-trade allocation. Reversals may
/// open a new position and close the old trade in a single opposite-side entry.
@visibleForTesting
bool preview34IsTradeFillCandidate(
  Map<String, Object?> trade,
  Map<String, Object?> fill,
) {
  final entrySide = switch (trade['direction']) {
    'long' => 'buy',
    'short' => 'sell',
    _ => null,
  };
  if (entrySide == null) return false;
  final side = fill['side'];
  final bar = fill['filled_bar'];
  final id = fill['order_id'];
  if (id is! String || id.isEmpty || bar is! int) return false;
  return (bar == trade['entry_bar'] &&
          id == trade['entry_id'] &&
          side == entrySide &&
          fill['action'] == 'entry') ||
      (bar == trade['exit_bar'] &&
          id == trade['exit_id'] &&
          side == (entrySide == 'buy' ? 'sell' : 'buy'));
}

class _ExitDaysPanel extends StatefulWidget {
  const _ExitDaysPanel({required this.initial});
  final PineLedgerExitDays initial;

  @override
  State<_ExitDaysPanel> createState() => _ExitDaysPanelState();
}

class _ExitDaysPanelState extends State<_ExitDaysPanel> {
  late final _first = TextEditingController(text: widget.initial.first);
  late final _last = TextEditingController(text: widget.initial.last);
  bool _invalid = false;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    super.dispose();
  }

  void _apply() {
    if (ModalRoute.of(context)?.isCurrent != true ||
        !_first.value.composing.isCollapsed ||
        !_last.value.composing.isCollapsed) return;
    try {
      Navigator.of(context).pop(PineLedgerExitDays.parse(_first.text, _last.text));
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    Widget date(
      String id, TextEditingController controller, String label,
      TextInputAction action,
    ) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        key: ValueKey('strategy-exit-days-$id'),
        controller: controller,
        textDirection: TextDirection.ltr,
        enableIMEPersonalizedLearning: false,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: action,
        decoration: previewFieldDecoration(context, label: label)
            .copyWith(hintText: 'YYYY-MM-DD'),
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        onSubmitted: action == TextInputAction.done ? (_) => _apply() : null,
      ),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr(
            'يُحسب اليوم من افتتاح شمعة الخروج، لا من وقت تنفيذ داخل الشمعة. اترك أي حد فارغًا لفتحه.',
            'Dates use the exit candle open, not an intrabar fill time. Leave either bound blank to open it.',
          )),
          date('from', _first, tr('من تاريخ شامل', 'From date, inclusive'),
              TextInputAction.next),
          date('through', _last, tr('إلى تاريخ شامل', 'Through date, inclusive'),
              TextInputAction.done),
          if (_invalid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('أدخل تاريخًا صالحًا بالصيغة YYYY-MM-DD ومرتّبًا زمنيًا.',
                    'Enter valid YYYY-MM-DD dates in chronological order.'),
                key: const Key('strategy-exit-days-invalid'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          PreviewAction(
            key: const Key('strategy-exit-days-apply'),
            label: tr('تطبيق نطاق التاريخ', 'Apply date range'),
            showLabel: true,
            onPressed: _apply,
          ),
        ],
      ),
    );
  }
}

class _LedgerPane extends StatefulWidget {
  const _LedgerPane({
    required this.report,
    required this.candles,
    this.onLocateTradeCandle,
  });
  final PineStrategyReport report;
  final List<PineChartCandle> candles;
  final bool Function(PineChartCandle)? onLocateTradeCandle;

  @override
  State<_LedgerPane> createState() => _LedgerPaneState();
}

typedef _LedgerView = ({
  TextEditingValue search,
  int filter,
  int page,
  int? expandedRow,
  bool newestFirst,
});

class _LedgerPaneState extends State<_LedgerPane> {
  static const pageSize = 20;
  bool _closed = true;
  bool _showCosts = false;
  bool _newestFirst = true;
  int _page = 0;
  int? _expandedRow;
  int? _rejectedCandleFocus;
  int _filter = 0;
  PineClosedLedgerDirection _direction = PineClosedLedgerDirection.all;
  PineLedgerExitDays _exitDays = const PineLedgerExitDays.all();
  final _orderSearch = TextEditingController();
  _LedgerView? _closedView;
  _LedgerView? _fillsView;
  ({Map<String, Object?> trade, int row})? _fillTrace;
  bool _allTraceCandles = false;
  int _pageEpoch = 0;

  @override
  void dispose() {
    _orderSearch.dispose();
    super.dispose();
  }

  bool _accepts(Map<String, Object?> row, String query) {
    if (_fillTrace case final trace?) {
      final candle = row['filled_bar'];
      if (candle != trace.trade['entry_bar'] &&
          candle != trace.trade['exit_bar']) {
        return false;
      }
      if (!_allTraceCandles && !preview34IsTradeFillCandidate(trace.trade, row)) {
        return false;
      }
    } else if (query.isNotEmpty) {
      final ids = _closed ? [row['entry_id'], row['exit_id']] : [row['order_id']];
      if (!ids.whereType<String>().any((id) => id.toLowerCase().contains(query))) {
        return false;
      }
    }
    if (_closed) {
      if (_exitDays.restricted) {
        final exit = row['exit_bar'];
        if (exit is! int || exit < 0 || exit >= widget.candles.length) {
          return false;
        }
        final candle = widget.candles[exit];
        if (!candle.confirmed || !_exitDays.contains(candle.openUtcMs)) {
          return false;
        }
      }
      return matchesPineClosedLedgerRow(
        row,
        direction: _direction,
        outcome: PineClosedLedgerOutcome.values[_filter],
      );
    }
    return _filter == 0 || row['side'] == (_filter == 1 ? 'buy' : 'sell');
  }

  String _directionLabel(
    BuildContext context,
    PineClosedLedgerDirection direction,
  ) => switch (direction) {
    PineClosedLedgerDirection.all => _label(context, 'الكل', 'All'),
    PineClosedLedgerDirection.long => _label(context, 'شراء', 'Long'),
    PineClosedLedgerDirection.short => _label(context, 'بيع', 'Short'),
  };

  Future<void> _chooseDirection() async {
    FocusScope.of(context).unfocus();
    final report = widget.report;
    final selected = await showPreviewPanel<PineClosedLedgerDirection>(
      context,
      _label(context, 'اتجاه الصفقات المغلقة', 'Closed trade direction'),
      Builder(builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final direction in PineClosedLedgerDirection.values)
            _ResultControl(
              key: ValueKey('strategy-ledger-side-${direction.name}'),
              label: _directionLabel(sheet, direction),
              selected: direction == _direction,
              onPressed: () => Navigator.of(sheet).pop(direction),
            ),
        ],
      )),
      fitContent: true,
    );
    if (!mounted || !identical(widget.report, report) || !_closed ||
        selected == null || selected == _direction) return;
    setState(() {
      _direction = selected;
      _page = 0;
      _expandedRow = null;
    });
  }

  Future<void> _chooseExitDays() async {
    if (!_closed || ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    final report = widget.report;
    final candles = widget.candles;
    final days = await showPreviewPanel<PineLedgerExitDays>(
      context,
      _label(context, 'تاريخ شمعة الخروج · UTC', 'Exit candle dates · UTC'),
      _ExitDaysPanel(initial: _exitDays),
      fitContent: true,
    );
    if (!mounted || !_closed || days == null ||
        !identical(widget.report, report) || !identical(widget.candles, candles) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _exitDays = days;
      _page = 0;
      _expandedRow = null;
      _rejectedCandleFocus = null;
    });
  }

  void _clearClosedFilters() {
    if (!_closed) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _direction = PineClosedLedgerDirection.all;
      _exitDays = const PineLedgerExitDays.all();
      _orderSearch.clear();
      _filter = _page = 0;
      _expandedRow = null;
    });
  }

  _LedgerView _view({int? openedRow}) => (
    search: _orderSearch.value.copyWith(composing: TextRange.empty),
    filter: _filter,
    page: _page,
    expandedRow: openedRow ?? _expandedRow,
    newestFirst: _newestFirst,
  );

  void _restore(_LedgerView? saved) {
    _orderSearch.value = saved?.search ?? const TextEditingValue();
    _filter = saved?.filter ?? 0;
    _page = saved?.page ?? 0;
    _expandedRow = saved?.expandedRow;
    _newestFirst = saved?.newestFirst ?? true;
    _rejectedCandleFocus = null;
  }

  void _select(bool closed) {
    if (_closed == closed && _fillTrace == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      if (_fillTrace == null) {
        if (_closed) {
          _closedView = _view();
        } else {
          _fillsView = _view();
        }
      }
      _closed = closed;
      _fillTrace = null;
      _restore(closed ? _closedView : _fillsView);
    });
  }

  void _trace(Map<String, Object?> row, int index) {
    FocusScope.of(context).unfocus();
    setState(() {
      _closedView = _view(openedRow: index);
      _fillTrace = (trade: row, row: index);
      _allTraceCandles = false;
      _closed = false;
      _orderSearch.clear();
      _filter = _page = 0;
      _expandedRow = null;
      _rejectedCandleFocus = null;
    });
  }

  Future<void> _copyPage(
    bool closed,
    List<({int rowNumber, Map<String, Object?> receipt})> page,
  ) async {
    String label(String ar, String en) => _label(context, ar, en);
    final accepted = label('نُسخت هذه الصفحة إلى الحافظة.',
        'This page was copied to the clipboard.');
    final failed = label('تعذّر نسخ صفحة السجل.', 'Could not copy this ledger page.');
    String outcome;
    try {
      final csv = PineStrategyLedgerCsv.page(
        closedTrades: closed, rows: page,
        candleOpenUtcMs: [for (final candle in widget.candles) candle.openUtcMs],
      );
      await Clipboard.setData(ClipboardData(text: csv));
      outcome = accepted;
    } on Object {
      outcome = failed;
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(outcome)),
      );
    }
  }

  Widget _kindRail(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    return _ResultRail(
      labels: [
        tr('الصفقات المغلقة', 'Closed trades'),
        tr('تنفيذات الأوامر', 'Order fills'),
        tr('العمولات', 'Fees'),
      ],
      compactLabels: [
        tr('مغلقة', 'Closed'),
        tr('تنفيذات', 'Fills'),
        tr('رسوم', 'Fees'),
      ],
      selected: _showCosts
          ? 2
          : _closed
              ? 0
              : 1,
      keyPrefix: 'strategy-ledger-kind',
      onSelected: (i) {
        if (i == 2) {
          FocusScope.of(context).unfocus();
          setState(() => _showCosts = true);
          return;
        }
        if (_showCosts) setState(() => _showCosts = false);
        _select(i == 0);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    if (_showCosts) {
      return _ExecutionCostsPane(report: widget.report, header: _kindRail(context));
    }
    final rows = _closed ? widget.report.closed : widget.report.fills;
    final query = _orderSearch.text.trim().toLowerCase();
    final trace = _fillTrace;
    final indices = [
      for (var offset = 0; offset < rows.length; offset++)
        if (_accepts(rows[_newestFirst ? rows.length - 1 - offset : offset], query))
          _newestFirst ? rows.length - 1 - offset : offset,
    ];
    final count = indices.length;
    final closedFiltersActive = _closed &&
        (_direction != PineClosedLedgerDirection.all || _filter != 0 ||
            query.isNotEmpty || _exitDays.restricted);
    final visiblePage = count == 0 ? 0 : math.min(_page, (count - 1) ~/ pageSize);
    final start = visiblePage * pageSize;
    final end = math.min(count, start + pageSize);
    return ListView(
      key: ValueKey(('strategy-ledger', _closed, _filter, _newestFirst,
          _pageEpoch, _closed ? _direction : null,
          _closed ? _exitDays.first : null, _closed ? _exitDays.last : null,
          trace?.row, trace != null && _allTraceCandles)),
      padding: const EdgeInsets.all(16),
      children: [
        _kindRail(context),
        if (_closed && rows.isNotEmpty) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              tr('الصفقات المطابقة: $count من ${rows.length} مؤكدة',
                  'Matching trades: $count of ${rows.length} confirmed'),
              key: const ValueKey('strategy-ledger-closed-scope'),
            ),
          ),
          if (widget.report.closedWithoutDirection > 0)
            Text(tr(
              'اتجاه غير مسجل: ${widget.report.closedWithoutDirection}. يظهر عند اختيار الكل.',
              'Direction not recorded: ${widget.report.closedWithoutDirection}. Included in All.',
            )),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PreviewAction(
                  key: const ValueKey('strategy-ledger-direction'),
                  label: tr('الاتجاه: ${_directionLabel(context, _direction)}',
                      'Direction: ${_directionLabel(context, _direction)}'),
                  showLabel: true,
                  labelLines: 2,
                  icon: Icons.tune,
                  onPressed: _chooseDirection,
                ),
                PreviewAction(
                  key: const ValueKey('strategy-ledger-exit-days'),
                  label: tr('تصفية بتاريخ شمعة الخروج بتوقيت UTC',
                      'Filter by exit candle date in UTC'),
                  icon: Icons.date_range,
                  selected: _exitDays.restricted,
                  onPressed: _chooseExitDays,
                ),
                if (closedFiltersActive)
                  PreviewAction(
                    key: const ValueKey('strategy-ledger-reset-filters'),
                    label: tr('مسح الفلاتر', 'Clear filters'),
                    showLabel: true,
                    labelLines: 2,
                    onPressed: _clearClosedFilters,
                  ),
              ],
            ),
          ),
        ],
        if (_closed && _exitDays.restricted)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 4, bottom: 2),
            child: Text(
              tr(
                'شمعة الخروج · UTC: \u2066${_exitDays.first ?? "…"} → ${_exitDays.last ?? "…"}\u2069',
                'Exit candle · UTC: ${_exitDays.first ?? "…"} → ${_exitDays.last ?? "…"}',
              ),
              key: const ValueKey('strategy-ledger-exit-days-active'),
              style: TextStyle(color: PreviewPalette.of(context).muted),
            ),
          ),
        if (trace != null) ...[
          _ResultControl(
            key: const ValueKey('strategy-ledger-return'),
            label: tr('العودة إلى الصفقة', 'Back to trade'),
            onPressed: () => _select(true),
          ),
          Semantics(
            liveRegion: true,
            child: Text(
              _allTraceCandles
                  ? tr('التنفيذات المعروضة من الشمعتين: $count',
                      'Fills shown from both candles: $count')
                  : tr('التنفيذات المرشحة المعروضة: $count',
                      'Candidate fills shown: $count'),
              key: const ValueKey('strategy-ledger-trace-count'),
            ),
          ),
          _ResultRail(
            labels: [
              tr('التنفيذات المرشحة', 'Candidate fills'),
              tr('كل التنفيذات', 'Both candles'),
            ],
            compactLabels: [
              tr('مرشحة', 'Candidates'),
              tr('الشمعتان', 'Both bars'),
            ],
            selected: _allTraceCandles ? 1 : 0,
            keyPrefix: 'strategy-ledger-trace-scope',
            onSelected: (scope) {
              final all = scope == 1;
              if (_allTraceCandles == all) return;
              setState(() {
                _allTraceCandles = all;
                _page = 0;
                _expandedRow = null;
              });
            },
          ),
          _Notice(_allTraceCandles
              ? tr(
                  'تنفيذات وقعت على شمعتَي الدخول والخروج للصفقة #${trace.row}. قد تشمل أوامر أخرى.',
                  'Fills on trade #${trace.row} entry/exit candles. Other orders may share those candles.',
                )
              : tr(
                  'تنفيذات مرشحة للصفقة #${trace.row} بحسب معرّف الأمر والشمعة والجانب. لا يحدد السجل تخصيص كل تنفيذ.',
                  'Candidate fills for trade #${trace.row} by order ID, candle and side. The ledger does not prove allocation.',
                )),
        ] else if (rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: TextField(
              key: const ValueKey('strategy-ledger-search'),
              controller: _orderSearch,
              maxLength: 128,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {
                _page = 0;
                _expandedRow = null;
              }),
              decoration: previewFieldDecoration(context,
                label: tr('بحث بمعرّف الأمر', 'Search order ID')).copyWith(
                  counterText: '',
                  suffixIcon: _orderSearch.text.isEmpty ? null : PreviewAction(
                    key: const ValueKey('strategy-ledger-search-clear'),
                    label: tr('مسح البحث', 'Clear search'),
                    icon: Icons.close,
                    onPressed: () => setState(() {
                      _orderSearch.clear();
                      _page = 0;
                      _expandedRow = null;
                    }),
                  ),
                ),
            ),
          ),
        if (rows.isNotEmpty)
          _ResultRail(
            labels: _closed
                ? [
                    tr('الكل', 'All'),
                    tr('رابحة', 'Winners'),
                    tr('خاسرة', 'Losers'),
                    tr('متعادلة', 'Flat'),
                  ]
                : [tr('الكل', 'All'), tr('شراء', 'Buy'), tr('بيع', 'Sell')],
            selected: _filter,
            keyPrefix: 'strategy-ledger-filter',
            onSelected: (filter) => setState(() {
              _filter = filter;
              _page = 0;
              _expandedRow = null;
            }),
          ),
        if (count > 1)
          _ResultRail(
            labels: [
              tr('الأحدث أولًا', 'Newest first'),
              tr('الأقدم أولًا', 'Oldest first'),
            ],
            selected: _newestFirst ? 0 : 1,
            keyPrefix: 'strategy-ledger-order',
            onSelected: (index) => setState(() {
              _newestFirst = index == 0;
              _page = 0;
              _expandedRow = null;
            }),
          ),
        if (count == 0) ...[
          const SizedBox(height: 12),
          _Notice(
            trace != null && !_allTraceCandles && _filter == 0
                ? tr(
                    'لا توجد تنفيذات مرشحة في هذا السجل. يمكن عرض كل تنفيذات الشمعتين.',
                    'No candidate fills in this ledger. You can inspect all fills on both candles.',
                  )
                : closedFiltersActive || _filter != 0 || query.isNotEmpty || trace != null
                ? tr(
                    'لا توجد نتائج لهذا الفلتر.',
                    'No results match this filter.',
                  )
                : _closed
                ? tr(
                    'لا توجد صفقات مغلقة في هذا النطاق.',
                    'No closed trades in this range.',
                  )
                : tr(
                    'لا توجد تنفيذات في هذا النطاق.',
                    'No order fills in this range.',
                  ),
            key: const ValueKey('strategy-ledger-empty'),
          ),
        ] else ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PreviewAction(
              key: const ValueKey('strategy-ledger-copy-page'),
              label: tr('نسخ هذه الصفحة (CSV)', 'Copy this page (CSV)'),
              icon: Icons.content_copy,
              showLabel: true,
              onPressed: () => _copyPage(_closed, [
                for (var i = start; i < end; i++)
                  (rowNumber: indices[i] + 1, receipt: rows[indices[i]]),
              ]),
            ),
          ),
          if (count <= pageSize)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _sourceText('${start + 1}–$end / $count'),
            )
          else
            Row(
              children: [
                Expanded(child: _ResultControl(
                  label: tr('السابق', 'Previous'),
                  onPressed: visiblePage == 0 ? null : () => setState(() {
                    _page = visiblePage - 1;
                    _pageEpoch++;
                    _expandedRow = null;
                  }),
                )),
                const SizedBox(width: 8),
                _sourceText('${start + 1}–$end / $count'),
                const SizedBox(width: 8),
                Expanded(child: _ResultControl(
                  label: tr('التالي', 'Next'),
                  onPressed: end == count ? null : () => setState(() {
                    _page = visiblePage + 1;
                    _pageEpoch++;
                    _expandedRow = null;
                  }),
                )),
              ],
            ),
          for (var i = start; i < end; i++)
            _row(context, rows[indices[i]], indices[i] + 1),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, Map<String, Object?> row, int index) {
    String tr(String ar, String en) => _label(context, ar, en);
    String field(String key) => switch (row[key]) {
      String value when value.isNotEmpty => value,
      int value => value.toString(),
      _ => '—',
    };
    String val(String v) => '\u2066$v\u2069';
    String label(String key) => switch (field(key)) {
      'long' => tr('شراء', 'Long'),
      'short' => tr('بيع', 'Short'),
      'buy' => tr('شراء', 'Buy'),
      'sell' => tr('بيع', 'Sell'),
      'entry' => tr('دخول', 'Entry'),
      'close' => tr('إغلاق', 'Close'),
      'exit' => tr('خروج', 'Exit'),
      final value => val(value),
    };
    // Timestamps denote candle opens, not unobserved exact intrabar fill times.
    String barUtc(String key) {
      final bar = row[key] as int;
      return DateTime.fromMillisecondsSinceEpoch(
        widget.candles[bar].openUtcMs,
        isUtc: true,
      ).toIso8601String();
    }

    final expanded = _expandedRow == index;
    Widget detail(Widget? summary, List<(String, String)> fields) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summary != null) summary,
        _ResultControl(
          key: ValueKey(('strategy-ledger-detail', _closed, index)),
          label: expanded
              ? tr('إخفاء التفاصيل', 'Hide details')
              : tr('عرض التفاصيل', 'View details'),
          selected: expanded,
          onPressed: () => setState(() {
            _rejectedCandleFocus = null;
            _expandedRow = expanded ? null : index;
          }),
        ),
        if (expanded && _closed)
          _ResultControl(
            key: ValueKey(('strategy-ledger-trace', index)),
            label: tr('تتبّع التنفيذات', 'Trace fills'),
            onPressed: () => _trace(row, index),
          ),
        if (expanded && _closed && widget.onLocateTradeCandle != null)
          Wrap(
            spacing: 6,
            children: [
              for (final (key, title, caption) in [
                ('entry_bar', tr('شمعة الدخول على الشارت', 'Entry candle on chart'),
                    tr('تحديد الدخول', 'Locate entry')),
                ('exit_bar', tr('شمعة الخروج على الشارت', 'Exit candle on chart'),
                    tr('تحديد الخروج', 'Locate exit')),
              ])
                if (row[key] case final int bar when
                    bar >= 0 && bar < widget.candles.length &&
                    widget.candles[bar].confirmed)
                  _ResultControl(
                    key: ValueKey(('strategy-focus-candle', key, index)),
                    label: title,
                    visibleLabel: caption,
                    horizontalPadding: 6,
                    labelLines: 2,
                    onPressed: () {
                      if (!widget.onLocateTradeCandle!(widget.candles[bar])) {
                        setState(() => _rejectedCandleFocus = index);
                      }
                    },
                  ),
            ],
          ),
        if (expanded && _closed && _rejectedCandleFocus == index)
          Semantics(
            liveRegion: true,
            child: Text(tr(
              'لم تعد هذه الشمعة متاحة على الشارت الحالي. أعد فتح التقرير من الشارت.',
              'This candle is no longer available on the current chart. Reopen the report from the chart.',
            )),
          ),
        if (expanded)
          for (final (title, value) in fields)
            Text('$title: \u2066$value\u2069'),
      ],
    );
    if (_closed) {
      return _ResultTile(
        title: _sourceText(
          '#$index  ${field('entry_id')} -> ${field('exit_id')}',
        ),
        trailing: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              tr('صافي الربح', 'Net profit'),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            _sourceText(
              field('net_profit'),
              style: TextStyle(color: _pnlColor(context, field('net_profit'))),
            ),
          ],
        ),
        body: Text(
            '${label('direction')} · ${tr('الكمية', 'Quantity')}: ${val(field('quantity'))}\n'
            '${tr('دخول', 'Entry')}: ${val(field('entry_price'))} · '
            '${tr('خروج', 'Exit')}: ${val(field('exit_price'))}\n'
            '${tr('شمعة الخروج', 'Exit bar')}: ${val(field('exit_bar'))}',
        ),
        footer: detail(null, [
            (
              tr('افتتاح شمعة الدخول بتوقيت UTC', 'Entry candle open UTC'),
              barUtc('entry_bar'),
            ),
            (
              tr('افتتاح شمعة الخروج بتوقيت UTC', 'Exit candle open UTC'),
              barUtc('exit_bar'),
            ),
            (tr('الربح الإجمالي', 'Gross profit'), field('gross_profit')),
            (tr('عمولة الدخول', 'Entry fee'), field('entry_fee')),
            (tr('عمولة الخروج', 'Exit fee'), field('exit_fee')),
            (
              tr('سبب الخروج المسجل', 'Recorded exit reason'),
              field('exit_reason'),
            ),
          ]),
      );
    }
    return _ResultTile(
      title: _sourceText('#$index  ${field('order_id')}'),
      body: detail(
        Text(
          '${label('action')} · ${label('side')} · ${tr('الكمية', 'Quantity')}: ${val(field('quantity'))} · '
          '${tr('السعر', 'Price')}: ${val(field('price'))}\n'
          '${tr('العمولة', 'Fee')}: ${val(field('fee'))} · '
          '${tr('شمعة التنفيذ', 'Fill bar')}: ${val(field('filled_bar'))}',
        ),
        [
          (
            tr('افتتاح شمعة الطلب بتوقيت UTC', 'Submission candle open UTC'),
            barUtc('submitted_bar'),
          ),
          (
            tr('افتتاح شمعة التنفيذ بتوقيت UTC', 'Fill candle open UTC'),
            barUtc('filled_bar'),
          ),
          (tr('مرحلة التنفيذ المسجلة', 'Recorded fill phase'), field('phase')),
        ],
      ),
    );
  }
}

// The receipt is immutable and validated before reaching this pane. Compute
// the plot domain once per confirmed prefix; cursor changes touch one sample.
final class _EquityGeometry {
  _EquityGeometry(this.points, this.values, this.high, this.range, this.divisor)
    : start = points.first.timeUtcMs,
      spanTime = points.last.timeUtcMs - points.first.timeUtcMs;

  factory _EquityGeometry.from(
    List<PineEquityPoint> points, {
    List<double>? values,
  }) {
    final series =
        values ??
        points
            .map((point) => double.parse(point.equity))
            .toList(growable: false);
    final lo = series.reduce(math.min), hi = series.reduce(math.max);
    // Scale extreme opposite-signed finite receipts before subtraction.
    final divisor = (hi - lo).isFinite ? 1.0 : 2.0;
    return _EquityGeometry(
      points,
      series,
      hi / divisor,
      hi / divisor - lo / divisor,
      divisor,
    );
  }

  final List<PineEquityPoint> points;
  final List<double> values;
  final double high, range, divisor;
  final int start, spanTime;

  Size? _pathSize;
  Path? _path;
  int _pathBuilds = 0;

  Path pathFor(Size size) {
    final cached = _path;
    if (cached != null && _pathSize == size) return cached;
    final first = point(0, size);
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 1; i < points.length; i++) {
      final next = point(i, size);
      path.lineTo(next.dx, next.dy);
    }
    _pathSize = size;
    _path = path;
    _pathBuilds++;
    return path;
  }

  Offset point(int index, Size size) {
    const inset = _equityPlotInset;
    final x = spanTime == 0
        ? size.width / 2
        : inset +
              (points[index].timeUtcMs - start) /
                  spanTime *
                  (size.width - 2 * inset);
    final y = range == 0
        ? size.height / 2
        : inset +
              (high - values[index] / divisor) /
                  range *
                  (size.height - 2 * inset);
    return Offset(x, y);
  }
}

class _EquityTrace extends CustomPainter {
  const _EquityTrace(this.geometry, this.color, this.grid);
  final _EquityGeometry geometry;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _equityPlotInset;
    if (size.width <= 2 * inset || size.height <= 2 * inset) return;
    final guide = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(inset, y), Offset(size.width - inset, y), guide);
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final first = geometry.point(0, size);
    if (geometry.points.length == 1) {
      canvas.drawCircle(first, 2, paint);
      return;
    }
    canvas.drawPath(geometry.pathFor(size), paint);
  }

  @override
  bool shouldRepaint(covariant _EquityTrace old) =>
      !identical(old.geometry, geometry) ||
      old.color != color ||
      old.grid != grid;
}

// Layer invalidation and expensive path reconstruction are different events.
@visibleForTesting
int preview34EquityPathBuildCount(CustomPainter? painter) =>
    painter is _EquityTrace ? painter.geometry._pathBuilds : -1;

class _EquityMarker extends CustomPainter {
  const _EquityMarker(
    this.geometry, this.color, this.referenceColor, this.selected, this.reference,
  );
  final _EquityGeometry geometry;
  final Color color, referenceColor;
  final int? selected, reference;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _equityPlotInset;
    if (size.width <= 2 * inset || size.height <= 2 * inset) return;
    if (reference case final int i) {
      final marker = geometry.point(i, size);
      canvas.drawCircle(marker, 7, Paint()
        ..color = referenceColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
    }
    final index = selected;
    if (index == null) return;
    final marker = geometry.point(index, size);
    canvas.drawLine(
      Offset(marker.dx, inset),
      Offset(marker.dx, size.height - inset),
      Paint()
        ..color = color.withAlpha(112)
        ..strokeWidth = 1,
    );
    canvas.drawCircle(marker, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _EquityMarker old) =>
      !identical(old.geometry, geometry) ||
      old.color != color ||
      old.referenceColor != referenceColor ||
      old.reference != reference ||
      old.selected != selected;
}
