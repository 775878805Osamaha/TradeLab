import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_workspace.dart';
import 'preview34_broker_prefix.dart';
import 'preview34_ui.dart';

Future<void> showPreview34StrategyResults(
  BuildContext context,
  List<PineWorkspaceLane> lanes,
) => showModalBottomSheet<void>(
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
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  ),
);

class Preview34StrategyResults extends StatefulWidget {
  const Preview34StrategyResults({
    super.key,
    required this.lanes,
    this.onDismiss,
  });
  final List<PineWorkspaceLane> lanes;
  final VoidCallback? onDismiss;

  @override
  State<Preview34StrategyResults> createState() =>
      _Preview34StrategyResultsState();
}

typedef _VerifiedReport = ({
  PineStrategyReport report,
  PineCloseMetrics metrics,
  List<PineChartCandle> candles,
});

String _label(BuildContext context, String ar, String en) =>
    Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

String _display(double value) =>
    value == 0 ? '0' : value.toStringAsPrecision(8);

Text _sourceText(String value, {TextStyle? style}) =>
    Text(value, textDirection: TextDirection.ltr, style: style);

class _Preview34StrategyResultsState extends State<Preview34StrategyResults> {
  final _cache = Expando<_VerifiedReport>('validated strategy result');
  String? _selectedId;
  int _page = 0;
  bool _picker = false;

