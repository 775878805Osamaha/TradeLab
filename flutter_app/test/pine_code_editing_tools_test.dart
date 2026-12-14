import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

TextEditingValue value(String text, int caret) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret),
);

void main() {
  test('search is literal, case-sensitive, non-overlapping and UTF-16', () {
    expect(pineLiteralMatches('😀...x.x.X.', 'x.'), [
      const TextRange(start: 5, end: 7),
      const TextRange(start: 7, end: 9),
    ]);
    expect(pineLiteralMatches('aaaa', 'aa'), [
      const TextRange(start: 0, end: 2),
      const TextRange(start: 2, end: 4),
    ]);
    expect(pineLiteralMatches('source', ''), isEmpty);
  });

  test('typing carries indentation and pairs code brackets only', () {
    const format = PineTypingFormatter();
    expect(
      format.formatEditUpdate(value('    x', 5), value('    x\n', 6)),
      value('    x\n    ', 10),
    );
    expect(
      format.formatEditUpdate(value('plot', 4), value('plot(', 5)),
      value('plot()', 5),
    );
    expect(
      format.formatEditUpdate(value('close', 5), value('close[', 6)),
      value('close[]', 6),
    );
    expect(
      format.formatEditUpdate(value('// close', 8), value('// close[', 9)),
      value('// close[', 9),
    );
    expect(
      format.formatEditUpdate(value('"hi', 3), value('"hi(', 4)),
      value('"hi(', 4),
    );
    expect(
      format.formatEditUpdate(value('plot', 4), value('plot(abc', 8)),
      value('plot(abc', 8),
    );
    final composing = value(
      'plot(',
      5,
    ).copyWith(composing: const TextRange(start: 4, end: 5));
    expect(format.formatEditUpdate(value('plot', 4), composing), composing);
  });

  test('bracket matching ignores non-code and crosses lines in UTF-16', () {
    const source = 'plot("😀[)]",\n    close[1]) // [)]';
    final c = PineSourceController(text: source);
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 4);
    expect(c.matchingBracket()?.start, source.indexOf(') //'));
    c.selection = TextSelection.collapsed(offset: source.indexOf('[)]'));
    expect(c.matchingBracket(), isNull);
    final inner = source.indexOf('[1]');
    c.selection = TextSelection(baseOffset: inner, extentOffset: inner + 1);
    expect(c.matchingBracket(), TextRange(start: inner + 2, end: inner + 3));
    c.text = '([)]\nplot(close)';
    c.selection = const TextSelection.collapsed(offset: 0);
    expect(c.matchingBracket(), isNull);
    c.selection = const TextSelection.collapsed(offset: 9);
    expect(c.matchingBracket()?.start, c.text.length - 1);
    c.value = c.value.copyWith(composing: const TextRange(start: 8, end: 10));
    expect(c.matchingBracket(), isNull);
  });

  testWidgets('diagnostic details exposes the whole message without editing', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close)');
    const message = 'Cannot compile the current draft. Review the full error.';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PineCodeEditor(
            controller: source,
            diagnostic: const PineDiagnostic('compile', message),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-diagnostic-details')));
    await tester.pumpAndSettle();
    final details = find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == message,
    );
    expect(details, findsOneWidget);
    expect(source.text, 'plot(close)');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('matching bracket navigates without editing the draft', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close[1])');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineCodeEditor(controller: source)),
      ),
    );
    source.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    final control = find.byKey(const ValueKey('pine-matching-bracket'));
    await tester.tap(control);
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 13, extentOffset: 14),
    );
    await tester.tap(control);
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 4, extentOffset: 5),
    );
    expect(source.text, 'plot(close[1])');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('find, replace all, undo and redo use same editing buffer', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close)\nplot(close)');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineCodeEditor(controller: source)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-code-field')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byTooltip('بحث واستبدال'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('pine-find')), 'close');
    await tester.pump();
    await tester.tap(find.byTooltip('التالي'));
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 5, extentOffset: 10),
    );
    await tester.enterText(
      find.byKey(const ValueKey('pine-replacement')),
      'open',
    );
    await tester.tap(find.text('الكل'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(source.text, 'plot(open)\nplot(open)');
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(source.text, 'plot(close)\nplot(close)');
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pump();
    expect(source.text, 'plot(open)\nplot(open)');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });
}
