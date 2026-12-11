import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_workspace.dart';

Future<void> showPreview34StrategyResults(
  BuildContext context,
  List<PineWorkspaceLane> lanes,
) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .84,
        child: Preview34StrategyResults(lanes: lanes),
      ),
    );

class Preview34StrategyResults extends StatefulWidget {
  const Preview34StrategyResults({super.key, required this.lanes});
  final List<PineWorkspaceLane> lanes;

  @override
  State<Preview34StrategyResults> createState() =>
      _Preview34StrategyResultsState();
}

typedef _CloseMetrics = ({
  double amount,
  double? percent,
  int wins,
  int losses,
  int flat
});

typedef _VerifiedReport = ({PineStrategyReport report, _CloseMetrics metrics});

String _label(BuildContext context, String ar, String en) =>
    Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

String _display(double value) =>
    value == 0 ? '0' : value.toStringAsPrecision(8);

Text _sourceText(String value, {TextStyle? style}) =>
    Text(value, textDirection: TextDirection.ltr, style: style);

class _Preview34StrategyResultsState extends State<Preview34StrategyResults> {
  final _cache = Expando<_VerifiedReport>('validated strategy result');
  String? _selectedId;

  _VerifiedReport? _verified(PineWorkspaceLane lane) {
    final run = lane.run;
    if (run == null || lane.error != null) return null;
    final stored = _cache[run.result];
    if (stored != null) return stored;
    try {
      final report = PineStrategyReport.fromResult(run.result);
      if (report == null ||
          report.equity
              .any((point) => point.timeUtcMs.abs() > 8640000000000000)) {
        return null;
      }
      return _cache[run.result] =
          (report: report, metrics: report.closeMetrics);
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
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('مختبر الاستراتيجية', 'Strategy Tester'),
                    style: theme.textTheme.titleLarge),
                Text(
                    tr(
                      'محاكاة محلية عند إغلاق الشموع، لا صفقات حقيقية.',
                      'Local candle-close simulation. No live trades.',
                    ),
                    style: theme.textTheme.bodySmall),
                if (lanes.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(selected!.script.id),
                      initialValue: selected.script.id,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('الاستراتيجية', 'Strategy'),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final lane in lanes)
                          DropdownMenuItem(
                            value: lane.script.id,
                            child: Text(lane.script.title,
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (value) => setState(() => _selectedId = value),
                    ),
                  )
                else if (selected != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(selected.script.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium),
                  ),
              ],
            ),
          ),
          if (verified == null)
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListTile(
                    leading: const Icon(Icons.insights_outlined),
                    title: Text(selected == null
                        ? tr('لا توجد استراتيجية مُشغّلة على هذا الشارت.',
                            'No strategy is running on this chart.')
                        : tr('لا توجد بيانات محاكاة مؤكدة للعرض.',
                            'No confirmed simulation results to show.')),
                  ),
                ],
              ),
            )
          else ...[
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: tr('نظرة عامة', 'Overview')),
                Tab(text: tr('حقوق الحساب', 'Equity')),
                Tab(text: tr('الصفقات والتنفيذات', 'Trades & fills')),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _Summary(verified),
                  _Equity(verified.report.equity),
                  _LedgerPane(
                    // A replaced or rewound report gets fresh pagination.
                    key: ObjectKey(verified.report),
                    report: verified.report,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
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
        '${metrics.wins} / ${metrics.losses} / ${metrics.flat}'
      ),
      (
        tr('أقصى تراجع عند الإغلاق', 'Maximum close drawdown'),
        _display(metrics.amount)
      ),
      if (metrics.percent case final percent?)
        (
          tr('أقصى نسبة تراجع عند الإغلاق', 'Maximum close drawdown %'),
          '${_display(percent)}%'
        ),
    ];
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        LayoutBuilder(builder: (context, constraints) {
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
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: theme.textTheme.bodySmall),
                          const SizedBox(height: 4),
                          _sourceText(value,
                              style: theme.textTheme.titleMedium),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        }),
        const SizedBox(height: 12),
        Text(
            tr(
              'التراجع محسوب من أول إغلاق مرصود حتى موضع العرض، ولا يمثل تراجعًا داخل الشمعة.',
              'Drawdown starts at the first observed close in this view. It does not measure intrabar drawdown.',
            ),
            style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _Equity extends StatelessWidget {
  const _Equity(this.points);
  final List<PineEquityPoint> points;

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
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(tr('منحنى حقوق الحساب عند الإغلاق', 'Equity at candle close'),
            style: theme.textTheme.titleMedium),
        Text(tr('نقاط الإغلاق المؤكدة: ${points.length}',
            'Confirmed closes: ${points.length}')),
        const SizedBox(height: 8),
        Semantics(
          label: tr('منحنى حقوق الحساب عند إغلاق الشمعة',
              'Confirmed candle-close equity curve'),
          child: SizedBox(
            key: const ValueKey('strategy-equity-trace'),
            width: double.infinity,
            height: 178,
            child: CustomPaint(
              painter: _EquityTrace(points, theme.colorScheme.primary),
            ),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('أول إغلاق مرصود', 'First observed close')),
          subtitle: _sourceText(_utc(points.first.timeUtcMs)),
          trailing: _sourceText(points.first.equity),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('آخر إغلاق مرصود', 'Latest observed close')),
          subtitle: _sourceText(_utc(points.last.timeUtcMs)),
          trailing: _sourceText(points.last.equity),
        ),
      ],
    );
  }
}

