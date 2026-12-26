import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_controls.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_study_frame.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_studies.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

class _InkStorage implements FlutterSecureStorage {
  String? raw = 'rsi=3';
  bool offline = false;
  bool interrupted = false;
  int writes = 0;

  Future<String?> _read() async {
    if (offline) throw StateError('unavailable');
    return raw;
  }

  Future<void> _save(String value) async {
    if (interrupted) throw StateError('interrupted');
    raw = value;
    writes++;
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #read) return _read();
    if (call.memberName == #write) return _save(call.namedArguments[#value] as String);
    throw StateError('unexpected operation');
  }
}

void main() {
  for (final fault in ['offline', 'duplicate', 'unknown', 'invalid', 'race', 'interrupted']) {
    testWidgets('study ink keeps prior bytes on $fault and permits recovery', (tester) async {
      final storage = _InkStorage();
      storage.offline = fault == 'offline';
      storage.interrupted = fault == 'interrupted';
      if (fault == 'duplicate') storage.raw = 'rsi=3,rsi=8';
      if (fault == 'unknown') storage.raw = 'rsi=3,future=2';
      if (fault == 'invalid') storage.raw = 'rsi=9';
      final rsi = preview34Indicators.firstWhere((item) => item.id == 'rsi');
      Widget pane() => MaterialApp(home: Scaffold(body: Preview34StudyPane(
        storage: storage,
        studies: [Preview34Study(rsi, [(bar: 0, values: <num?>[45])])],
      )));
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      final edit = find.byKey(const ValueKey('study-style-rsi'));
      await tester.pumpWidget(pane());
      await tester.pumpAndSettle();
      if (fault == 'race' || fault == 'interrupted') {
        await tap(edit);
        await tap(find.text('Violet'));
        if (fault == 'race') storage.raw = 'rsi=4';
        await tap(find.text('Save'));
        expect(storage.raw, fault == 'race' ? 'rsi=4' : 'rsi=3');
      } else {
        final original = storage.raw;
        storage.offline = false;
        await tap(edit);
        expect(find.text('Save'), findsNothing);
        expect(storage.raw, original);
        if (fault != 'offline') {
          storage.raw = 'rsi=3';
          await tap(edit);
        }
      }
      expect(storage.writes, 0);
      storage.interrupted = false;
      await tap(edit);
      await tap(find.text('Violet'));
      await tap(find.text('Save'));
      expect(storage.writes, 1);
      expect(storage.raw, fault == 'race' ? 'rsi=7' : 'rsi=6');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(pane());
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('RSI 45.0000')).style?.color,
          const Color(0xff9575ee));
    });
  }

  testWidgets('study layout keeps unknown presets until a readable retry',
      (tester) async {
    const key = 'preview34.study.preset.v1.ETHUSDT.5m';
    const storage = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({key: 'future-mode'});
    expect(await Preview34StudyPresets.read('ETHUSDT', '5m'), isNull);
    await Preview34StudyPresets.save('ETHUSDT', '5m', Preview34StudyHeight.compact);
    expect(await storage.read(key: key), 'future-mode');
    FlutterSecureStorage.setMockInitialValues({key: 'expanded'});
    await Preview34StudyPresets.save('ETHUSDT', '5m', Preview34StudyHeight.compact);
    expect(await storage.read(key: key), 'compact');
  });

  testWidgets('preset writes drain before remount, isolated by symbol and frame', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'preview34.study.preset.v1.ETHUSDT.5m': 'unknown'});
    final first = Preview34StudyPresets.save('BTCUSDT', '5m', Preview34StudyHeight.balanced);
    final second = Preview34StudyPresets.save('BTCUSDT', '5m', Preview34StudyHeight.expanded);
    expect(await Preview34StudyPresets.read('BTCUSDT', '5m'), Preview34StudyHeight.expanded);
    await Future.wait([first, second]);
    expect(await Preview34StudyPresets.read('BTCUSDT', '1m'), isNull);
    expect(await Preview34StudyPresets.read('ETHUSDT', '5m'), isNull);
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('axis reports its real domain and does not pad flat studies', () {
    expect(preview34StudyAxisTicks(0, 100, 55), [80, 50, 20]);
    expect(preview34StudyAxisTicks(-10, 10, 30), [0]);
    expect(preview34StudyAxisTicks(500, 500, 55), [500]);
    expect(preview34StudyAxisTicks(0, double.infinity, 55), isEmpty);
    expect(preview34StudyAxisTicks(0, 100, 0), isEmpty);
  });

  testWidgets('primary series style survives pane remount', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final rsi = preview34Indicators.firstWhere((item)=>item.id=='rsi');
    Widget chart()=>MaterialApp(home:Scaffold(body:Preview34StudyPane(studies:[
      Preview34Study(rsi,[(bar:0,values:<num?>[45])]),
    ])));
    await tester.pumpWidget(chart());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('study-style-rsi')));
    await tester.pumpAndSettle();
    for(final label in ['Violet','3.0 px','Save']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chart());
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('RSI 45.0000')).style?.color,const Color(0xff9575ee));
    await tester.tap(find.byKey(const ValueKey('study-style-rsi')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip,'3.0 px')).selected,isTrue);
  });

  testWidgets('scoped study ink inherits v1 without changing another frame or Replay', (tester) async {
    const legacy = 'preview34.study.ink.v1';
    FlutterSecureStorage.setMockInitialValues({legacy: 'rsi=3'});
    final rsi = preview34Indicators.firstWhere((item) => item.id == 'rsi');
    Future<void> show(String symbol, String interval, {bool replay = false}) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34StudyPane(
        styleScope: replay ? null : (symbol: symbol, interval: interval),
        persistStyle: !replay,
        studies: [Preview34Study(rsi, [(bar: 0, values: <num?>[45])])],
      ))));
      await tester.pumpAndSettle();
    }
    Future<void> violet() async {
      await tester.tap(find.byKey(const ValueKey('study-style-rsi')));
      await tester.pumpAndSettle();
      for (final text in ['Violet', 'Save']) {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }
    }
    Color? ink() => tester.widget<Text>(find.text('RSI 45.0000')).style?.color;
    await show('BTCUSDT', '5m');
    final previous = ink();
    await violet();
    expect(ink(), const Color(0xff9575ee));
    await show('ETHUSDT', '5m');
    expect(ink(), previous);
    await show('BTCUSDT', '1m');
    expect(ink(), previous);
    await show('BTCUSDT', '5m', replay: true);
    await violet();
    expect(await const FlutterSecureStorage().read(key: legacy), 'rsi=3');
    await tester.pumpWidget(const SizedBox());
    await show('BTCUSDT', '5m');
    expect(ink(), const Color(0xff9575ee));
  });

  testWidgets('indicator legend identifies each confirmed plot independently', (
    tester,
  ) async {
    final macd = preview34Indicators.firstWhere((item) => item.id == 'macd');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 320,
            height: 124,
            child: Preview34StudyPane(
              studies: [
                Preview34Study(macd, [
                  (bar: 0, values: <num?>[1, 2, null]),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
    final legend = find.byKey(const ValueKey('preview34-study-legend'));
    expect(legend, findsOneWidget);
    expect(
      find.descendant(of: legend, matching: find.text('MACD 1.00000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: legend, matching: find.text('Signal 2.00000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: legend, matching: find.text('Histogram —')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final rtl in [false, true]) {
    testWidgets('removed study cannot reclaim selection or hide on re-add rtl=$rtl', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final rsi = preview34Indicators.firstWhere((item) => item.id == 'rsi');
      final macd = preview34Indicators.firstWhere((item) => item.id == 'macd');
      Widget host(int scope, {bool both = true}) => MaterialApp(
        locale: Locale(rtl ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: Preview34StudyPane(
          visibilityScope: scope,
          studies: [
            Preview34Study(rsi, [(bar: 0, values: <num?>[45])]),
            if (both) Preview34Study(macd, [(bar: 0, values: <num?>[3, 1, 2])]),
          ],
        )),
      );
      final select = find.byKey(const ValueKey('preview34-study-select-macd'));
      final eye = find.byKey(const ValueKey('preview34-study-visibility-macd'));
      final series = find.byKey(const ValueKey('preview34-study-axis-and-series'));
      await tester.pumpWidget(host(1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.tap(eye);
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(1));
      expect(series, findsNothing);
      await tester.pumpWidget(host(1, both: false));
      await tester.pumpWidget(host(1));
      expect(eye, findsNothing);
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      expect(eye, findsOneWidget);
      expect(series, findsOneWidget);
      await tester.pumpWidget(host(2));
      expect(eye, findsNothing);
      expect(find.byKey(const ValueKey('study-style-rsi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('compact study eye stays reachable and scope bound: rtl=$rtl', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        final width = preview34Indicators.firstWhere((item) => item.id == 'kcw');
        const seriesKey = ValueKey('preview34-study-axis-and-series');
        final label = width.name;
        final hide = rtl ? 'إخفاء: $label' : 'Hide: $label';
        final show = rtl ? 'إظهار: $label' : 'Show: $label';

        Widget host(int? scope, {bool cursorOnly = false}) => MaterialApp(
          theme: ThemeData(brightness: rtl ? Brightness.dark : Brightness.light),
          locale: Locale(rtl ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.25),
            ),
            child: child!,
          ),
          home: Center(
            child: SizedBox(
              width: 240,
              height: 106,
              child: Preview34StudyPane(
                visibilityScope: scope,
                studies: [
                  Preview34Study(
                    width,
                    [(bar: 0, values: <num?>[.02])],
                    currentOnly: cursorOnly,
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.pumpWidget(host(101));
        final eye = find.bySemanticsLabel(hide);
        expect(eye, findsOneWidget);
        expect(tester.getSize(eye).shortestSide, greaterThanOrEqualTo(44));
        final eyeRect = tester.getRect(eye);
        await tester.tap(eye);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(show), findsOneWidget);
        expect(tester.getRect(find.bySemanticsLabel(show)), eyeRect);
        expect(find.byKey(seriesKey), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(host(102));
        expect(eye, findsOneWidget);
        expect(find.byKey(seriesKey), findsOneWidget);
        await tester.pumpWidget(host(null, cursorOnly: true));
        expect(eye, findsNothing);
        expect(find.bySemanticsLabel(show), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('study height restores per market and never overrides Replay',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'preview34.study.height.v1.ETHUSDT.5m.balanced': 'Infinity',
    });
    const panel = Key('stored-study');
    final grip = find.byKey(const Key('preview34-study-resize-handle'));
    double height() => tester.getSize(find.byKey(panel)).height;
    Future<void> show({String symbol = 'BTCUSDT', String interval = '5m',
        bool replay = false, double available = 400}) async {
      await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
        width: 320, height: available,
        child: Preview34StudyFrame(
          layoutScope: (symbol: symbol, interval: interval),
          price: const SizedBox(), study: const SizedBox(key: panel),
          preset: Preview34StudyHeight.balanced, replay: replay,
        ),
      ))));
      await tester.pumpAndSettle();
    }
    await show();
    expect(height(), 140);
    await tester.drag(grip, const Offset(0, -125));
    await tester.pumpAndSettle();
    expect(height(), 228);
    await tester.pumpWidget(const SizedBox.shrink());
    await show();
    expect(height(), 228);
    await show(available: 330);
    expect(height(), 158);
    await show(replay: true);
    expect(height(), 57);
    expect(grip, findsNothing);
    await show(interval: '1m');
    expect(height(), 140);
    await show(symbol: 'ETHUSDT');
    expect(height(), 140);
    await tester.drag(grip, const Offset(0, -125));
    await tester.pumpAndSettle();
    expect(height(), 228);
    expect(await const FlutterSecureStorage().read(
      key: 'preview34.study.height.v1.ETHUSDT.5m.balanced',
    ), 'Infinity');
    await show();
    expect(height(), 228);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drag adjusts only price/study viewport, bounded both ways', (
    tester,
  ) async {
    const divider = Key('preview34-study-resize-handle');
    const price = Key('price-test');
    const study = Key('study-test');
    Widget host(
      double height, {
      bool replay = false,
      Preview34StudyHeight preset = Preview34StudyHeight.balanced,
    }) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 320,
          height: height,
          child: Preview34StudyFrame(
            price: const SizedBox(key: price),
            study: const SizedBox(key: study),
            preset: preset,
            replay: replay,
          ),
        ),
      ),
    );

    await tester.pumpWidget(host(400));
    expect(tester.getSize(find.byKey(divider)).height, 44);
    expect(tester.getSize(find.byKey(study)).height, 140);
    final priceElement = tester.element(find.byKey(price));
    final studyElement = tester.element(find.byKey(study));
    await tester.drag(find.byKey(divider), const Offset(0, -125));
    await tester.pump();
    expect(tester.getSize(find.byKey(price)).height, 128);
    expect(tester.getSize(find.byKey(study)).height, 228);
    expect(tester.element(find.byKey(price)), same(priceElement));
    expect(tester.element(find.byKey(study)), same(studyElement));

    await tester.drag(find.byKey(divider), const Offset(0, 240));
    await tester.pump();
    expect(tester.getSize(find.byKey(study)).height, 106);
    await tester.pumpWidget(host(400, replay: true));
    expect(find.byKey(divider), findsNothing);
    expect(tester.getSize(find.byKey(study)).height, 57);
    await tester.pumpWidget(host(240));
    expect(find.byKey(divider), findsNothing);
    expect(tester.getSize(find.byKey(price)).height, 128);
    await tester.pumpWidget(host(400, preset: Preview34StudyHeight.expanded));
    expect(tester.getSize(find.byKey(study)).height, 174);
    expect(tester.takeException(), isNull);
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
  }) => PineReplayPlaybackFrame.fromReply(cursor, candles.length, {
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

  testWidgets('rewind drops the future legend while keeping the price element',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    const price = Key('rewind-price');
    Future<void> show(PineReplayPlaybackFrame? frame) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: Preview34StudyFrame(
          price: const SizedBox(key: price),
          preset: Preview34StudyHeight.expanded,
          replay: true,
          study: frame == null ? null : Preview34StudyPane(
            studies: [Preview34Study.replay(rsi, frame, candles)],
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview34-study-axis-and-series')), findsNothing);
      expect(find.byKey(const Key('preview34-study-resize-handle')), findsNothing);
    }
    await show(reply(3, 2, value: 89.0));
    final element = tester.element(find.byKey(price));
    expect(find.textContaining('89.0000'), findsOneWidget);
    await show(null);
    expect(find.byKey(const Key('preview34-study-legend')), findsNothing);
    await show(reply(1, 0, close: 180, value: 89.0));
    expect(find.textContaining('89.0000'), findsNothing);
    await show(reply(1, 0, value: 32.0));
    expect(find.textContaining('32.0000'), findsOneWidget);
    expect(tester.element(find.byKey(price)), same(element));
    expect(tester.takeException(), isNull);
  });

  test('study pane only gets the confirmed Replay value at its cursor', () {
    final atTwo = Preview34Study.replay(rsi, reply(2, 1), candles);
    final backward = Preview34Study.replay(
      rsi,
      reply(1, 0, value: null),
      candles,
    );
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

  test('a reused plot id cannot silently swap MACD curves and histogram', () {
    final macd = preview34Indicators.singleWhere((item) => item.id == 'macd');
    PineReplayPlaybackFrame receipt(List<List<Object?>> plots) =>
        PineReplayPlaybackFrame.fromReply(1, candles.length, {
          'ok': true,
          'cursor': 1,
          'length': candles.length,
          'drawings': <String, Object?>{macd.workspaceId: []},
          'frame': {
            'cursor': 1,
            'time_close': candles.first.closeUtcMs,
            'scripts': [
              [
                macd.workspaceId,
                {'bar_index': 0, 'confirmed': true, 'plots': plots},
                null,
              ],
            ],
          },
        });
    const same = [
      ['MACD', 0.125],
      ['Signal', null],
      ['Histogram', -0.25],
    ];
    expect(
      Preview34Study.replay(macd, receipt(same), candles).rows.single.values,
      [0.125, null, -0.25],
    );
    for (final corrupt in [
      [same[0], same[2], same[1]],
      [same[0], same[0], same[2]],
      [same[0], same[1]],
      [
        ['Unrelated', 9],
        same[1],
        same[2],
      ],
    ]) {
      expect(
        Preview34Study.replay(macd, receipt(corrupt), candles).rows,
        isEmpty,
      );
    }
  });

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every(env.containsKey);
  test('every managed pane accepts its native Pine plot schema only', () async {
    final service = await PineRuntimeService.start(
      directJsonWire: true,
      bridgePath: env['TRADELAB_PINE_BRIDGE']!,
      pythonHome: env['TRADELAB_PY_HOME']!,
      modulesPath: env['TRADELAB_PINE_MODULES']!,
    );
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final bars = [
      for (var i = 0; i < 80; i++)
        PineChartCandle(
          TradeCandle(
            100.0 + i,
            102.0 + i,
            99.0 + i,
            101.0 + i,
            sourceVolume: 10.0 + i,
          ),
          1700000000000 + i * 60000,
          1700000000000 + (i + 1) * 60000,
        ),
    ];
    final channels = preview34Indicators.firstWhere((item) => item.id == 'kc');
    final width = preview34Indicators.firstWhere((item) => item.id == 'kcw');
    final options = <String, num>{'Length': 3, 'Multiplier': 2.0};
    final keltner = await manager.evaluate(
      workspace: PineWorkspaceSnapshot(
          [channels.bind(options), width.bind(options)]),
      symbol: 'TEST:PAIR',
      timeframe: '1',
      candles: bars,
    );
    final price = keltner.firstWhere((lane) => lane.script.id == channels.workspaceId);
    final study = keltner.firstWhere((lane) => lane.script.id == width.workspaceId);
    expect(price.error, isNull);
    expect(study.error, isNull);
    expect(preview34ManagedStudy(price.script), isNull);
    final last = price.run!.result.events.last['tick'] as Map<String, Object?>;
    final values = (last['plots'] as List<Object?>).cast<List<Object?>>();
    expect(values.map((point) => point.first), ['Basis', 'Upper', 'Lower']);
    final basis = values[0][1] as num;
    expect(basis, closeTo(179, 1e-10));
    final delta = (values[1][1] as num) - (values[2][1] as num);
    expect(delta, closeTo(12, 1e-10));
    expect(Preview34Study.historical(width, study, bars).rows.last.values.single,
        closeTo(delta / basis, 1e-12));

    final ema = preview34Indicators.firstWhere((item)=>item.id=='ema');
    for(final projection in [StudyPrice.high,StudyPrice.close]) {
      final script = ema.bind({'Length':3},price:projection);
      final result = await manager.evaluate(workspace:PineWorkspaceSnapshot([script]),
          symbol:'TEST:PAIR',timeframe:'1',candles:bars);
      expect(result.single.error,isNull);
      final tick = result.single.run!.result.events.last['tick'] as Map<String,Object?>;
      final plot = (tick['plots'] as List<Object?>).single as List<Object?>;
      expect(plot[1],closeTo(projection==StudyPrice.high ? 180 : 179,1e-9));
    }

    final expected = preview34Indicators.where((item) => item.panelOnly);
    expect(expected.map((item) => item.id), unorderedEquals([
      'kcw', 'rsi', 'cci', 'wpr', 'tsi', 'macd', 'adx', 'dmi', 'atr',
      'stochastic', 'volume', 'rvol', 'stoch-rsi', 'mfi', 'roc',
    ]));
    for (final item in expected) {
      // A linear rise gives a zero RSI range. The last downtick makes
      // Stochastic RSI defined only on the final candle.
      final sample = item.id != 'stoch-rsi' ? bars : [
        ...bars.take(79),
        PineChartCandle(
          TradeCandle(179, 181, 178, 178, sourceVolume: 89),
          bars.last.openUtcMs,
          bars.last.closeUtcMs,
        ),
      ];
      final script = item.bind({
        for (final field in item.inputs) field.name: field.initial,
      });
      final evaluated = await manager.evaluate(
        workspace: PineWorkspaceSnapshot([script]),
        symbol: 'TEST:PAIR',
        timeframe: '1',
        candles: sample,
      );
      final lane = evaluated.single;
      expect(lane.error, isNull, reason: item.id);
      final result = Preview34Study.historical(item, lane, sample);
      expect(result.rows, hasLength(80), reason: item.id);
      expect(result.rows.last.values.first, isNotNull, reason: item.id);
      final last = result.rows.last.values.first;
      // Same admitted linear OHLC sequence used for unrelated studies.
      switch (item.id) {
        case 'roc':
          expect(result.rows[13].values.single, isNull);
          expect(result.rows[14].values.single, closeTo(1400 / 101, 1e-10));
          expect(last, closeTo(1400 / 166, 1e-10));
        case 'stoch-rsi':
          expect(result.rows[78].values.single, isNull);
          expect(last, closeTo(0, 1e-10));
        case 'mfi':
          expect(last, closeTo(100, 1e-10));
        case 'rvol':
          expect(last, closeTo(89 / 79.5, 1e-10));
        case 'cci':
          expect(last, closeTo(126.6666666667, 1e-7));
        case 'wpr':
          expect(last, closeTo(-6.25, 1e-10));
        case 'tsi':
          expect(last, closeTo(1, 1e-10));
      }
      if (item.legacySource case final source?) {
        final legacy = PineWorkspaceScript(
          id: item.workspaceId,
          title: item.name,
          kind: PineLaneKind.indicator,
          source: source,
        );
        Future<List<Preview34StudyRow>> rows(PineWorkspaceScript entry) async {
          final lanes = await manager.evaluate(
            workspace: PineWorkspaceSnapshot([entry]),
            symbol: 'TEST:PAIR',
            timeframe: '1',
            candles: sample,
          );
          expect(lanes.single.error, isNull, reason: item.id);
          return Preview34Study.historical(item, lanes.single, sample).rows;
        }

        final original = await rows(legacy);
        expect(original, hasLength(80));
        expect(
          original.map((row) => row.values),
          result.rows.map((row) => row.values),
        );
        final settings = {
          for (final field in item.inputs) field.name: field.initial,
        };
        settings[item.id == 'macd' ? 'Fast' : '%K smoothing'] = 6;
        final changed = await rows(item.bind(settings));
        expect(changed, hasLength(80));
        expect(
          changed.map((row) => row.values),
          isNot(equals(original.map((row) => row.values))),
        );
      }
      final errored = PineWorkspaceLane(script, run: lane.run, error: 'failed');
      expect(Preview34Study.historical(item, errored, sample).rows, isEmpty);
      final otherScript = PineWorkspaceScript(
        id: 'not_the_catalog_script',
        title: script.title,
        kind: script.kind,
        source: script.source,
      );
      final stale = PineWorkspaceLane(otherScript, run: lane.run);
      expect(Preview34Study.historical(item, stale, sample).rows, isEmpty);
    }
  }, skip: !hasNative);
}
