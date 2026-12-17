import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_screen.dart';

void main() {
  final fixtures = Platform.environment['QUANT_FIXTURES'];
  final render = Platform.environment['QUANT_RENDER'];
  for (final code in ['ar', 'en']) {
    testWidgets('actual synthetic research receipt renders in $code', (
      tester,
    ) async {
      // Both scripts occur in the Arabic report: Latin names and SHA-256
      // must remain legible while the UI uses the Arabic evidence font.
      await tester.runAsync(() async {
        for (final language in ['ar', 'en']) {
          final path =
              Platform.environment['QUANT_${language.toUpperCase()}_FONT']!;
          final loader = FontLoader('QuantEvidence-$language')
            ..addFont(
              Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
            );
          await loader.load();
        }
      });
      final intent = File('$fixtures/intent.json').readAsStringSync();
      final timeline = File('$fixtures/timeline.json').readAsStringSync();
      FlutterSecureStorage.setMockInitialValues({
        Preview34QuantIntentScreen.storageKey: intent,
        Preview34QuantIntentScreen.timelineKey: timeline,
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const witness = ValueKey('quant-image');
      await tester.pumpWidget(
        RepaintBoundary(
          key: witness,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(code),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              fontFamily: 'QuantEvidence-$code',
              fontFamilyFallback: [
                code == 'ar' ? 'QuantEvidence-en' : 'QuantEvidence-ar',
              ],
            ),
            home: const Preview34QuantIntentScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> capture(String name) async {
        expect(tester.takeException(), isNull);
        final surface = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(witness),
        );
        final bytes = await tester.runAsync(() async {
          final image = await surface.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        File('$render/$name-$code.png').writeAsBytesSync(bytes!);
      }

      expect(
        find.byKey(const Key('quant-intent-status')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('400').hitTestable(), findsOneWidget);
      await capture('backtest');
      final scroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final heading = find.byKey(const Key('quant-timeline-heading'));
      final pending = find.text(
        code == 'ar' ? 'أدوار لم تُشغّل' : 'Roles not run',
      );
      await tester.scrollUntilVisible(pending, 120, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(heading.hitTestable(), findsOneWidget);
      expect(
        find
            .text(code == 'ar' ? 'أدوار لم تُشغّل' : 'Roles not run')
            .hitTestable(),
        findsOneWidget,
      );
      await capture('timeline');
    }, skip: fixtures == null || render == null);
  }
}
