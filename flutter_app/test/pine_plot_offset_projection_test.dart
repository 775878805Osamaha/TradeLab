import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

const _opens = [0, 60000, 240000, 300000, 600000];
const _market = TradeCandle(105, 120, 100, 115, sourceVolume: 50);
final _candles = [
  for (final time in _opens) PineChartCandle(_market, time, time + 60000),
];
const _view = ChartViewport(barWidth: 20, rightMarginBars: 1);
const _scale = ChartPriceScale(100, 120, 100);
const _width = 150.0;

List<Object?> _style(
  String title,
  num? value,
  Object? offset, [
  String color = '#ff0000',
]) =>
    [
      'plot',
      [
        ['series', value],
        ['title', title],
        ['color', color],
        ['offset', offset],
      ],
    ];

Map<String, Object?> _event(
  int i,
  List<List<Object?>> pairs,
  List<List<Object?>> visuals,
) =>
    {
      'time': _opens[i],
      'time_close': _opens[i] + 60000,
      'tick': <String, Object?>{
        'bar_index': i,
        'confirmed': true,
        'plots': pairs,
        'visuals': visuals,
      },
    };

PineResult _result(List<Map<String, Object?>> events) =>
    PineResult.fromWire(<String, Object?>{
      'version': 1,
      'ok': true,
      'output_sha256': '0' * 64,
      'source_sha256': '1' * 64,
      'cursor': <String, Object?>{
        'mode': 'historical',
        'updates': events.length,
        'bar_index': events.length - 1,
        'confirmed': true,
        'last_committed_open_ms': _opens[events.length - 1],
      },
      'timing': <String, Object?>{},
      'events': events,
      'drawings': <String, Object?>{
        'visible': <Object?>[],
        'retained_trace': <Object?>[],
      },
    }, expectedMode: PineMode.historical);

PineChartFrame _frame(PineResult result, int length) => PineChartFrame.project(
      result: result,
      revealed: _candles.take(length),
      viewport: _view,
      priceScale: _scale,
      plotWidth: _width,
    );
double _x(int index, int count) =>
    _view.chartX(index: index, candleCount: count, plotWidth: _width);

