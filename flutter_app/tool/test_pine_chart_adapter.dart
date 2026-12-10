import 'dart:convert';
import 'dart:io';

import '../lib/chart/chart_viewport.dart';
import '../lib/data/tradelab_data.dart';
import '../lib/pine_runtime/pine_chart_adapter.dart';
import '../lib/pine_runtime/pine_models.dart';

Never fail(String what) => throw StateError(what);
void eq(Object? a, Object? b, String label) {
  if (a != b) fail('$label: $a != $b');
}

void rejects(void Function() f, String label) {
  try {
    f();
  } on FormatException {
    return;
  }
  fail('Expected rejection: $label');
}

void main() {
  final input = jsonDecode(
    stdin.readLineSync() ?? fail('No Python receipt on stdin'),
  ) as Map<String, dynamic>;
  final historic = PineResult.fromWire(
    input['history'],
    expectedMode: PineMode.historical,
  );
  final preview = PineResult.fromWire(
    input['preview'],
    expectedMode: PineMode.realtime,
  );
  final summary = PineResult.fromWire(
    input['summary'],
    expectedMode: PineMode.historical,
  );
  final candles = <PineChartCandle>[
    const PineChartCandle(
      TradeCandle(101, 110, 100, 105, sourceVolume: 0),
      0,
      60000,
    ),
    const PineChartCandle(
      TradeCandle(105, 112, 103, 108, sourceVolume: 4),
      60000,
      120000,
    ),
    const PineChartCandle(
      TradeCandle(110, 120, 105, 115, sourceVolume: 6),
      180000,
      210000,
    ),
    const PineChartCandle(
      TradeCandle(113, 125, 105, 119, sourceVolume: 9),
      210000,
      240000,
    ),
  ];
  eq(
    candles.first.toPineBar().volume,
    0,
    'observed zero distinct from missing',
  );
  eq(candles[2].toPineBar().closeUtcMs, 210000, 'short session');
  rejects(
    () => const PineChartCandle(TradeCandle(1, 2, 1, 2), 0, 1).toPineBar(),
    'unknown source volume',
  );
  const viewport = ChartViewport();
  const scale = ChartPriceScale(100, 140, 80);
  PineChartFrame project(
    PineResult r,
    List<PineChartCandle> c, {
    ChartViewport v = viewport,
    ChartPriceScale s = scale,
  }) => PineChartFrame.project(
    result: r,
    revealed: c,
    viewport: v,
    priceScale: s,
    plotWidth: 100,
  );
  final frame = project(historic, candles);
  eq(
    frame.drawings.map((d) => d.kind.name).join(','),
    'line,box,label',
    'ordered visible objects',
  );
  eq(frame.drawings.first.x1, 65.0, 'bar index start x');
  eq(frame.drawings.first.x2, 85.0, 'bar index update x');
  eq(frame.drawings[1].x1, 75.0, 'bar time mapping');
  eq(frame.drawings[1].x2, 95.0, 'bar time gap and short candles');
  eq(frame.drawings[1].y1, 40.0, 'box price top');
  eq(frame.drawings.last.source['text'], 'witness', 'label text');
  eq(frame.unmappedDrawingIds.length, 1, 'unmapped time reported');
  eq(
    pinePreviewArgb(frame.drawings.first.source['color']),
    0x802196f3,
    'line alpha and color conversion',
  );
  eq(frame.drawings.first.source['width'], 3, 'raw width');
  eq(frame.drawings.first.source['style'], 'line.style_dashed', 'raw style');
  eq(
    frame.trace.where((e) => e['action'] == 'delete').length,
    1,
    'delete stays in trace only',
  );
  eq(frame.plots.length, 8, 'same title plot positions retained');
  eq(frame.plots.where((p) => p.y == null).length, 1, 'na plot gap');
  eq(frame.fills.map((f) => f.side).join(','), 'buy,sell', 'two paper fills');
  eq(frame.fills.first.x, 65.0, 'fill index');
  eq(
    double.parse(frame.fills.last.price),
    115.0,
    'exact original fill decimal wire value',
  );
  eq(frame.equity.length, 4, 'strategy equity trace');
  rejects(() => project(historic, candles.take(3).toList()), 'stale prefix');
  rejects(() => project(summary, candles), 'summary-only output');
  final moved = project(
    historic,
    candles,
    v: const ChartViewport(scrollBars: 1),
    s: const ChartPriceScale(100, 140, 80, inverted: true),
  );
  eq(moved.drawings.first.x1, 75.0, 'reuse chart pan transform');
  eq(moved.drawings[1].y2, 0.0, 'reuse inverted price transform');
  final rt = project(preview, candles);
  eq(
    rt.plots.length,
    frame.plots.length,
    'replace superseded intrabar plot snapshot',
  );
  eq(rt.fills.length, 0, 'realtime probe intentionally uses an indicator');
  eq(
    rt.drawings.last.source['text'],
    'witness',
    'rollback drops intrabar-only drawing',
  );
  eq(pinePreviewArgb('#11223344'), 0x44112233, 'RGBA wire to ARGB');
  eq(pinePreviewArgb('#112233'), 0xff112233, 'RGB opaque');
  eq(
    pinePreviewArgb('unknown'),
    null,
    'unknown color is not painted as fallback',
  );
  final process = (input['process_replay'] as List<Object?>)
      .cast<Map<String, Object?>>();
  PineChartFrame current(
    Map<String, Object?> p,
    int edge, {
    int generation = 1,
    String key = 'strategy',
  }) => PineChartFrame.projectReplayFrame(
    reply: p,
    expectedGeneration: generation,
    scriptKey: key,
    revealed: candles.take(edge),
    viewport: viewport,
    priceScale: scale,
    plotWidth: 100,
  );
  final seek = current(process[0], 3);
  eq(seek.plots.length, 2, 'persistent Replay exposes current plots only');
  eq(seek.equity.length, 1, 'persistent Replay exposes current equity only');
  eq(seek.fills.single.side, 'sell', 'Replay current confirmed exit only');
  eq(
    seek.trace.length,
    0,
    'persistent Replay never fabricates historical trace',
  );
  final backward = current(process[1], 2);
  eq(backward.fills.length, 0, 'backward seek removes later exit');
  eq(
    backward.unmappedDrawingIds.length,
    1,
    'future time coordinate still unmapped',
  );
  final forward = current(process[2], 3);
  eq(
    forward.fills.single.price,
    seek.fills.single.price,
    'backward/forward recovers fill',
  );
  eq(
    forward.drawings.length,
    seek.drawings.length,
    'backward/forward recovers visible set',
  );
  rejects(() => current(process[0], 4), 'future pane suffix rejected');
  rejects(
    () => current(process[0], 3, generation: 2),
    'stale generation rejected',
  );
  rejects(
    () => current(process[0], 3, key: 'not present'),
    'wrong script rejected',
  );
  stdout.writeln(
    'Chart adapter assertions passed (actual deterministic Python engine receipts)',
  );
}
