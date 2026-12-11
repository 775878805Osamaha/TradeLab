import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

void main() {
  test('completion replaces the token suffix, not source around it', () {
    final controller = PineSourceController(text: 'plot(ta.emx(close))\n');
    controller.selection = const TextSelection.collapsed(offset: 10);
    expect(controller.suggestions, contains('ta.ema'));
    expect(controller.applySuggestion('ta.ema'), isTrue);
    expect(controller.text, 'plot(ta.ema(close))\n');
    expect(controller.selection.extentOffset, 11);
    controller.dispose();
  });

  test('completion avoids quoted/comment text, selection, and composing', () {
    final controller = PineSourceController();
    for (final source in ['// ta.em', "plot('ta.em", 'plot("ta.em']) {
      controller.text = source;
      controller.selection = TextSelection.collapsed(offset: source.length);
      expect(controller.suggestions, isEmpty);
    }
    controller.value = const TextEditingValue(
      text: 'ta.em',
      selection: TextSelection(baseOffset: 1, extentOffset: 4),
    );
    expect(controller.suggestions, isEmpty);
    controller.value = const TextEditingValue(
      text: 'ta.em',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 2, end: 5),
    );
    expect(controller.suggestions, isEmpty);
    expect(controller.applySuggestion('ta.ema'), isFalse);
    controller.dispose();
  });

  test('location maps code points, keeps end-of-line within the source', () {
    final controller = PineSourceController(text: 'x\r\n"😀é"\n');
    expect(controller.lineCount, 3);
    expect(controller.offsetForLocation(2, 3), 6);
    expect(controller.offsetForLocation(2, 99), 8);
    expect(controller.offsetForLocation(3, 1), controller.text.length);
    expect(controller.offsetForLocation(4, 1), isNull);
    controller.dispose();
  });

  testWidgets('highlight preserves exact source and supports IME underline', (
    tester,
  ) async {
    final controller = _controllerForHighlight();
    final text = controller.text;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineCodeEditor(controller: controller)),
      ),
    );
    final field = tester.element(find.byKey(const ValueKey('pine-code-field')));
    final span = controller.buildTextSpan(context: field, withComposing: true);
    expect(span.toPlainText(), text);
    final fragments = span.children!.cast<TextSpan>();
    expect(fragments.any((item) => item.style?.color != null), isTrue);
    expect(
      fragments.any(
        (item) =>
            item.text == 'close' &&
            item.style?.decoration == TextDecoration.underline,
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('line jump and mobile completion leave valid editor state', (
    tester,
  ) async {
    final controller = PineSourceController(text: 'x\n' * 40 + 'ta.em');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PineCodeEditor(
            controller: controller,
            diagnostic: const PineDiagnostic(
              'compile',
              'Invalid call',
              line: 41,
              column: 6,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Invalid call'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pine-jump-to-error')));
    await tester.pumpAndSettle();
    expect(
      controller.selection,
      TextSelection.collapsed(offset: controller.text.length),
    );
    await tester.tap(find.byKey(const ValueKey('pine-completion-ta.ema')));
    await tester.pumpAndSettle();
    expect(controller.text, endsWith('ta.ema'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  test('local script IDs are valid and omit strategy data', () {
    final first = allocateLocalPineScriptId([]);
    final second = allocateLocalPineScriptId([first]);
    expect(PineWorkspaceScript.idPattern.hasMatch(first), isTrue);
    expect(PineWorkspaceScript.idPattern.hasMatch(second), isTrue);
    expect(second, isNot(first));
  });

  testWidgets(
    'new script generates identity, editing keeps it and hides JSON',
    (tester) async {
      final workspace = PineWorkspaceSnapshot([]);
      PineWorkspaceScript? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async {
                    result = await showPineStrategyEditor(
                      context,
                      workspace: workspace,
                      script: result,
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('المدخلات (JSON)'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('pine-editor-title')),
        'EMA',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pine-code-field')),
        '//@version=6\nindicator("EMA")\nplot(ta.ema(close, 20))',
      );
      await tester.tap(find.byKey(const ValueKey('pine-editor-apply')));
      await tester.pumpAndSettle();
      final saved = result!;
      expect(saved.title, 'EMA');
      expect(PineWorkspaceScript.idPattern.hasMatch(saved.id), isTrue);
      expect(workspace.scripts, isEmpty);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('pine-editor-title')),
        'EMA 20',
      );
      await tester.tap(find.byKey(const ValueKey('pine-editor-apply')));
      await tester.pumpAndSettle();
      expect(result?.id, saved.id);
      expect(result?.title, 'EMA 20');
      expect(result?.source, saved.source);
    },
  );
}

PineSourceController _controllerForHighlight() {
  final controller = PineSourceController();
  controller.value = const TextEditingValue(
    text: '//@version=6\nplot(close)\n// example',
    selection: TextSelection.collapsed(offset: 23),
    composing: TextRange(start: 18, end: 23),
  );
  return controller;
}
