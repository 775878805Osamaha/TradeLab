import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

void main() {
  const axis = ValueKey('pine-code-horizontal');
  const editable = ValueKey('pine-code-field');

  Future<void> open(
    WidgetTester tester,
    PineSourceController source, {
    PineDiagnostic? diagnostic,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: PineCodeEditor(controller: source, diagnostic: diagnostic),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('localized source coordinates share exact compiler column mapping',
      (tester) async {
    final controller = PineSourceController(text: '// 😀abc\r\nplot(close)');
    addTearDown(controller.dispose);
    await open(tester, controller);
    final field = find.byKey(const ValueKey('pine-line-number'));
    final go = find.byKey(const ValueKey('pine-confirm-line'));
    await tester.tap(find.byKey(const ValueKey('pine-go-to-line')));
    await tester.pumpAndSettle();
    await tester.enterText(field, '١:٩٩');
    await tester.tap(go);
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    await tester.enterText(field, '۱:٥');
    await tester.tap(go);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(controller.selection, const TextSelection.collapsed(offset: 5));
    expect(controller.text, '// 😀abc\r\nplot(close)');
  });

  test('declaration outline indexes exact global offsets and ignores calls', () {
    final source = PineSourceController(text: [
      '//@version=6',
      'library("سجل")',
      '// ignored(float close) => close',
      's = "fake() => close"',
      'export type Model // display',
      '    float close',
      'enum Trend',
      '    up',
      'export method reset(Model self, string title = "[])") =>',
      '    self.close',
      'longHeader(',
      '    float value = math.abs(1)) => value',
      'p = math.max(',
      'misleading() => x,',
      '3)',
      'plain(float x) => x',
      'plain(int x) => x',
      'if true',
      '    nested() => 1',
      'plot(close)',
      'finalFn() => 1',
    ].join('\r\n'));
    addTearDown(source.dispose);
    final result = source.declarationOutline();
    expect(result.truncated, isFalse);
    expect(result.entries.map((entry) => (entry.name, entry.kind, entry.line)), [
      ('library', PineOutlineKind.script, 2),
      ('Model', PineOutlineKind.type, 5),
      ('Trend', PineOutlineKind.enumeration, 7),
      ('reset', PineOutlineKind.method, 9),
      ('longHeader', PineOutlineKind.function, 11),
      ('plain', PineOutlineKind.function, 16),
      ('plain', PineOutlineKind.function, 17),
      ('finalFn', PineOutlineKind.function, 21),
    ]);
    for (final entry in result.entries) {
      expect(source.text.substring(entry.range.start, entry.range.end), entry.name);
      expect(source.lineForOffset(entry.range.start).number, entry.line);
    }
    expect(identical(result.entries, source.declarationOutline().entries), isTrue);
    source.text = 'indicator("v5")\nf() => 1';
    expect(source.declarationOutline().entries.map((entry) => entry.name), ['indicator', 'f']);
  });

  test('declaration outline has a visible-result bound and source-size fence', () {
    final source = PineSourceController(text: List.generate(
      300, (i) => 'calculate$i() => $i',
    ).join('\n'));
    addTearDown(source.dispose);
    expect(source.declarationOutline().truncated, isTrue);
    expect(source.declarationOutline().entries.length, PineSourceController.maxOutlineEntries);
    expect(source.declarationOutline().entries.last.name, 'calculate255');
    source.text = 'x' * (PineSourceController.maxSourceLength + 1);
    expect(source.declarationOutline().truncated, isTrue);
    expect(source.declarationOutline().entries, isEmpty);
  });

  testWidgets('compact RTL outline filters overloads and reveals exact code', (
    tester,
  ) async {
    final original = [
      '//@version=6',
      'indicator("Risk")',
      'enum Bias',
      '    long',
      ...List.generate(45, (i) => '// context $i'),
      'positionRisk(float price) => price',
      'positionRisk(int points) => points',
      'plot(close)',
    ].join('\n');
    final source = PineSourceController(text: original);
    addTearDown(source.dispose);
    await open(tester, source);
    await tester.tap(find.byKey(const ValueKey('pine-line-commands')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pine-declaration-outline-menu')));
    await tester.pumpAndSettle();
    expect(find.text('فهرس التعريفات'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pine-outline-filter')), 'missing');
    await tester.pump();
    expect(find.text('لا توجد أسماء مطابقة'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pine-outline-filter')), 'POSITION');
    await tester.pump();
    expect(find.text('positionRisk'), findsNWidgets(2));
    expect(find.text('Bias'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pine-outline-item-51')));
    await tester.pumpAndSettle();
    expect(source.text, original);
    expect(source.selection.baseOffset, original.lastIndexOf('positionRisk'));
    expect(source.selection.textInside(source.text), 'positionRisk');
    final scroll = tester.widget<TextField>(find.byKey(editable)).scrollController!;
    expect(scroll.offset, greaterThan(300));
    expect(tester.takeException(), isNull);
  });

  for (final locale in ['ar', 'en']) {
    testWidgets('wide phone outline is live and stale source is safe ($locale)', (
      tester,
    ) async {
      final evidence = Platform.environment['TRADELAB_PINE_OUTLINE_RENDER'];
      if (evidence != null) {
        final mono = Platform.environment['TRADELAB_PINE_OUTLINE_MONO'];
        final arabic = Platform.environment['TRADELAB_PINE_OUTLINE_ARABIC'];
        final icons = Platform.environment['TRADELAB_PINE_OUTLINE_ICONS'];
        for (final (family, file) in [
          ('LatinWitness', 'test/fixtures/fonts/TradeLabWitnessSans-Regular.ttf'),
          ('ArabicWitness', arabic ?? 'test/fixtures/fonts/TradeLabWitnessArabic-Regular.ttf'),
          if (mono != null) ('monospace', mono),
          if (icons != null) ('MaterialIcons', icons),
        ]) {
          final loader = FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(
              File(file).readAsBytesSync(),
            )));
          await loader.load();
        }
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const script =
          '//@version=6\n'
          'indicator("Risk Range", overlay=false)\n'
          'type RangeBand\n'
          '    float lower\n'
          '    float upper\n'
          'method midpoint(RangeBand self) =>\n'
          '    math.avg(self.lower, self.upper)\n'
          'calcRange(float source, int period) =>\n'
          '    ta.highest(source, period) - ta.lowest(source, period)\n'
          'plot(calcRange(close, 14))';
      final source = PineSourceController(text: script);
      addTearDown(source.dispose);
      const repaint = ValueKey('pine-outline-evidence');
      await tester.pumpWidget(RepaintBoundary(
        key: repaint,
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(locale),
          debugShowCheckedModeBanner: false,
          theme: preview34Theme(
            locale == 'en' ? Brightness.dark : Brightness.light,
            fontFamily: evidence == null
                ? null : locale == 'ar' ? 'ArabicWitness' : 'LatinWitness',
            fontFamilyFallback: evidence == null ? null : const ['LatinWitness', 'ArabicWitness'],
          ),
          home: Scaffold(
            body: PineCodeEditor(controller: source, localizePreviewTools: true),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pine-declaration-outline')));
      await tester.pumpAndSettle();
      expect(find.text(locale == 'ar' ? 'فهرس التعريفات' : 'Declaration outline'), findsOneWidget);
      expect(find.text('calcRange'), findsOneWidget);
      if (evidence != null) {
        final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(repaint));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$evidence-$locale.png').writeAsBytesSync(
              bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }
      source.value = const TextEditingValue(
        text: 'indicator("new")',
        selection: TextSelection.collapsed(offset: 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pine-outline-item-8')));
      await tester.pumpAndSettle();
      expect(source.text, 'indicator("new")');
      expect(source.selection, const TextSelection.collapsed(offset: 0));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('RTL chrome opens code at column one and scrolls right', (
    tester,
  ) async {
    final longLine = 'plot(${'close + ' * 60}open)';
    final source = PineSourceController(text: '//@version=6\n$longLine');
    addTearDown(source.dispose);
    await open(tester, source);
    final viewport = find.byKey(axis);
    final scroll = tester.widget<SingleChildScrollView>(viewport).controller!;
    expect(scroll.position.axisDirection, AxisDirection.right);
    expect(scroll.offset, 0);
    expect(
      tester.getTopLeft(find.byKey(editable)).dx,
      closeTo(tester.getTopLeft(viewport).dx, .01),
    );
    final rail = find.byKey(const ValueKey('pine-code-scroll-rail'));
    final point = tester.getTopLeft(rail) + const Offset(10, 12);
    await tester.dragFrom(point, const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(30));
    expect(
      tester.getTopLeft(find.byKey(editable)).dx,
      lessThan(tester.getTopLeft(viewport).dx),
    );
    expect(source.text, '//@version=6\n$longLine');
    expect(tester.takeException(), isNull);
  });

  testWidgets('diagnostic and literal search reveal long source on both axes', (
    tester,
  ) async {
    final longLine = 'plot(${'close + ' * 48}needle)';
    final source = PineSourceController(
      text: '${'// earlier\r\n' * 40}$longLine',
    );
    addTearDown(source.dispose);
    await open(
      tester,
      source,
      diagnostic: PineDiagnostic(
        'compile',
        'unknown name',
        line: 41,
        column: longLine.indexOf('needle') + 1,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-jump-to-error')));
    await tester.pump();
    final horizontal =
        tester.widget<SingleChildScrollView>(find.byKey(axis)).controller!;
    final vertical =
        tester.widget<TextField>(find.byKey(editable)).scrollController!;
    expect(horizontal.offset, greaterThan(100));
    expect(vertical.offset, greaterThan(80));
    expect(source.selection.baseOffset, source.text.indexOf('needle'));
    await tester.tap(find.byTooltip('بحث واستبدال'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('pine-find')),
      '// earlier',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('التالي'));
    await tester.pump();
    expect(horizontal.offset, 0);
    expect(vertical.offset, 0);
    expect(source.selection.baseOffset, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard find advances without stealing the query focus', (
    tester,
  ) async {
    final original = '// first needle\nNaN// next needle';
    final source = PineSourceController(text: original);
    addTearDown(source.dispose);
    await open(tester, source);
    await tester.tap(find.byKey(editable));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final finder = find.byKey(const ValueKey('pine-find'));
    final searchFocus = tester.widget<TextField>(finder).focusNode!;
    expect(searchFocus.hasFocus, isTrue);
    await tester.enterText(finder, 'needle');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(source.selection.start, original.indexOf('needle'));
    expect(searchFocus.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(source.selection.start, original.lastIndexOf('needle'));
    expect(searchFocus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(finder, findsNothing);
    expect(tester.widget<TextField>(find.byKey(editable)).focusNode!.hasFocus,
        isTrue);
    expect(source.text, original);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard Tab accepts a bounded Pine suggestion', (tester) async {
    final source = PineSourceController(text: 'ta.em');
    addTearDown(source.dispose);
    await open(tester, source);
    await tester.tap(find.byKey(editable));
    source.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('pine-completion-ta.ema')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(source.text, 'ta.ema');
    expect(source.selection.extentOffset, 6);
  });
}
