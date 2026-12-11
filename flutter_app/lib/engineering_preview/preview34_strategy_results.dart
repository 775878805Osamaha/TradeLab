import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_workspace.dart';

Future<void> showPreview34StrategyResults(
  BuildContext context,
  List<PineWorkspaceLane> lanes,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => FractionallySizedBox(
    heightFactor: .68,
    child: Preview34StrategyResults(lanes: lanes),
  ),
);

class Preview34StrategyResults extends StatelessWidget {
  const Preview34StrategyResults({super.key, required this.lanes});
  final List<PineWorkspaceLane> lanes;

  @override
  Widget build(BuildContext context) {
    final strategies = lanes.where(
      (lane) => lane.script.kind == PineLaneKind.strategy,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Text(
          'نتائج الاستراتيجية',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text('محاكاة محلية عند إغلاق الشموع، لا صفقات حقيقية.'),
        if (strategies.isEmpty)
          const ListTile(
            title: Text('لا توجد استراتيجية مُشغّلة على هذا الشارت.'),
          ),
        for (final lane in strategies) _StrategyResult(lane: lane),
      ],
    );
  }
}

class _StrategyResult extends StatelessWidget {
  const _StrategyResult({required this.lane});
  final PineWorkspaceLane lane;

  @override
  Widget build(BuildContext context) {
    PineStrategyReport? report;
    try {
      if (lane.run case final run?)
        report = PineStrategyReport.fromResult(run.result);
    } on Object {
      // Report rendering must not display a partial or inconsistent ledger.
    }
    final verified = report;
    if (verified == null) {
      return ListTile(
        title: Text(lane.script.title),
        subtitle: const Text('لا توجد بيانات محاكاة مؤكدة للعرض.'),
      );
    }
    final finalPoint = verified.equity.last;
    final style = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(lane.script.title, style: style.titleMedium),
            Text('حقوق الحساب: ${finalPoint.equity}'),
            Text(
              'المحقق: ${finalPoint.netProfit} · المفتوح: ${finalPoint.openProfit}',
            ),
            Text(
              'إغلاقات: ${verified.closed.length} · تنفيذات: ${verified.fills.length}',
            ),
            Semantics(
              label: 'منحنى حقوق الحساب عند إغلاق الشمعة',
              child: SizedBox(
                width: double.infinity,
                height: 100,
                child: CustomPaint(
                  painter: _EquityTrace(
                    verified.equity,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
          ],
        ),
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
    final values = points
        .map((point) => double.tryParse(point.equity))
        .toList();
    if (values.any((v) => v == null || !v.isFinite)) return;
    final numeric = values.cast<double>();
    final lo = numeric.reduce(math.min), hi = numeric.reduce(math.max);
    final start = points.first.timeUtcMs;
    final spanTime = points.last.timeUtcMs - start;
    final range = hi - lo;
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = spanTime == 0
          ? size.width / 2
          : 8 + (points[i].timeUtcMs - start) / spanTime * (size.width - 16);
      final y = range == 0
          ? size.height / 2
          : 8 + (hi - numeric[i]) / range * (size.height - 16);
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
