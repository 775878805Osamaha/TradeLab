import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_broker_markers.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _origin = 1700000400000;
const _step = 300000;
const _host = MethodChannel('tradelab.engineering33');

PineBar _peer(int cursor, double level) => PineBar(
      openUtcMs: _origin + (cursor - 2) * _step,
      closeUtcMs: _origin + cursor * _step,
      open: level,
      high: level,
      low: level,
      close: level,
      volume: 1,
    );

PineFeed _feed(Iterable<PineBar> bars, {String frame = '10'}) => PineFeed(
      symbol: 'TEST:PEER',
      timeframe: frame,
      bars: bars,
    );

PreviewFixture _fixture(List<PineFeed> feeds, {bool asImport = true}) =>
    PreviewFixture(
      'Synthetic closed fixture (not an original strategy)',
      asImport ? 'TEST:LOCAL' : 'BINANCE:BTCUSDT',
      '5',
      List.unmodifiable([
        for (var i = 0; i < 64; i++)
          PineChartCandle(
            TradeCandle(100, 101, 99, 100, sourceVolume: 1),
            _origin + i * _step,
            _origin + (i + 1) * _step,
          ),
      ]),
      List.unmodifiable(feeds),
      asImport
          ? PineWorkspaceScript(
              id: 'ahv10', // Catalog routing label, never a provenance claim.
              title: 'Synthetic companion strategy',
              kind: PineLaneKind.strategy,
              source: '''
//@version=6
strategy("Synthetic companion strategy", process_orders_on_close=true)
sealed = request.security("TEST:PEER", "10", close, lookahead=barmerge.lookahead_off)
plot(sealed, "Sealed companion")
if sealed >= 222 and strategy.position_size == 0
    strategy.entry("sim", strategy.long, qty=1)
''',
            )
          : null,
    );

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 220; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Expected Preview companion state not reached');
}

