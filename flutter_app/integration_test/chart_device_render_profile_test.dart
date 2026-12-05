import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming;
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
    final client=MockClient((request) async {
      if(request.url.path=='/api/v3/klines'){
        return http.Response(jsonEncode(List.generate(1000,(i){
          final ms=1700000000000+i*900000;
          final open=35000+60*math.sin(i*.2)+i;
          final close=open+(i.isEven?15:-12);
          return [ms,open.toStringAsFixed(2),(math.max(open,close)+8).toStringAsFixed(2),
            (math.min(open,close)-8).toStringAsFixed(2),close.toStringAsFixed(2),'1',ms+899999];
        })),200);
      }
      return http.Response('{"error":"offline fixture"}',503);
    });
    final market=MarketController(api:MarketApi(client:client));
    addTearDown(market.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ChartScreen(
      controller:market))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BTCUSDT').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')),findsNothing);
    final rect=tester.getRect(find.byKey(const Key('chart-gesture-area')));
    final center=Offset(rect.left+(rect.width-61)*.55,rect.center.dy);
    final reports=<String,Object>{};
    Future<void> measure(String name,Future<void> Function() action) async {
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(seconds:2));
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
      int p95(Iterable<int> values)=>ChartFrameProfiler.percentileUs(values.toList(),.95);
      final build=[for(final f in frames)f.buildDuration.inMicroseconds];
      final raster=[for(final f in frames)f.rasterDuration.inMicroseconds];
      final total=[for(final f in frames)f.totalSpan.inMicroseconds];
      final report={'sample_count':frames.length,'build_p95_us':p95(build),
        'raster_p95_us':p95(raster),'latency_p95_us':p95(total),
        'stage_over_16667':List.generate(frames.length,(i)=>build[i]>16667||raster[i]>16667).where((v)=>v).length,
        'stage_over_8333':List.generate(frames.length,(i)=>build[i]>8333||raster[i]>8333).where((v)=>v).length,
        'source':'actual Flutter FrameTiming; fixture; includes collected transition frames',
        'physical_device_confirmation_required':true};
      reports[name]=report;
      debugPrint('TRADELAB_DEVICE_RENDER '+jsonEncode({'scenario':name,...report}));
    }
    await measure('pan',() async {
      final finger=await tester.startGesture(center);
      for(var i=0;i<240;i++){
        await finger.moveBy(Offset(i%40<20?3:-3,0));
        await tester.pump(const Duration(milliseconds:16));
      }
      await finger.up();
    });
    await measure('pinch',() async {
      final left=await tester.startGesture(center-const Offset(25,0),pointer:1);
      final right=await tester.startGesture(center+const Offset(25,0),pointer:2);
      for(var i=0;i<240;i++){
        final d=i%40<20?2.0:-2.0;
        await left.moveBy(Offset(-d,0));await right.moveBy(Offset(d,0));
        await tester.pump(const Duration(milliseconds:16));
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
    await measure('multi_pane_pan',() async {
      final finger=await tester.startGesture(studyCenter);
      for(var i=0;i<240;i++){
        await finger.moveBy(Offset(i%40<20?3:-3,0));
        await tester.pump(const Duration(milliseconds:16));
      }
      await finger.up();
    });
    await measure('multi_pane_pinch',() async {
      final left=await tester.startGesture(studyCenter-const Offset(25,0),pointer:1);
      final right=await tester.startGesture(studyCenter+const Offset(25,0),pointer:2);
      for(var i=0;i<240;i++){
        final d=i%40<20?2.0:-2.0;
        await left.moveBy(Offset(-d,0));await right.moveBy(Offset(d,0));
        await tester.pump(const Duration(milliseconds:16));
      }
      await left.up();await right.up();
    });
    binding.reportData ??= <String,dynamic>{};
    binding.reportData!['chart_engine_timings']=reports;
    expect(tester.takeException(),isNull);
  });
}