class _LedgerPane extends StatefulWidget {
  const _LedgerPane({super.key, required this.report});
  final PineStrategyReport report;

  @override
  State<_LedgerPane> createState() => _LedgerPaneState();
}

class _LedgerPaneState extends State<_LedgerPane> {
  static const pageSize = 20;
  bool _closed = true;
  int _page = 0;

  void _select(bool closed) => setState(() {
        _closed = closed;
        _page = 0;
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
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: Text(tr('الصفقات المغلقة', 'Closed trades')),
              selected: _closed,
              onSelected: (value) {
                if (value) _select(true);
              },
            ),
            ChoiceChip(
              label: Text(tr('تنفيذات الأوامر', 'Order fills')),
              selected: !_closed,
              onSelected: (value) {
                if (value) _select(false);
              },
            ),
          ],
        ),
        if (count == 0)
          ListTile(
            title: Text(_closed
                ? tr('لا توجد صفقات مغلقة في هذا النطاق.',
                    'No closed trades in this range.')
                : tr('لا توجد تنفيذات في هذا النطاق.',
                    'No order fills in this range.')),
          )
        else ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: _page == 0 ? null : () => setState(() => _page--),
                child: Text(tr('الأحدث', 'Newer')),
              ),
              _sourceText('${start + 1}–$end / $count'),
              TextButton(
                onPressed: end == count ? null : () => setState(() => _page++),
                child: Text(tr('الأقدم', 'Older')),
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
    if (_closed) {
      return ListTile(
        title:
            _sourceText('#$index  ${field('entry_id')} → ${field('exit_id')}'),
        subtitle: Text(
          '${val(field('direction'))} · ${tr('الكمية', 'Quantity')}: ${val(field('quantity'))}\n'
          '${tr('دخول', 'Entry')}: ${val(field('entry_price'))} · '
          '${tr('خروج', 'Exit')}: ${val(field('exit_price'))}\n'
          '${tr('صافي الربح', 'Net profit')}: ${val(field('net_profit'))} · '
          '${tr('شمعة الخروج', 'Exit bar')}: ${val(field('exit_bar'))}',
        ),
      );
    }
    return ListTile(
      title: _sourceText('#$index  ${field('order_id')} · ${field('action')}'),
      subtitle: Text(
        '${val(field('side'))} · ${tr('الكمية', 'Quantity')}: ${val(field('quantity'))} · '
        '${tr('السعر', 'Price')}: ${val(field('price'))}\n'
        '${tr('العمولة', 'Fee')}: ${val(field('fee'))} · '
        '${tr('شمعة التنفيذ', 'Fill bar')}: ${val(field('filled_bar'))}',
      ),
    );
  }
}

class _EquityTrace extends CustomPainter {
  const _EquityTrace(this.points, this.color);
  final List<PineEquityPoint> points;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 16 || size.height <= 16 || points.isEmpty) return;
    final values =
        points.map((point) => double.tryParse(point.equity)).toList();
    if (values.any((v) => v == null || !v.isFinite)) return;
    final numeric = values.cast<double>();
    final lo = numeric.reduce(math.min), hi = numeric.reduce(math.max);
    final start = points.first.timeUtcMs;
    final spanTime = points.last.timeUtcMs - start;
    // Scale extreme opposite-signed finite receipts before subtraction.
    final divisor = (hi - lo).isFinite ? 1.0 : 2.0;
    final range = hi / divisor - lo / divisor;
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = spanTime == 0
          ? size.width / 2
          : 8 + (points[i].timeUtcMs - start) / spanTime * (size.width - 16);
      final y = range == 0
          ? size.height / 2
          : 8 +
              (hi / divisor - numeric[i] / divisor) /
                  range *
                  (size.height - 16);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    if (points.length == 1) {
      canvas.drawCircle(Offset(size.width / 2, size.height / 2), 2, paint);
    } else {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EquityTrace old) =>
      !identical(old.points, points) || old.color != color;
}