void main() {
  test(
    'opposite offsets occupy exact revealed indices, not missing UTC buckets',
    () {
      final events = [
        for (var i = 0; i < _opens.length; i++)
          _event(
            i,
            [
              ['Repeated', i == 2 ? null : 104 + i],
              ['Repeated', 116 - i],
              ['Unstyled', 113],
            ],
            [
              _style('Repeated', i == 2 ? null : 104 + i, 1),
              _style('Repeated', 116 - i, -1, '#0000ff'),
            ],
          ),
      ];
      events[2]['strategy'] = <String, Object?>{
        'post_fill': <String, Object?>{
          'equity': '1001',
          'netprofit': '1',
          'openprofit': '0',
          'fills': [
            <String, Object?>{
              'filled_bar': 2,
              'order_id': 'original',
              'action': 'entry',
              'side': 'long',
              'price': '110',
              'quantity': '1',
              'fee': '0',
            },
          ],
        },
      };
      final snapshot = _result(events);
      final frame = _frame(snapshot, 5);
      final up = frame.plots.where(
        (point) => point.title == 'Repeated' && point.ordinal == 0,
      );
      final down = frame.plots.where(
        (point) => point.title == 'Repeated' && point.ordinal == 1,
      );
      expect(up.map((p) => (p.barIndex, p.displayBarIndex)), [
        (0, 1),
        (1, 2),
        (2, 3),
        (3, 4),
      ]);
      expect(down.map((p) => (p.barIndex, p.displayBarIndex)), [
        (1, 0),
        (2, 1),
        (3, 2),
        (4, 3),
      ]);
      expect(up.map((p) => p.x), [_x(1, 5), _x(2, 5), _x(3, 5), _x(4, 5)]);
      expect(up.first.y, _scale.y(104));
      expect(up.singleWhere((p) => p.displayBarIndex == 3).y, isNull);
      expect(up.first.argb, 0xffff0000);
      expect(down.first.y, _scale.y(115));
      expect(down.first.argb, 0xff0000ff);
      expect(
        frame.plots
            .where((p) => p.title == 'Unstyled')
            .every((p) => p.barIndex == p.displayBarIndex),
        isTrue,
      );
      expect(frame.fills.single.barIndex, 2);
      expect(frame.fills.single.x, _x(2, 5));
      expect(frame.equity.single.barIndex, 2);
      final tick = snapshot.events.first['tick'] as Map;
      expect((tick['plots'] as List).first, ['Repeated', 104]);

      final prefix = _frame(_result(events.take(3).toList()), 3);
      expect(
        prefix.plots
            .where((p) => p.title == 'Repeated' && p.ordinal == 0)
            .map((p) => (p.barIndex, p.displayBarIndex)),
        [(0, 1), (1, 2)],
      );
      expect(
        prefix.plots
            .where((p) => p.title == 'Repeated' && p.ordinal == 1)
            .map((p) => (p.barIndex, p.displayBarIndex)),
        [(1, 0), (2, 1)],
      );
    },
  );

  test(
      'equal duplicates are not guessed and malformed/unstable offsets do not render at source',
      () {
    final receipt = _result([
      for (var i = 0; i < 4; i++)
        _event(
          i,
          [
            ['Ambiguous', 105],
            ['Ambiguous', 105],
            ['Ordered', 108],
            ['Ordered', 108],
            ['Varying', 109],
            ['Fraction', 110],
            ['TooFar', 111],
            ['Independent', 115],
          ],
          [
            _style('Ambiguous', 105, 1),
            _style('Ordered', 108, 1),
            _style('Ordered', 108, -1, '#0000ff'),
            _style('Varying', 109, i == 0 ? 0 : 1),
            _style('Fraction', 110, 1.5),
            _style('TooFar', 111, pinePreviewMaximumPlotOffset + 1),
          ],
        ),
    ]);
    final projected = _frame(receipt, 4).plots;
    expect(projected.map((p) => p.title).toSet(), {'Ordered', 'Independent'});
    expect(
      projected
          .where((p) => p.title == 'Ordered' && p.ordinal == 0)
          .map((p) => p.displayBarIndex),
      [1, 2, 3],
    );
    expect(
      projected
          .where((p) => p.title == 'Ordered' && p.ordinal == 1)
          .map((p) => p.displayBarIndex),
      [0, 1, 2],
    );
    expect(
      projected
          .where((p) => p.title == 'Independent')
          .map((p) => p.displayBarIndex),
      [0, 1, 2, 3],
    );
  });

  test('current-only Replay never fabricates history or a future target', () {
    final event = _event(
      2,
      [
        ['Earlier', 108],
        ['Future', 110],
        ['Current', 114],
      ],
      [_style('Earlier', 108, -2), _style('Future', 110, 1)],
    );
    final chart = PineChartFrame.projectReplayFrame(
      reply: {
        'version': 1,
        'ok': true,
        'generation': 7,
        'cursor': 3,
        'frame': <String, Object?>{
          'cursor': 3,
          'time_close': _opens[2] + 60000,
          'scripts': [
            ['fixture', event['tick'], null],
          ],
        },
        'drawings': <String, Object?>{'fixture': <Object?>[]},
      },
      expectedGeneration: 7,
      scriptKey: 'fixture',
      revealed: _candles.take(3),
      viewport: _view,
      priceScale: _scale,
      plotWidth: _width,
    );
    expect(chart.plots.map((p) => (p.title, p.barIndex, p.displayBarIndex)), [
      ('Earlier', 2, 0),
      ('Current', 2, 2),
    ]);
  });

  testWidgets(
    'actual overlay paints the offset pixels rather than source pixels',
    (tester) async {
      final receipt = _result([
        for (var i = 0; i < 3; i++)
          _event(
            i,
            [
              ['shifted', 104 + i * 4],
            ],
            [_style('shifted', 104 + i * 4, 1)],
          ),
      ]);
      final frame = _frame(receipt, 3);
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: _width,
              height: 100,
              child: RepaintBoundary(
                key: key,
                child: PineChartOverlay(frame: frame),
              ),
            ),
          ),
        ),
      );
      final render =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final (atTarget, atOldSource) = (await tester.runAsync(() async {
        final image = await render.toImage();
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int visiblePixels(double proposedX, double proposedY) {
            var count = 0;
            for (var y = proposedY.round() - 1;
                y <= proposedY.round() + 1;
                y++) {
              for (var x = proposedX.round() - 1;
                  x <= proposedX.round() + 1;
                  x++) {
                final index = (y * image.width + x) * 4;
                if (bytes.getUint8(index) > 140 &&
                    bytes.getUint8(index + 3) > 20) count++;
              }
            }
            return count;
          }

          return (
            visiblePixels((_x(1, 3) + _x(2, 3)) / 2, _scale.y(106)),
            visiblePixels((_x(0, 3) + _x(1, 3)) / 2, _scale.y(106)),
          );
        } finally {
          image.dispose();
        }
      }))!;
      expect(atTarget, greaterThan(0));
      expect(atOldSource, 0);
    },
  );
}