  _VerifiedReport? _verified(PineWorkspaceLane lane) {
    final run = lane.run;
    if (run == null || lane.error != null) return null;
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
        candles: run.revealed,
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('مختبر الاستراتيجية', 'Strategy Tester'),
                            style: type.titleLarge?.copyWith(
                              color: p.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            tr(
                              'محاكاة محلية عند إغلاق الشموع، لا صفقات حقيقية.',
                              'Local candle-close simulation. No live trades.',
                            ),
                            style: type.bodySmall?.copyWith(color: p.muted),
                          ),
                        ],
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
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _ResultControl(
                              key: const ValueKey('strategy-lane-picker'),
                              label: selected.script.title,
                              selected: _picker,
                              onPressed: () =>
                                  setState(() => _picker = !_picker),
                            ),
                            if (_picker)
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 126,
                                ),
                                child: ListView(
                                  shrinkWrap: true,
                                  children: [
                                    for (final lane in lanes)
                                      _ResultControl(
                                        label: lane.script.title,
                                        selected:
                                            lane.script.id ==
                                            selected.script.id,
                                        onPressed: () => setState(() {
                                          _selectedId = lane.script.id;
                                          _picker = false;
                                          _page = 0;
                                        }),
                                      ),
                                  ],
                                ),
                              ),
                          ],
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
                        ],
                      )
                    : _ResultPages(
                        key: ObjectKey(verified.report),
                        report: verified,
                        selected: _page,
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
  const _ResultPages({super.key, required this.report, required this.selected});

  final _VerifiedReport report;
  final int selected;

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
    0 => _Summary(widget.report),
    1 => _Equity(widget.report.report.equity),
    _ => _LedgerPane(
      report: widget.report.report,
      candles: widget.report.candles,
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

class _ResultRail extends StatelessWidget {
  const _ResultRail({
    required this.labels,
    required this.selected,
    required this.keyPrefix,
    required this.onSelected,
  });
  final List<String> labels;
  final int selected;
  final String keyPrefix;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 4),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: _ResultControl(
                  key: ValueKey('$keyPrefix-$i'),
                  label: labels[i],
                  selected: selected == i,
                  labelLines: 2,
                  onPressed: () => onSelected(i),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ResultControl extends StatefulWidget {
  const _ResultControl({
    super.key,
    required this.label,
    this.selected,
    this.labelLines = 1,
    required this.onPressed,
  });
  final String label;
  final bool? selected;
  final int labelLines;
  final VoidCallback? onPressed;

  @override
  State<_ResultControl> createState() => _ResultControlState();
}

class _ResultControlState extends State<_ResultControl> {
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final enabled = widget.onPressed != null;
    final active = widget.selected == true;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.label,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          enabled: enabled,
          onShowFocusHighlight: (value) => setState(() => _focus = value),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed?.call();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            onTapDown: enabled ? (_) => setState(() => _down = true) : null,
            onTapUp: enabled ? (_) => setState(() => _down = false) : null,
            onTapCancel: enabled ? () => setState(() => _down = false) : null,
            child: Container(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: enabled && (active || _down) ? p.layer : null,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: _focus ? p.accent : Colors.transparent,
                ),
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  widget.label,
                  maxLines: widget.labelLines,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: !enabled
                        ? p.muted
                        : active
                        ? p.accent
                        : p.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    super.key,
    required this.title,
    required this.body,
    this.trailing,
  });
  final Widget title, body;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final type = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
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
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);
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
  const _Summary(this.verified);
  final _VerifiedReport verified;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final report = verified.report;
    final metrics = verified.metrics;
    final finalPoint = report.equity.last;
    final fields = [
      (tr('حقوق الحساب', 'Equity'), finalPoint.equity),
      (tr('صافي الربح المحقق', 'Realized net profit'), finalPoint.netProfit),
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
            : _display(metrics.netProfitFactor!),
      ),
      (
        tr('أقصى تراجع عند الإغلاق', 'Maximum close drawdown'),
        _display(metrics.amount),
      ),
      if (metrics.percent case final percent?)
        (
          tr('أقصى نسبة تراجع عند الإغلاق', 'Maximum close drawdown %'),
          '${_display(percent)}%',
        ),
    ];
    final theme = Theme.of(context);
    final p = PreviewPalette.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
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
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.layer,
                        border: Border.all(color: p.line),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: p.muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            _sourceText(
                              value,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: p.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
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

const _equityPlotInset = 8.0;

class _Equity extends StatefulWidget {
  const _Equity(this.points);
  final List<PineEquityPoint> points;

  @override
  State<_Equity> createState() => _EquityState();
}

class _EquityState extends State<_Equity> {
  int? _selected;
  late _EquityGeometry _geometry = _EquityGeometry.from(points);
  List<PineEquityPoint> get points => widget.points;

  @override
  void didUpdateWidget(covariant _Equity oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Do not keep a selection when Replay changes the confirmed prefix.
    if (!identical(oldWidget.points, points)) {
      _selected = null;
      _geometry = _EquityGeometry.from(points);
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
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          tr('منحنى حقوق الحساب عند الإغلاق', 'Equity at candle close'),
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
          label: tr(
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
                          painter: _EquityTrace(_geometry, p.accent, p.line),
                        ),
                      ),
                      // Keep the composited layer present even when empty;
                      // first selection must not change the trace's layer tree.
                      IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('strategy-equity-marker'),
                            painter: _EquityMarker(_geometry, p.accent, index),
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
              trailing: _sourceText(selected.equity),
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

class _LedgerPane extends StatefulWidget {
  const _LedgerPane({super.key, required this.report, required this.candles});
  final PineStrategyReport report;
  final List<PineChartCandle> candles;

  @override
  State<_LedgerPane> createState() => _LedgerPaneState();
}

class _LedgerPaneState extends State<_LedgerPane> {
  static const pageSize = 20;
  bool _closed = true;
  int _page = 0;
  int? _expandedRow;

  void _select(bool closed) => setState(() {
    _closed = closed;
    _page = 0;
    _expandedRow = null;
  });

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => _label(context, ar, en);
    final rows = _closed ? widget.report.closed : widget.report.fills;
    final count = rows.length;
    final start = _page * pageSize;
    final end = math.min(count, start + pageSize);
    return ListView(
      key: ValueKey(('strategy-ledger', _closed, _page)),
      padding: const EdgeInsets.all(16),
      children: [
        _ResultRail(
          labels: [
            tr('الصفقات المغلقة', 'Closed trades'),
            tr('تنفيذات الأوامر', 'Order fills'),
          ],
          selected: _closed ? 0 : 1,
          keyPrefix: 'strategy-ledger-kind',
          onSelected: (i) => _select(i == 0),
        ),
        if (count == 0) ...[
          const SizedBox(height: 12),
          _Notice(
            _closed
                ? tr(
                    'لا توجد صفقات مغلقة في هذا النطاق.',
                    'No closed trades in this range.',
                  )
                : tr(
                    'لا توجد تنفيذات في هذا النطاق.',
                    'No order fills in this range.',
                  ),
          ),
        ] else ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ResultControl(
                label: tr('الأحدث', 'Newer'),
                onPressed: _page == 0
                    ? null
                    : () => setState(() {
                        _page--;
                        _expandedRow = null;
                      }),
              ),
              _sourceText('${start + 1}–$end / $count'),
              _ResultControl(
                label: tr('الأقدم', 'Older'),
                onPressed: end == count
                    ? null
                    : () => setState(() {
                        _page++;
                        _expandedRow = null;
                      }),
              ),
            ],
          ),
          for (var i = start; i < end; i++)
            _row(context, rows[count - i - 1], count - i),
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
    Widget detail(Widget summary, List<(String, String)> fields) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary,
        _ResultControl(
          key: ValueKey(('strategy-ledger-detail', _closed, index)),
          label: expanded
              ? tr('إخفاء التفاصيل', 'Hide details')
              : tr('عرض التفاصيل', 'View details'),
          selected: expanded,
          onPressed: () =>
              setState(() => _expandedRow = expanded ? null : index),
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
        body: detail(
          Text(
            '${label('direction')} · ${tr('الكمية', 'Quantity')}: ${val(field('quantity'))}\n'
            '${tr('دخول', 'Entry')}: ${val(field('entry_price'))} · '
            '${tr('خروج', 'Exit')}: ${val(field('exit_price'))}\n'
            '${tr('صافي الربح', 'Net profit')}: ${val(field('net_profit'))} · '
            '${tr('شمعة الخروج', 'Exit bar')}: ${val(field('exit_bar'))}',
          ),
          [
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
          ],
        ),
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

  factory _EquityGeometry.from(List<PineEquityPoint> points) {
    final values = points
        .map((point) => double.parse(point.equity))
        .toList(growable: false);
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    // Scale extreme opposite-signed finite receipts before subtraction.
    final divisor = (hi - lo).isFinite ? 1.0 : 2.0;
    return _EquityGeometry(
      points,
      values,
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
  const _EquityMarker(this.geometry, this.color, this.selected);
  final _EquityGeometry geometry;
  final Color color;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _equityPlotInset;
    final index = selected;
    if (index == null || size.width <= 2 * inset || size.height <= 2 * inset) {
      return;
    }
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
      old.selected != selected;
}
