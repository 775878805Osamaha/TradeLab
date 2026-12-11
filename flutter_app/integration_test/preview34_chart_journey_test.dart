import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview34.dart'
    as app;
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

/// No network/account mocks: this is for the specifically approved isolated
/// Android profile build, on a physical handset with its own scratch data.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('Android Preview: BTC chart → native Pine v6 → Replay → chart', (
    tester,
  ) async {
    const optIn = bool.fromEnvironment('TRADELAB_PREVIEW34_PHYSICAL_QA');
    expect(
      optIn && Platform.isAndroid && kProfileMode,
      isTrue,
      reason: 'Explicit approval and isolated Android profile host required.',
    );
    app.main();

    Finder byId(String id) => find.byKey(ValueKey(id));
    Future<void> waitFor(bool Function() predicate, String reason) async {
      final limit = Stopwatch()..start();
      while (!predicate() && limit.elapsed < const Duration(seconds: 45)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(predicate(), isTrue, reason: reason);
    }

    final chart = find.byType(PineWorkspaceChart);
    await waitFor(
      () =>
          byId('preview34-canvas-area').evaluate().isNotEmpty &&
          chart.evaluate().isNotEmpty,
      'Verified Binance chart failed to load. Do not substitute fixture data.',
    );
    final canvas = byId('preview34-canvas-area');
    final heightBefore = tester.getSize(canvas).height;
    await tester.tap(byId('preview34-fullscreen'));
    await tester.pumpAndSettle();
    final fullscreen = tester.getSize(canvas);
    expect(fullscreen.height, greaterThan(heightBefore));
    expect(fullscreen.width, greaterThan(200));
    await tester.drag(canvas, const Offset(78, 0));
    final anchor = tester.getCenter(canvas);
    final first = await tester.startGesture(anchor - const Offset(16, 0));
    final second = await tester.startGesture(anchor + const Offset(16, 0));
    try {
      await first.moveBy(const Offset(-34, 0));
      await second.moveBy(const Offset(36, 0));
      await tester.pump(const Duration(milliseconds: 120));
    } finally {
      await second.up();
      await first.up();
    }
    await tester.pumpAndSettle();

    await tester.tap(byId('preview34-pine'));
    await waitFor(
      () => byId('preview34-add-pine').evaluate().isNotEmpty,
      'Pine workspace and Android embedded runtime must start.',
    );
    await tester.tap(byId('preview34-add-pine'));
    await waitFor(
      () => byId('pine-code-field').evaluate().isNotEmpty,
      'The editor must open from the primary chart.',
    );

    const title = 'Engineering Preview QA EMA';
    await tester.enterText(byId('pine-editor-title'), title);
    await tester.enterText(byId('pine-code-field'), '''
//@version=6
indicator("Engineering Preview QA EMA", overlay=true)
plot(ta.ema(close, 20), color=color.orange)
''');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(byId('pine-editor-apply'));
    await waitFor(() {
      return tester.widgetList<PineWorkspaceChart>(chart).any(
            (widget) => widget.lanes.any(
              (lane) => lane.script.title == title && lane.run != null,
            ),
          );
    }, 'A real local lane must produce an evaluated EMA run on this device.');

    await tester.tap(byId('preview34-replay'));
    final replaySlider = byId('preview34-replay-slider');
    int cursor() => tester
        .widgetList<PineWorkspaceChart>(chart)
        .map((widget) => widget.playback?.cursor ?? 0)
        .fold(0, (a, b) => a > b ? a : b);
    await waitFor(
      () => replaySlider.evaluate().isNotEmpty && cursor() > 1,
      'Native Replay must produce a non-empty causal frame.',
    );
    final initial = cursor();
    await tester.tap(find.byKey(const Key('preview34-replay-previous')));
    await waitFor(
      () => cursor() == initial - 1,
      'Native backstep must update the frame.',
    );
    await tester.tap(find.byKey(const Key('preview34-replay-next')));
    await waitFor(
      () => cursor() == initial,
      'Native forward step must restore the cursor.',
    );
    await tester.tap(byId('preview34-replay'));
    await waitFor(
      () =>
          replaySlider.evaluate().isEmpty &&
          chart.evaluate().isNotEmpty &&
          cursor() == 0,
      'Leaving Replay must restore the normal chart and remove Replay controls.',
    );

    // Summary is intentionally not a performance/physical display pass claim.
    binding.reportData = {
      'preview34_physical_qa': {
        'screen_flow': 'binance_fullscreen_pine_v6_embedded_replay',
        'motion_input': 'programmatic_flutter_gestures_on_device',
        'display_fps_verified': false,
        'touch_to_present_verified': false,
      },
    };
  });
}
