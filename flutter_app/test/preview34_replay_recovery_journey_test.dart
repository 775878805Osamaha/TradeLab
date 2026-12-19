import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_replay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

import 'preview34_deep_replay_test.dart' show Driver, bar, step, stop;

Finder by(String key) => find.byKey(ValueKey(key));
const _fonts = 'TRADELAB_REPLAY_RECOVERY_FONTS';
const _renders = 'TRADELAB_REPLAY_RECOVERY_RENDER';

Future<void> _choose(WidgetTester tester, String utcOpen) async {
  await tester.tap(by('preview34-deep-replay-date'));
  await tester.pumpAndSettle();
  await tester.enterText(by('preview34-history-date-input'), utcOpen);
  await tester.pumpAndSettle();
  await tester.tap(by('preview34-history-date-submit'));
  await tester.pumpAndSettle();
}

void main() {
  final fontDir = Platform.environment[_fonts];
  if (fontDir != null) {
    setUpAll(() async {
      final latin = File('$fontDir/NotoSans-Regular.ttf').readAsBytesSync();
      final arabic =
          File('$fontDir/NotoSansArabic-Regular.ttf').readAsBytesSync();
      for (final (family, bytes) in [
        ('Roboto', latin),
        ('sans-serif', latin),
        ('monospace', latin),
        ('RecoveryLatin', latin),
        ('RecoveryArabic', arabic),
      ]) {
        await (FontLoader(family)
              ..addFont(
                Future.value(ByteData.sublistView(bytes)),
              ))
            .load();
      }
    });
  }

  for (final lang in ['ar', 'en']) {
    testWidgets(
        '$lang failed rewind has no candles then lets user reverify the old close',
        (tester) async {
      final driver = Driver();
      final ar = lang == 'ar';
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const evidence = Key('replay-recovery-evidence');
      await tester.pumpWidget(RepaintBoundary(
        key: evidence,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: fontDir == null
                  ? null
                  : ar
                      ? 'RecoveryArabic'
                      : 'RecoveryLatin',
              fontFamilyFallback:
                  fontDir == null ? null : ['RecoveryLatin', 'RecoveryArabic']),
          home: Scaffold(
              body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
        ),
      ));
      await tester.pumpAndSettle();
      final recover = by('preview34-replay-recover-verified');
      final position = by('preview34-deep-replay-close');
      final status = by('preview34-deep-replay-transport-status');
      expect(recover, findsNothing);
      await _choose(tester, '2026-12-13 13:35');
      expect(driver.requests.single.$1, stop);
      driver.requests.last.$2.complete([bar(stop)]);
      await tester.pumpAndSettle();
      expect(find.byType(PineWorkspaceChart), findsOneWidget);
      expect(tester.widget<Text>(position).data, contains('13:40'));
      await tester.tap(by('preview34-deep-replay-back'));
      await tester.pumpAndSettle();
      expect(driver.requests.last.$1, stop - step);
      expect(find.byType(PineWorkspaceChart), findsNothing);
      // The wrong scope must not reveal either the previous or unverified frame.
      driver.requests.last.$2.complete([bar(stop)]);
      await tester.pumpAndSettle();
      expect(find.byType(PineWorkspaceChart), findsNothing);
      expect(tester.widget<Text>(status).data,
          contains(ar ? 'لا شموع معروضة' : 'no candles shown'));
      expect(tester.widget<Text>(position).data,
          ar ? 'لا موضع موثّق بعد' : 'No verified position');
      expect(by('preview34-deep-replay-retry'), findsOneWidget);
      expect(tester.getSize(recover).height, greaterThanOrEqualTo(44));
      expect(driver.requests, hasLength(2));

      Future<void> capture(String stage) async {
        final path = Platform.environment[_renders];
        if (path == null) return;
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(evidence));
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$path/$lang-$stage.png').writeAsBytesSync(data.buffer
                .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await capture('failed-rewind');
      await tester.tap(recover);
      await tester.pumpAndSettle();
      expect(driver.requests.map((request) => request.$1),
          [stop, stop - step, stop]);
      expect(find.byType(PineWorkspaceChart), findsNothing);
      expect(recover, findsNothing);
      driver.requests.last.$2.complete([
        for (var i = 7; i >= 0; i--)
          PineChartCandle(
            TradeCandle(100.0 + (i % 4), 105.0 + (i % 4), 98.0 + (i % 4),
                101.0 + (i % 4),
                sourceVolume: 8.0 + i),
            stop - (i + 1) * step,
            stop - i * step,
          ),
      ]);
      await tester.pumpAndSettle();
      final chart =
          tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      expect(chart.historicalCandles, hasLength(8));
      expect(chart.historicalCandles.last.closeUtcMs, stop);
      expect(tester.widget<Text>(position).data, contains('13:40'));
      expect(recover, findsNothing);
      expect(tester.takeException(), isNull);
      await capture('reverified-close');
    });
  }

  testWidgets('a cancelled rewind must retire before explicitly reverifying',
      (tester) async {
    final driver = Driver();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    await _choose(tester, '2026-12-13 13:35');
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-deep-replay-back'));
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-deep-replay-cancel'));
    await tester.pumpAndSettle();
    final recover = by('preview34-replay-recover-verified');
    expect(tester.widget<PreviewAction>(recover).onPressed, isNull);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(driver.requests, hasLength(2));
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewAction>(recover).onPressed, isNotNull);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.tap(recover);
    await tester.pumpAndSettle();
    expect(driver.requests.last.$1, stop);
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
