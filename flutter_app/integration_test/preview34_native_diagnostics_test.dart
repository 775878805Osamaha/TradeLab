import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_preview_diagnostics.dart';

/// Run only after authorization to generate/install the isolated preview on a
/// physical Android device. This checks the native channel, not presentation.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('isolated Android Window diagnostics start, stop and restart', (
    tester,
  ) async {
    expect(
      Platform.isAndroid && kProfileMode,
      isTrue,
      reason: 'Use a separately approved Android profile build.',
    );
    const channel = MethodChannel('tradelab.engineering33');
    const native = PinePreviewNativeDiagnostics(channel: channel);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(seconds: 3),
            builder: (context, x, child) =>
                SizedBox(width: 40 + x * 90, height: 60),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final summary = await tester.runAsync(() async {
      final first = native.start();
      final token = await first;
      expect(
        token,
        isNotNull,
        reason: 'Actual Preview Android channel required.',
      );
      try {
        await Future<void>.delayed(const Duration(milliseconds: 750));
        final result = await native.finish(first);
        final window = result['android_window_frames']! as Map;
        expect(window['scope'], 'android_hwui_window_callback_receipt');
        expect(window['window_us'], isA<int>());
        expect(window['sample_count'], isA<int>());
        expect(window.containsKey('display_presented_fps'), isFalse);
        expect(window.containsKey('dropped_frames'), isFalse);
        expect(
          (result['thermal']! as Map)['scope'],
          'android_thermal_status_not_temperature',
        );

        expect(
          (result['android_main_process_pss']! as Map)['scope'],
          'android_main_process_pss_sampling',
        );
        expect(
          (result['android_touch_arrival']! as Map)['scope'],
          'android_finger_down_to_activity_dispatch_not_present',
        );

        final next = native.start();
        try {
          final nextToken = await next;
          expect(nextToken, isNotNull);
          expect(nextToken, isNot(token));
          // A cancellation carrying an old token must not stop the active session.
          await channel.invokeMethod<void>('cancelNativeDiagnostics', token);
          final restarted = await native.finish(next);
          expect(
            (restarted['android_window_frames']! as Map)['scope'],
            'android_hwui_window_callback_receipt',
          );
        } finally {
          await native.cancel(next);
        }
        return result;
      } finally {
        await native.cancel(first);
      }
    });
    binding.reportData = {'android_preview34_window_channel': summary};
  });
}
