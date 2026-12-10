import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chart/chart_viewport.dart';
import '../data/tradelab_data.dart';
import 'pine_chart_adapter.dart';
import 'pine_chart_overlay.dart';
import 'pine_replay_playback.dart';
import 'pine_workspace.dart';
import 'pine_viewport_gesture_pane.dart';

/// Diagnostic chart for the isolated editor. This is not the production chart
/// and does not register a route or provider. Navigation is explicit QA opt-in.
final class PineWorkspaceChart extends StatelessWidget {
  const PineWorkspaceChart({
    super.key,
    required this.lanes,
    this.navigationWitness = false,
    this.drawingWitness = false,
  }) : playback = null,
       supplied = const [];
  const PineWorkspaceChart.replay({
    super.key,
    required this.playback,
    required this.supplied,
    this.navigationWitness = false,
    this.drawingWitness = false,
  }) : lanes = const [];

  final bool navigationWitness;
  final bool drawingWitness;
  final List<PineWorkspaceLane> lanes;
  final PineReplayPlaybackFrame? playback;
  final List<PineChartCandle> supplied;

  @override
  Widget build(BuildContext context) {
    final runs = [
      for (final lane in lanes)
        if (lane.run != null) lane.run!,
    ];
    final replay = playback;
    final List<PineChartCandle> revealed;
    final List<String> scriptKeys;
    if (replay != null) {
      if (replay.cursor <= 0 || replay.cursor > supplied.length) {
        return const SizedBox.shrink();
      }
      revealed = supplied.take(replay.cursor).toList(growable: false);
      if (revealed.last.closeUtcMs != replay.frame['time_close'] ||
          revealed.any((bar) => !bar.confirmed)) {
        return const Text('لا يطابق موضع Replay بيانات الشارت');
      }
      scriptKeys = replay.drawings.keys.toList(growable: false);
    } else {
      if (runs.isEmpty) return const SizedBox.shrink();
      final first = runs.first;
      for (final run in runs.skip(1)) {
        if (run.symbol != first.symbol ||
            run.timeframe != first.timeframe ||
            run.revealed.length != first.revealed.length) {
          return const Text('لا يمكن عرض نتائج من سياقات مختلفة');
        }
        for (var i = 0; i < run.revealed.length; i++) {
          if (!identical(run.revealed[i], first.revealed[i])) {
            return const Text('لا يمكن عرض نتائج من سياقات مختلفة');
          }
        }
      }
      revealed = first.revealed;
      scriptKeys = const [];
    }
    final candles = List<TradeCandle>.unmodifiable(
      revealed.map((row) => row.candle),
    );
    final colors = Theme.of(context).colorScheme;
    const height = 168.0;
    return Semantics(
      label:
          'شارت Pine التجريبي، ${candles.length} شمعة و${replay == null ? runs.length : scriptKeys.length} مسار',
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (!width.isFinite || width < 16 || candles.isEmpty) {
              return const SizedBox.shrink();
            }
            final viewport = ChartViewport(
              barWidth: (width / (candles.length + 1)).clamp(6.0, 18.0),
              rightMarginBars: 0.5,
            );
            final scale = ChartPriceScale.visible(
              candles,
              viewport,
              width,
              height,
            );
            Widget plot(
              ChartViewport viewport,
              ChartPriceScale scale,
              Size plotSize,
            ) {
              try {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: colors.surfaceContainerLowest,
                      child: CustomPaint(
                        painter: _WorkspaceCandles(
                          candles,
                          viewport,
                          scale,
                          const Color(0xff00897b),
                          const Color(0xffe53935),
                        ),
                      ),
                    ),
                    for (final run in runs)
                      PineChartOverlay(
                        frame: run.project(viewport, scale, plotSize.width),
                      ),
                    if (replay != null)
                      for (final key in scriptKeys)
                        PineChartOverlay(
                          frame: PineChartFrame.projectPlayback(
                            playback: replay,
                            scriptKey: key,
                            revealed: revealed,
                            viewport: viewport,
                            priceScale: scale,
                            plotWidth: plotSize.width,
                          ),
                        ),
                  ],
                );
              } on FormatException {
                return const Text('تعذّر عرض نتائج هذا السياق');
              }
            }

            if (navigationWitness) {
              return PineViewportGesturePane(
                candles: candles,
                drawingWitness: drawingWitness,
                revealedOpenUtcMs: List<int>.unmodifiable(
                  revealed.map((row) => row.openUtcMs),
                ),
                plot: plot,
              );
            }
            return plot(viewport, scale, Size(width, height));
          },
        ),
      ),
    );
  }
}

final class _WorkspaceCandles extends CustomPainter {
  const _WorkspaceCandles(
    this.candles,
    this.viewport,
    this.scale,
    this.up,
    this.down,
  );
  final List<TradeCandle> candles;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final Color up, down;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..strokeWidth = 1;
    final halfBody = math.max(0.5, viewport.barWidth * 0.3);
    final (start, end) = viewport.visibleIndices(
      plotWidth: size.width,
      candleCount: candles.length,
      overdraw: 1,
    );
    for (var index = start; index < end; index++) {
      final candle = candles[index];
      final x = viewport.chartX(
        index: index,
        plotWidth: size.width,
        candleCount: candles.length,
      );
      final open = scale.y(candle.open), close = scale.y(candle.close);
      final top = math.min(open, close);
      paint.color = candle.close >= candle.open ? up : down;
      canvas.drawLine(
        Offset(x, scale.y(candle.high)),
        Offset(x, scale.y(candle.low)),
        paint,
      );
      canvas.drawRect(
        Rect.fromLTRB(
          x - halfBody,
          top,
          x + halfBody,
          math.max(top + 1, math.max(open, close)),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WorkspaceCandles oldDelegate) =>
      !identical(candles, oldDelegate.candles) ||
      viewport != oldDelegate.viewport ||
      scale != oldDelegate.scale ||
      up != oldDelegate.up ||
      down != oldDelegate.down;
}
