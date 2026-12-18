import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/screens/chart_screen.dart';
import 'package:tradelab_flutter/chart/chart_frame_profiler.dart';

/// Run only on physical Android in profile mode for device acceptance.
/// Synthetic local fixture is intentionally isolated from brokerage data.
void main() {
  final binding=IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy=LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('physical device chart pan and pinch engine timings', (tester) async {
    const profile=bool.fromEnvironment('dart.vm.profile');
    expect(profile,isTrue,reason:'Use --profile; debug timing is not acceptance evidence.');
    expect(Platform.isAndroid, isTrue,
        reason: 'This workload requires Android profile mode.');
    const durationMs = 60000;
    const firstOpenMs = 1700000040000; // Aligned 1m UTC.
    const fixtureRows = 500; // The chart's qualified default request size.
    final payload = jsonEncode(List.generate(fixtureRows, (i) {
      final ms = firstOpenMs + i * durationMs;
      final open = 35000 + 60 * math.sin(i * .2) + i;
      final close = open + (i.isEven ? 15 : -12);
      return [ms, open.toStringAsFixed(2),
        (math.max(open, close) + 8).toStringAsFixed(2),
        (math.min(open, close) - 8).toStringAsFixed(2),
        close.toStringAsFixed(2), '1', ms + durationMs - 1];
    }));
    final fixtureHash = sha256.convert(utf8.encode(payload)).toString();
    var witnessedFixtureRequests = 0;
    final client = MockClient((request) async {
      final query = request.url.queryParameters;
      if (request.url.path == '/api/v3/klines' &&
          query['symbol'] == 'BTCUSDT' && query['interval'] == '1m' &&
          query['limit'] == '$fixtureRows') {
        if (query.containsKey('endTime')) return http.Response('[]', 200);
        witnessedFixtureRequests++;
        return http.Response(payload, 200);
      }
      return http.Response('{"error":"outside measured offline fixture"}',503);
    });
    final market=MarketController(api:MarketApi(client:client));
    addTearDown(market.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ChartScreen(
      controller:market))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')),findsNothing);
    expect(witnessedFixtureRequests, greaterThan(0));
    final chart = find.byKey(const Key('chart-gesture-area'));
    final rect=tester.getRect(chart);
    final view = View.of(tester.element(chart));
    final workload = <String, Object>{
      'workload_version': 'chart-gesture-v2',
      'fixture': 'synthetic_offline',
      'fixture_sha256': fixtureHash,
      'rows': fixtureRows,
      'symbol': 'BTCUSDT',
      'interval': '1m',
      'first_open_ms': firstOpenMs,
      'last_open_ms': firstOpenMs + (fixtureRows - 1) * durationMs,
      'logical_chart_width': rect.width,
      'logical_chart_height': rect.height,
      'device_pixel_ratio': view.devicePixelRatio,
      'profile_build': profile,
    };
    final center=Offset(rect.left+(rect.width-61)*.55,rect.center.dy);
    const gestureSteps = 240;
    const gestureTick = Duration(milliseconds: 16);
    final reports=<String,Object>{};
    Future<void> measure(String name, Finder target,
        Future<void> Function() action) async {
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(seconds:2));
      // An indicator pane or resize handle can occupy a different rectangle
      // than the main plot. Record the actual touch surface per scenario.
      expect(target.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(target);
      final frames=<FrameTiming>[];
      void collect(List<FrameTiming> batch)=>frames.addAll(batch);
      SchedulerBinding.instance.addTimingsCallback(collect);
      try {
        await binding.traceAction(action,reportKey:'chart_$name');
        await Future<void>.delayed(const Duration(seconds:2));
      } finally {
        SchedulerBinding.instance.removeTimingsCallback(collect);
      }
      expect(frames.length,greaterThanOrEqualTo(120),
        reason:'Insufficient actual engine timings; cannot certify smoothness.');
      final build=[for(final f in frames)f.buildDuration.inMicroseconds];
      final raster=[for(final f in frames)f.rasterDuration.inMicroseconds];
      final total=[for(final f in frames)f.totalSpan.inMicroseconds];
      final metrics=ChartFrameProfiler.summarize(buildUs:build,rasterUs:raster,totalUs:total);
      final report={'sample_count':frames.length,'build_p95_us':metrics['buildP95Us'],
        'build_p50_us':metrics['buildP50Us'],'build_p99_us':metrics['buildP99Us'],
        'raster_p50_us':metrics['rasterP50Us'],'raster_p95_us':metrics['rasterP95Us'],
        'raster_p99_us':metrics['rasterP99Us'],
        'flutter_total_p50_us':metrics['frameP50Us'],
        'flutter_total_p95_us':metrics['frameP95Us'],
        'flutter_total_p99_us':metrics['frameP99Us'],
        // Keep the existing field for trace consumers; it is not input latency.
        'latency_p95_us':metrics['frameP95Us'],
        'stage_over_16667':metrics['stageOver60HzBudget'],
        'stage_over_8333':metrics['stageOver120HzBudget'],
        'source':'actual Flutter FrameTiming; fixture; includes collected transition frames',
        'measurement_scope':'Flutter engine scheduling, not visible frames',
        'not_measured':['compositor_presentation','pointer_to_present',
          'gpu_utilization','thermal','battery','process_rss'],
        'physical_device_confirmation_required':true,
        'workload':workload,
        'gesture': {
          'script_version': 'trade-chart-gestures-1',
          'steps': gestureSteps,
          'requested_tick_ms': gestureTick.inMilliseconds,
          'target_left': bounds.left,
          'target_top': bounds.top,
          'target_width': bounds.width,
          'target_height': bounds.height,
        }};
      reports[name]=report;
      debugPrint('TRADELAB_DEVICE_RENDER '+jsonEncode({'scenario':name,...report}));
    }
    await measure('pan',chart,() async {
      final finger=await tester.startGesture(center);
      for(var i=0;i<gestureSteps;i++){
        await finger.moveBy(Offset(i%40<20?3:-3,0));
        await tester.pump(gestureTick);
      }
      await finger.up();
    });
    await measure('pinch',chart,() async {
      final left=await tester.startGesture(center-const Offset(25,0),pointer:1);
      final right=await tester.startGesture(center+const Offset(25,0),pointer:2);
      for(var i=0;i<gestureSteps;i++){
        final d=i%40<20?2.0:-2.0;
        await left.moveBy(Offset(-d,0));await right.moveBy(Offset(d,0));
        await tester.pump(gestureTick);
      }
      await left.up();await right.up();
    });
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    final picker=find.byKey(const Key('analysis-native-study-picker'));
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('MACD 12/26/9').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('RSI 14').last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final pane=find.byKey(const Key('chart-study-gesture-macd'));
    expect(pane,findsOneWidget);
    final studyCenter=tester.getCenter(pane);
    await measure('multi_pane_pan',pane,() async {
      final finger=await tester.startGesture(studyCenter);
      for(var i=0;i<gestureSteps;i++){
        await finger.moveBy(Offset(i%40<20?3:-3,0));
        await tester.pump(gestureTick);
      }
      await finger.up();
    });
    await measure('multi_pane_pinch',pane,() async {
      final left=await tester.startGesture(studyCenter-const Offset(25,0),pointer:1);
      final right=await tester.startGesture(studyCenter+const Offset(25,0),pointer:2);
      for(var i=0;i<gestureSteps;i++){
        final d=i%40<20?2.0:-2.0;
        await left.moveBy(Offset(-d,0));await right.moveBy(Offset(d,0));
        await tester.pump(gestureTick);
      }
      await left.up();await right.up();
    });
    await measure('crosshair_tracking',pane,() async {
      final finger=await tester.startGesture(studyCenter);
      await tester.pump(const Duration(milliseconds:650));
      for(var i=0;i<gestureSteps;i++){
        await finger.moveBy(Offset(i%40<20?2:-2,0));
        await tester.pump(gestureTick);
      }
      await finger.up();
      await tester.tapAt(studyCenter);
    });
    final handle=find.byKey(const Key('chart-study-resize-handle'));
    expect(handle,findsOneWidget);
    await measure('study_resize',handle,() async {
      final finger=await tester.startGesture(tester.getCenter(handle));
      for(var i=0;i<gestureSteps;i++){
        await finger.moveBy(Offset(0,i%40<20?-2:2));
        await tester.pump(gestureTick);
      }
      await finger.up();
    });
    binding.reportData ??= <String,dynamic>{};
    binding.reportData!['chart_engine_timings']=reports;
    expect(tester.takeException(),isNull);
  });
}
