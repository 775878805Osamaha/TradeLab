import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_editor_diagnostic_lease.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';

void main() {
  const jump = ValueKey('pine-jump-to-error');
  const details = ValueKey('pine-diagnostic-details');
  const detailsJump = ValueKey('pine-diagnostic-details-jump');
  const captureKey = ValueKey('pine-diagnostic-capture');
  final captures = Platform.environment['TRADELAB_PINE_DIAGNOSTIC_RENDER'];

  Future<void> capture(WidgetTester tester, String language) async {
    if (captures == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File('$captures/pine-native-diagnostic-$language.png').writeAsBytesSync(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    });
  }

  Widget host(
    PineSourceController source, {
    PineDiagnostic? diagnostic,
    PineEditorDiagnosticLease? lease,
    String language = 'en',
  }) => MaterialApp(
    locale: Locale(language),
    theme: captures == null
        ? null
        : ThemeData(fontFamily: language == 'ar' ? 'EvidenceAR' : 'EvidenceEN'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: const TextScaler.linear(1.25)),
      child: RepaintBoundary(key: captureKey, child: child!),
    ),
    home: Scaffold(
      body: PineCodeEditor(
        controller: source,
        diagnostic: diagnostic,
        diagnosticLease: lease,
        localizePreviewTools: true,
      ),
    ),
  );

  test('coordinates are code points with strict EOF and CRLF bounds', () {
    final source = PineSourceController(text: 'abc\r\n"😀é"\r\n');
    addTearDown(source.dispose);
    expect(source.offsetForLocation(2, 3, strict: true), 8);
    expect(source.offsetForLocation(2, 5, strict: true), 10);
    expect(source.offsetForLocation(2, 6, strict: true), isNull);
    expect(source.offsetForLocation(2, 0, strict: true), isNull);
    expect(source.offsetForLocation(4, 1, strict: true), isNull);
  });

  testWidgets('invalid or absent column cannot guess a caret jump', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close)\n');
    addTearDown(source.dispose);
    for (final column in [null, -1, 0, 900]) {
      await tester.pumpWidget(
        host(
          source,
          diagnostic: PineDiagnostic(
            'execution',
            'Witness position is unavailable',
            line: 1,
            column: column,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Witness position is unavailable'), findsOneWidget);
      expect(find.byKey(jump), findsNothing);
      expect(find.byKey(details), findsOneWidget);
    }
  });

  for (final (language, width) in [('ar', 240.0), ('en', 320.0)]) {
    testWidgets('$language F8 jumps to exact leased code point only in code',
        (tester) async {
      tester.view.physicalSize = Size(width, 610);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = '// heading\r\n${'// more context\r\n' * 40}'
          '    log.info("😀"), runtime.error("Positioned fixture")\r\n';
      final offset = source.indexOf('runtime.error');
      final controller = PineSourceController(text: source);
      addTearDown(controller.dispose);
      final diagnostic = PineDiagnostic(
        'execution', 'Located fixture', line: 42, column: 20,
      );
      final lease = PineEditorDiagnosticLease(() => diagnostic);
      addTearDown(lease.dispose);
      final field = find.byKey(const ValueKey('pine-code-field'));
      await tester.pumpWidget(host(controller, lease: lease, language: language));
      await tester.pumpAndSettle();
      final focus = tester.widget<TextField>(field).focusNode!;
      final vertical = tester.widget<TextField>(field).scrollController!;
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      expect(controller.selection.extentOffset, 0);

      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(controller.selection.extentOffset, offset);
      expect(controller.text, source);
      expect(vertical.offset, greaterThan(0));
      expect(focus.hasFocus, isTrue);
      await tester.tap(find.byKey(details));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pine-diagnostic-shortcut')), findsOneWidget);
      final before = controller.selection;
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      expect(controller.selection, before);
      await tester.tap(find.byTooltip(language == 'ar' ? 'إغلاق' : 'Close'));
      await tester.pumpAndSettle();

      focus.requestFocus();
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pumpAndSettle();
      lease.retire();
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(controller.selection.extentOffset, 0);
      expect(find.byKey(jump), findsNothing);
      expect(controller.text, source);
      expect(tester.takeException(), isNull);
    });
  }

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every(env.containsKey);
  testWidgets(
    'native runtime.error jumps exact AR/EN and retires stale details',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(240, 660);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (captures != null) {
        await tester.runAsync(() async {
          for (final (family, name) in [
            ('EvidenceAR', 'TRADELAB_PINE_DIAGNOSTIC_AR_FONT'),
            ('EvidenceEN', 'TRADELAB_PINE_DIAGNOSTIC_EN_FONT'),
          ]) {
            final loader = FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(
                File(env[name]!).readAsBytesSync(),
              )));
            await loader.load();
          }
        });
      }
      final source =
          '//@version=6\r\nindicator("Diagnostic witness")\r\n'
          '${'// existing context\r\n' * 35}if barstate.isfirst\r\n'
          '    log.info("😀"), runtime.error("Fixture deliberately rejected")\r\n'
          'plot(close)\r\n';
      final service = (await tester.runAsync(
        () => PineRuntimeService.start(
          bridgePath: env['TRADELAB_PINE_BRIDGE']!,
          pythonHome: env['TRADELAB_PY_HOME']!,
          modulesPath: env['TRADELAB_PINE_MODULES']!,
          workerCount: 1,
          directJsonWire: true,
        ),
      ))!;
      addTearDown(service.close);
      final diagnostic = (await tester.runAsync(() async {
        try {
          await service
              .submit(
                PineRequest(
                  script: source,
                  symbol: 'X:A',
                  timeframe: '1',
                  bars: const [
                    PineBar(
                      openUtcMs: 0,
                      closeUtcMs: 60000,
                      open: 2,
                      high: 2,
                      low: 2,
                      close: 2,
                      volume: 1,
                    ),
                  ],
                ),
              )
              .result;
        } on PineDiagnostic catch (error) {
          return error;
        }
        throw StateError('Fixture failed to reject');
      }))!;
      expect(
        (diagnostic.phase, diagnostic.line, diagnostic.column),
        ('execution', 39, 20),
      );
      expect(diagnostic.message, contains('Fixture deliberately rejected'));

      for (final language in ['en', 'ar']) {
        final ar = language == 'ar';
        final edit = PineSourceController(text: source);
        final lease = PineEditorDiagnosticLease(() => diagnostic);
        addTearDown(edit.dispose);
        addTearDown(lease.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(host(edit, lease: lease, language: language));
        await tester.pumpAndSettle();
        final target = find.byKey(jump);
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(edit.selection.extentOffset, source.indexOf('runtime.error'));
        expect(edit.text, source);
        edit.selection = const TextSelection.collapsed(offset: 0);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.f8);
        await tester.pumpAndSettle();
        expect(edit.selection.extentOffset, source.indexOf('runtime.error'));
        expect(edit.text, source);
        await tester.tap(find.byKey(details));
        await tester.pumpAndSettle();
        expect(find.text(diagnostic.message), findsWidgets);
        final touchAction = find.byKey(detailsJump);
        expect(touchAction.hitTestable(), findsOneWidget);
        await capture(tester, language);
        edit.selection = const TextSelection.collapsed(offset: 0);
        await tester.tap(touchAction);
        await tester.pumpAndSettle();
        expect(edit.selection.extentOffset, source.indexOf('runtime.error'));
        expect(edit.text, source);
        await tester.tap(find.byKey(details));
        await tester.pumpAndSettle();
        lease.retire();
        await tester.pumpAndSettle();
        expect(
          find.text(
            ar
                ? 'لم يعد التشخيص صالحًا لهذا السياق.'
                : 'This diagnostic is no longer current.',
          ),
          findsOneWidget,
        );
        expect(find.text(diagnostic.message), findsNothing);
        expect(find.byKey(detailsJump), findsNothing);
        await tester.tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
        await tester.pumpAndSettle();
        expect(target, findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          host(edit, diagnostic: diagnostic, language: language),
        );
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
        edit.text = '// revised\r\n$source';
        await tester.pumpAndSettle();
        expect(target, findsNothing);
        edit.text = source;
        await tester.pumpAndSettle();
        expect(
          target,
          findsNothing,
          reason: 'undo must not revive a prior failed run',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    skip: !hasNative,
  );
}
