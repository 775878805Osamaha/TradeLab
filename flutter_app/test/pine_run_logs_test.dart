import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_session.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_run_logs.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

PineResult _run([List<Map<String, Object?>>? events]) => PineResult.fromWire(
      {
        'version': 1,
        'ok': true,
        'cursor': {'mode': 'historical'},
        'timing': <String, Object?>{},
        'output_sha256': 'a' * 64,
        'source_sha256': 'b' * 64,
        if (events != null) 'events': events,
      },
      expectedMode: PineMode.historical,
    );

Map<String, Object?> _event(int i, List<Object?> logs,
        {bool confirmed = true}) =>
    {
      'time': i * 60000,
      'time_close': (i + 1) * 60000,
      'tick': {'bar_index': i, 'confirmed': confirmed, 'logs': logs},
    };

const _code = '//@version=6\nindicator("Local log proof")\n'
    'log.warning("verified sample {0}",bar_index)\nplot(close)\n';

void main() {
  final fonts = Platform.environment['TRADELAB_PINE_LOG_FONT_DIR'];
  final env = Platform.environment;
  const nativeKeys = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES'
  ];
  setUpAll(() async {
    if (fonts == null) return;
    await (FontLoader('monospace')
          ..addFont(Future.value(ByteData.sublistView(
            File('$fonts/NotoSansMono-Regular.ttf').readAsBytesSync(),
          ))))
        .load();
    for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
      await (FontLoader(name)
            ..addFont(Future.value(ByteData.sublistView(
              File('$fonts/$name.ttf').readAsBytesSync(),
            ))))
          .load();
    }
  });

  test(
      'the embedded CPython chart worker keeps diagnostic events in existing wire',
      () async {
    final service = await PineRuntimeService.start(
      bridgePath: env[nativeKeys[0]]!,
      pythonHome: env[nativeKeys[1]]!,
      modulesPath: env[nativeKeys[2]]!,
      workerCount: 1,
    );
    final session = PineChartSession(service, _code);
    try {
      final run = await session.evaluate(
        symbol: 'TEST:PAIR',
        timeframe: '1',
        supplied: [
          for (var i = 0; i < 2; i++)
            PineChartCandle(const TradeCandle(10, 13, 8, 11, sourceVolume: 1),
                i * 60000, (i + 1) * 60000),
        ],
      );
      final values = PineRunLogTail.fromRun(run.result)!;
      expect(values.entries.map((row) => row.text),
          ['[WARNING] verified sample 0', '[WARNING] verified sample 1']);
      expect(values.entries.map((row) => row.openUtcMs), [0, 60000]);
    } finally {
      session.close();
      await service.close();
    }
  },
      skip: nativeKeys.any((key) => env[key] == null)
          ? 'requires explicitly configured real embedded runtime'
          : false);

  test('bounded chronological tail strips only unsafe display control', () {
    final messages = _run([
      _event(0, ['omit']),
      for (var i = 1; i <= 64; i++)
        _event(i, ['رسالة $i\u202e'], confirmed: i != 64),
    ]);
    final result = PineRunLogTail.fromRun(messages)!;
    expect(result.omitted, isTrue);
    expect(result.entries.length, PineRunLogTail.maxRows);
    expect(result.entries.first.text, 'رسالة 1');
    expect(result.entries.last.barIndex, 64);
    expect(result.entries.last.confirmed, isFalse);
    expect(result.entries.last.openUtcMs, 64 * 60000);
  });

  test('distinguishes summary, no messages, bad data and UTF-8 cutoff', () {
    expect(PineRunLogTail.fromRun(_run()), isNull);
    expect(PineRunLogTail.fromRun(_run([_event(0, [])]))!.entries, isEmpty);
    expect(
        PineRunLogTail.fromRun(_run([
          _event(0, [7])
        ])),
        isNull);
    final limited = PineRunLogTail.fromRun(_run([
      _event(0, ['س' * 7000, 'ش' * 2500, 'آخر']),
    ]))!;
    expect(limited.omitted, isTrue);
    expect(limited.entries.map((item) => item.text), ['ش' * 2500, 'آخر']);
  });

  for (final ar in [false, true]) {
    testWidgets('local Pine log viewer respects event retraction ($ar)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(ar ? 320 : 390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final external = Platform.environment['TRADELAB_PINE_LOG_RECEIPT'];
      final run = external != null
          ? PineResult.fromWire(jsonDecode(File(external).readAsStringSync()),
              expectedMode: PineMode.historical)
          : _run([
              _event(0, ['[WARNING] verified sample 0'])
            ]);
      const expected = '[WARNING] verified sample 0';
      final result = PineRunLogTail.fromRun(run)!;
      expect(result.entries.first.text, expected);
      final lease = PineRunLogLease(() => result);
      addTearDown(lease.dispose);
      final script = PineWorkspaceScript(
          id: 'run_log',
          title: 'Local log proof',
          source: _code,
          kind: PineLaneKind.indicator,
          enabled: true);
      const capture = Key('pine-run-log-test-frame');
      await tester.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(ar ? 'ar' : 'en'),
          theme: fonts == null
              ? null
              : ThemeData(
                  fontFamily: 'NotoSans-Regular',
                  fontFamilyFallback: const ['NotoSansArabic-Regular'],
                ),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showPineStrategyEditor(context,
                          workspace: PineWorkspaceSnapshot([script]),
                          script: script,
                          logLease: lease),
                      child: const Text('Open'),
                    ),
                  )),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      Future<void> openLogs() async {
        final direct = find.byKey(const ValueKey('pine-run-logs-open'));
        if (direct.evaluate().isNotEmpty) {
          await tester.tap(direct);
        } else {
          await tester.tap(find.byKey(const ValueKey('pine-editor-more')));
          await tester.pumpAndSettle();
          final tool = find.byKey(const ValueKey('pine-editor-tool-logs'));
          await tester.ensureVisible(tool);
          await tester.tap(tool);
        }
        await tester.pumpAndSettle();
      }

      await openLogs();
      expect(find.text(expected), findsOneWidget);
      expect(find.text(ar ? 'شمعة مغلقة' : 'Confirmed candle'), findsWidgets);
      final folder = Platform.environment['TRADELAB_PINE_LOG_RENDER'];
      if (folder != null) {
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        final png = await tester.runAsync(() async {
          final ui.Image image = await boundary.toImage();
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            return data.buffer
                .asUint8List(data.offsetInBytes, data.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        File('$folder/pine-run-logs-${ar ? 'ar' : 'en'}-Linux.png')
            .writeAsBytesSync(png!);
      }
      if (ar) {
        await tester.tap(find.byTooltip('إغلاق'));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const ValueKey('pine-code-field')), '$_code// draft');
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await openLogs();
      } else {
        lease.retire();
        await tester.pumpAndSettle();
      }
      expect(find.text(expected), findsNothing);
      expect(find.byKey(const ValueKey('pine-run-logs-unavailable')),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
