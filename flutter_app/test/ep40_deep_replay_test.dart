import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_replay.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _step = 180000;
const _start = 1735689600000;
const _initial = _start + 256 * _step;

final class _Replay implements Preview34BoundedDeepReplayDriver {
  final requests = <(int, Completer<List<PineChartCandle>>)>[];
  @override
  int get firstOpenUtcMs => _start;
  @override
  int get durationMs => _step;
  @override
  String get interval => '3m';
  @override
  int get sealedThroughMs => _initial + 8 * _step;
  @override
  String get seriesIdentity => 'TEST · 3m';
  @override
  Future<List<PineChartCandle>> read(int closeUtcMs) {
    final waiter = Completer<List<PineChartCandle>>();
    requests.add((closeUtcMs, waiter));
    return waiter.future;
  }

  @override
  void cancel() {}
  @override
  void close() {}

  void deliver(int target) {
    expect(requests.last.$1, target);
    requests.last.$2.complete([
      for (var i = preview34DeepReplayRows; i > 0; i--)
        PineChartCandle(const TradeCandle(98, 103, 95, 100, sourceVolume: 7),
            target - i * _step, target - (i - 1) * _step),
    ]);
  }
}

// Instrument a retired completion without requiring a real provider.
final class _RetiredPage extends ListBase<PineChartCandle> {
  int visits = 0;
  @override
  int get length {
    visits++;
    return 0;
  }
  @override
  set length(int value) => throw UnsupportedError('fixed');
  @override
  PineChartCandle operator [](int index) => throw RangeError.index(index, this);
  @override
  void operator []=(int index, PineChartCandle value) => throw UnsupportedError('fixed');
}

void main() {
  for (final ar in [false, true]) {
    testWidgets('Deep Replay reuses a verified page only until the next commit ar=$ar', (t) async {
      final driver = _Replay();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 800);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
        home: Scaffold(body: Preview34DeepReplayPane(
          driver: driver, initialCloseUtcMs: _initial, onExit: () {},
        )),
      ));
      await t.pumpAndSettle();
      driver.deliver(_initial);
      await t.pumpAndSettle();
      final chart = find.byType(PineWorkspaceChart);
      PineWorkspaceChart page() => t.widget<PineWorkspaceChart>(chart);
      List<TradeCandle> projection() =>
          t.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane)).candles;
      final original = page();
      final candles = projection();
      expect(candles, hasLength(preview34DeepReplayRows));
      final before = t.getRect(chart);
      Future<void> press(String id) async {
        await t.tap(find.byKey(Key('preview34-deep-replay-$id')));
        await t.pump();
      }
      for (var i = 0; i < 12; i++) {
        await press('speed');
        expect(page(), same(original));
        expect(projection(), same(candles));
      }
      await press('play');
      await t.pump(const Duration(milliseconds: 100));
      await press('play');
      await t.pump(const Duration(seconds: 1));
      expect(driver.requests, hasLength(1));
      expect(page(), same(original));
      expect(projection(), same(candles));
      expect(t.getRect(chart), before);
      await press('next');
      expect(page(), same(original));
      expect(projection(), same(candles));
      expect(driver.requests.last.$1, _initial + _step);
      await press('cancel');
      final retired = _RetiredPage();
      driver.requests.last.$2.complete(retired);
      await t.pumpAndSettle();
      expect(retired.visits, 0, reason: 'Cancellation should precede validation');
      expect(page(), same(original));
      await press('next');
      driver.deliver(_initial + _step);
      await t.pumpAndSettle();
      expect(page(), isNot(same(original)));
      expect(projection(), isNot(same(candles)));
      expect(page().historicalCandles.last.closeUtcMs, _initial + _step);
      await press('back');
      expect(chart, findsNothing);
      final hidden = find.byType(PineWorkspaceChart, skipOffstage: false);
      expect(hidden, findsOneWidget);
      final ticker = find.byKey(const Key('preview34-deep-replay-frame-ticker'),
          skipOffstage: false);
      expect(t.widget<TickerMode>(ticker).enabled, isFalse);
      driver.deliver(_initial);
      await t.pumpAndSettle();
      expect(t.widget<TickerMode>(ticker).enabled, isTrue);
      expect(page().historicalCandles.last.closeUtcMs, _initial);
      expect(page().historicalCandles.every((c) => c.closeUtcMs <= _initial), isTrue);
      expect(t.takeException(), isNull);
    });
  }
}
