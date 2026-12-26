// Host-only raster witness for the opt-in chart wiring, not a TradingView image.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

class _Binding extends WidgetsFlutterBinding {
  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) =>
      const ViewConfiguration(
        logicalConstraints: BoxConstraints.tightFor(width: 393, height: 540),
        physicalConstraints: BoxConstraints.tightFor(width: 786, height: 1080),
        devicePixelRatio: 2,
      );
}

Widget _pane(BuildContext root) {
  Widget? found;
  void walk(Element e) {
    if (e.widget is PineViewportGesturePane) found = e.widget;
    e.visitChildren(walk);
  }

  walk(root as Element);
  return found ?? (throw StateError('missing actual workspace viewport'));
}

void _require(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<void> main() async {
  final binding = _Binding();
  final root = GlobalKey();
  final rows = <PineChartCandle>[
    for (var i = 0; i < 71; i++)
      PineChartCandle(
        TradeCandle(
          100 + i.toDouble(),
          103 + i.toDouble(),
          95 + i.toDouble(),
          101 + i.toDouble(),
          sourceVolume: i == 70 ? null : 40 + i.toDouble(),
        ),
        300000 * i,
        300000 * (i + 1),
      ),
  ];
  Future<void> scene(
    String name,
    int cursor, {
    required String? title,
    bool dark = false,
    bool save = false,
  }) async {
    runApp(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: RepaintBoundary(
          key: root,
          child: Scaffold(
            body: PineWorkspaceChart.replay(
              playback: PineReplayPlaybackFrame.fromReply(cursor, rows.length, {
                'ok': true,
                'cursor': cursor,
                'length': rows.length,
                'frame': {
                  'cursor': cursor,
                  'time_close': rows[cursor - 1].closeUtcMs,
                  'scripts': <Object?>[],
                },
                'drawings': <String, Object?>{},
              }),
              supplied: rows,
              navigationWitness: true,
              drawingWitness: true,
              fullWitnessLabel: title,
            ),
          ),
        ),
      ),
    );
    await binding.endOfFrame;
    final pane = _pane(root.currentContext!) as PineViewportGesturePane;
    _require(pane.candles.length == cursor, 'future input reached chart');
    if (title == null) {
      _require(pane.witnessStyle == null, 'default path changed');
    } else {
      final style = pane.witnessStyle!;
      _require(
        style.calendarGrid && style.editDrawings && style.fling,
        'features not activated',
      );
      _require(style.chrome?.title == title, 'context title');
      final volumes = style.chrome!.volumesFor(cursor);
      if (cursor == 71) {
        _require(volumes == null, 'unknown volume was manufactured');
      } else {
        _require(
          volumes?.length == cursor && volumes?.last == 39 + cursor,
          'wrong volume prefix',
        );
      }
    }
    if (save) {
      final boundary =
          root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        _require(
          image.width == 786 && image.height == 1080 && data != null,
          'DPR raster dimensions',
        );
        await File(name).writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }
  }

  await scene('workspace-baseline.png', 70, title: null, save: true);
  await scene(
    'workspace-enhanced-light.png',
    70,
    title: 'SYNTH:BTC · 5m',
    save: true,
  );
  await scene(
    'workspace-enhanced-dark.png',
    20,
    title: 'SYNTH:ETH · 15m',
    dark: true,
    save: true,
  );
  await scene('workspace-missing-volume.png', 71, title: 'SYNTH:ETH · 15m');
  stdout.writeln(
    jsonEncode({
      'workspace_chart_cases': 4,
      'preserved_default': true,
      'bounded_revealed_volume': true,
      'known_and_unknown_volume_verified': true,
      'enhanced_grid_chrome_fling_and_edit': true,
      'raster_width': 786,
      'raster_height': 1080,
      'android_performance_evidence': false,
    }),
  );
  exit(0);
}
