import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