void main() {
  test('companion envelope preserves sealed rows and refuses future or alias',
      () {
    final peer = _feed([_peer(2, 111), _peer(62, 999)]);
    final series = preparePreview34ReplaySeries(_fixture([peer]));
    expect(series['feeds'], [peer.wire()]);
    expect(series['rows'], hasLength(64));
    expect(
        preparePreview34ReplaySeries(_fixture([])).containsKey('feeds'), false);
    for (final invalid in [
      [
        _feed([_peer(66, 999)])
      ], // Beyond the entire chart, not merely the cursor.
      [
        _feed([_peer(3, 999)])
      ], // Off the 10-minute grid.
      [
        _feed([_peer(2, 111), _peer(2, 222)])
      ], // Duplicate interval.
      [
        _feed([_peer(2, 111)], frame: '1D')
      ], // Non-fixed companion spelling.
      [peer, peer],
    ]) {
      expect(() => preparePreview34ReplaySeries(_fixture(invalid)),
          throwsFormatException);
    }
  });

  test('Replay marker refuses future, foreign and malformed receipts', () {
    final local = _fixture([]);
    final candle = local.candles.first;
    List<Object> lane({
      int? time,
      int filled = 0,
      int submitted = 0,
      String script = 'ahv10',
      String price = '100',
    }) =>
        [
          script,
          {'bar_index': 0, 'confirmed': true},
          {
            'time': time ?? candle.openUtcMs,
            'time_close': candle.closeUtcMs,
            'post_fill': {
              'fills': [
                {
                  'filled_bar': filled,
                  'submitted_bar': submitted,
                  'price': price,
                  'quantity': '1',
                  'fee': '0',
                  'action': 'entry',
                  'side': 'buy',
                },
              ],
            },
          },
        ];
    PineReplayPlaybackFrame frame(List<Object> actual) =>
        PineReplayPlaybackFrame.fromReply(1, 64, {
          'ok': true,
          'cursor': 1,
          'length': 64,
          'frame': {
            'cursor': 1,
            'time_close': candle.closeUtcMs,
            'scripts': [actual],
          },
          'drawings': <String, Object?>{},
        });
    var marks = preview34ReplayConfirmedFills(
        frame(lane()), local.candles, [local.script!]);
    expect(marks.single.candle, same(candle));
    for (final bad in [
      lane(time: candle.closeUtcMs),
      lane(filled: 1),
      lane(submitted: 1),
      lane(script: 'wrong'),
      lane(price: 'Infinity'),
    ]) {
      marks = preview34ReplayConfirmedFills(
          frame(bad), local.candles, [local.script!]);
      expect(marks, isEmpty);
    }
  });

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every(env.containsKey);

  testWidgets(
      'owner fixture Replay exposes only the companion closed at current cursor',
      (
    tester,
  ) async {
    final directory =
        Directory.systemTemp.createTempSync('preview-peer-public-');
    final symbols = ValueNotifier<TradeSymbol?>(null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        _host,
        (call) async => <String, String>{
              'bridge': env['TRADELAB_PINE_BRIDGE']!,
              'python': env['TRADELAB_PY_HOME']!,
              'modules': env['TRADELAB_PINE_MODULES']!,
              'work': directory.path,
            });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_host, null);
      symbols.dispose();
      directory.deleteSync(recursive: true);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final local = _fixture([
      _feed([_peer(58, 111), _peer(60, 222), _peer(62, 999)]),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Preview34ChartScreen(
          active: true,
          symbols: symbols,
          onAccount: () {},
          onImmersive: (_) {},
          loadMarket: (_, __) async => _fixture([], asImport: false),
          importLocal: (_) async => local,
        ),
      ),
    ));
    final chart = find.byType(PineWorkspaceChart);
    await _waitFor(tester, () => chart.evaluate().isNotEmpty);
    await tester.tap(find.byKey(const Key('preview34-pine')));
    final library = find.text('Private script library');
    await _waitFor(tester, () => library.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.ensureVisible(library);
    await tester.tap(library);
    final entry = find.byKey(const ValueKey('preview34-open-local-ahv10'));
    await _waitFor(tester, () => entry.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await _waitFor(
        tester,
        () =>
            chart.evaluate().length == 1 &&
            (tester.widget<PineWorkspaceChart>(chart).fullWitnessLabel ?? '')
                .contains('TEST:LOCAL'));
    await tester.tap(find.byKey(const Key('preview34-replay')));

    Future<List<Object?>> stateAt(int cursor) async {
      await _waitFor(
          tester,
          () =>
              chart.evaluate().length == 1 &&
              tester.widget<PineWorkspaceChart>(chart).playback?.cursor ==
                  cursor);
      final playback = tester.widget<PineWorkspaceChart>(chart).playback!;
      final scripts = playback.frame['scripts']! as List<Object?>;
      final lane = scripts.single! as List<Object?>;
      final tick = lane[1]! as Map<String, Object?>;
      final plots = tick['plots']! as List<Object?>;
      expect(lane[0], 'ahv10');
      expect(tick['bar_index'], cursor - 1);
      return [(plots.single! as List<Object?>)[1], lane[2]];
    }

    final edge = await stateAt(60);
    expect(edge.first, 222);
    final receipt = edge.last! as Map<String, Object?>;
    final post = receipt['post_fill']! as Map<String, Object?>;
    expect(post['fills'], hasLength(1));
    final marker =
        tester.widget<PineWorkspaceChart>(chart).confirmedBrokerFills.single;
    expect(marker.bar, 59);
    expect(marker.candle, same(local.candles[59]));

    final previous = find.byKey(const Key('preview34-replay-previous'));
    await tester.tap(previous);
    final rewound = await stateAt(59);
    expect(rewound.first, 111);
    final earlier = rewound.last! as Map<String, Object?>;
    final earlierPost = earlier['post_fill']! as Map<String, Object?>;
    expect(earlierPost['fills'], isEmpty);
    expect(earlierPost['position'], isNull);
    expect(
        tester.widget<PineWorkspaceChart>(chart).confirmedBrokerFills, isEmpty);

    final next = find.byKey(const Key('preview34-replay-next'));
    await tester.tap(next);
    expect((await stateAt(60)).first, 222);
    await tester.tap(next);
    expect((await stateAt(61)).first, 222);
    await tester.tap(next);
    expect((await stateAt(62)).first, 999);
    expect(tester.takeException(), isNull);
    expect(File('${directory.path}/editor.json').existsSync(), false);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
  }, skip: !hasNative);
}
