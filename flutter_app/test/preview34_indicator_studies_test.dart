import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_studies.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';

void main() {
  test('axis reports its real domain and does not pad flat studies', () {
    expect(preview34StudyAxisTicks(0, 100, 55), [80, 50, 20]);
    expect(preview34StudyAxisTicks(-10, 10, 30), [0]);
    expect(preview34StudyAxisTicks(500, 500, 55), [500]);
    expect(preview34StudyAxisTicks(0, double.infinity, 55), isEmpty);
    expect(preview34StudyAxisTicks(0, 100, 0), isEmpty);
  });

  final rsi = preview34Indicators.singleWhere((study) => study.id == 'rsi');
  const candles = [
    PineChartCandle(TradeCandle(10, 11, 9, 10), 0, 60),
    PineChartCandle(TradeCandle(11, 12, 10, 11), 60, 120),
    PineChartCandle(TradeCandle(12, 13, 11, 12), 120, 180),
  ];

  PineReplayPlaybackFrame reply(
    int cursor,
    int rawIndex, {
    int? close,
    Object? value = 55.0,
    bool confirmed = true,
  }) =>
      PineReplayPlaybackFrame.fromReply(cursor, candles.length, {
        'ok': true,
        'cursor': cursor,
        'length': candles.length,
        'drawings': <String, Object?>{rsi.workspaceId: []},
        'frame': {
          'cursor': cursor,
          'time_close': close ?? candles[cursor - 1].closeUtcMs,
          'scripts': [
            [
              rsi.workspaceId,
              {
                'bar_index': rawIndex,
                'confirmed': confirmed,
                'plots': [
                  ['RSI', value],
                ],
              },
              null,
            ],
          ],
        },
      });

  test('study pane only gets the confirmed Replay value at its cursor', () {
    final atTwo = Preview34Study.replay(rsi, reply(2, 1), candles);
    final backward =
        Preview34Study.replay(rsi, reply(1, 0, value: null), candles);
    expect(atTwo.currentOnly, isTrue);
    expect(atTwo.rows.single.bar, 1);
    expect(atTwo.rows.single.values, [55.0]);
    expect(backward.rows.single.bar, 0);
    expect(backward.rows.single.values, [null]);
    for (final invalid in [
      reply(2, 2),
      reply(2, 1, close: 180),
      reply(2, 1, confirmed: false),
      reply(2, 1, value: double.infinity),
    ]) {
      expect(Preview34Study.replay(rsi, invalid, candles).rows, isEmpty);
    }
  });
}
