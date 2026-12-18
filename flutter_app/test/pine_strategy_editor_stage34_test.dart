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

  testWidgets('horizontal scroll keeps long source on its numbered row', (
    tester,
  ) async {
    final long = List.filled(180, 'm').join();
    final controller = PineSourceController(text: '$long\nplot(close)');
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        textTheme: const TextTheme(bodyLarge: TextStyle(letterSpacing: 3)),
      ),
      home: Scaffold(
          body: Align(
        alignment: Alignment.topLeft,
        child:
            SizedBox(width: 320, child: PineCodeEditor(controller: controller)),
      )),
    ));
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    final render = editable.renderEditable;
    final start = render.getLocalRectForCaret(const TextPosition(offset: 0));
    final end =
        render.getLocalRectForCaret(TextPosition(offset: long.length - 1));
    final next =
        render.getLocalRectForCaret(TextPosition(offset: long.length + 1));
    expect(end.top, closeTo(start.top, .01));
    expect(next.top, greaterThan(start.top));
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
      expect(saved.enabled, isFalse);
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
  testWidgets('starter insertion is local; Run activates a Pine paper demo', (
    tester,
  ) async {
    final workspace = PineWorkspaceSnapshot([]);
    PineWorkspaceScript? result;
    Finder keyed(String name) => find.byKey(ValueKey(name));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showPineStrategyEditor(
                  context,
                  workspace: workspace,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(keyed('pine-code-field'), '// existing draft');
    await tester.tap(keyed('pine-editor-starters'));
    await tester.pumpAndSettle();
    expect(find.text('Replace draft'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(find.descendant(
              of: keyed('pine-code-field'),
              matching: find.byType(EditableText)))
          .controller
          .text,
      '// existing draft',
    );
    await tester.tap(keyed('pine-editor-starters'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('pine-starter-strategy'));
    await tester.pumpAndSettle();
    expect(workspace.scripts, isEmpty);
    expect(result, isNull);
    await tester.tap(keyed('pine-editor-run'));
    await tester.pumpAndSettle();
    expect(result?.enabled, isTrue);
    expect(result?.kind, PineLaneKind.strategy);
    expect(result?.title, 'EMA crossover demo');
    expect(result?.source, contains('strategy.close("Demo long")'));
  });

  testWidgets('system and toolbar Back protect a changed Pine draft', (
    tester,
  ) async {
    final workspace = PineWorkspaceSnapshot([]);
    PineWorkspaceScript? result;
    var exits = 0;
    Finder keyed(String name) => find.byKey(ValueKey(name));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return TextButton(
            onPressed: () async {
              result = await showPineStrategyEditor(
                context,
                workspace: workspace,
              );
              exits++;
            },
            child: const Text('Open'),
          );
        }),
      ),
    ));

    Future<void> open() async {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    const source = '//@version=6\nindicator("My draft")\nplot(close)';
    await open();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exits, 1);
    expect(find.text('Unsaved changes'), findsNothing);

    await open();
    await tester.enterText(keyed('pine-code-field'), source);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final status = keyed('pine-editor-draft-status');
    expect(tester.widget<Text>(status).data, 'Unsaved changes');
    final exitHeading = find.byWidgetPredicate(
      (widget) => widget is Text &&
          widget.key != const ValueKey('pine-editor-draft-status') &&
          widget.data == 'Unsaved changes',
    );
    expect(exitHeading, findsOneWidget);
    expect(exits, 1);
    await tester.tap(keyed('pine-editor-draft-keep'));
    await tester.pumpAndSettle();
    expect(exitHeading, findsNothing);
    expect(tester.widget<Text>(status).data, 'Unsaved changes');
    final field = find.descendant(
        of: keyed('pine-code-field'), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(field).controller.text, source);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(exitHeading, findsOneWidget);
    await tester.tap(keyed('pine-editor-draft-save'));
    await tester.pumpAndSettle();
    expect(exits, 2);
    expect(result?.source, source);
    expect(result?.enabled, isFalse);
    expect(result?.title, 'My draft');
    expect(workspace.scripts, isEmpty);

    await open();
    await tester.enterText(keyed('pine-editor-title'), 'Changed title only');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(keyed('pine-editor-draft-discard'));
    await tester.pumpAndSettle();
    expect(exits, 3);
    expect(result, isNull);
    expect(find.text('Open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new v5 analysis and v6 paper templates stay local until saved', (
    tester,
  ) async {
    final workspace = PineWorkspaceSnapshot([]);
    PineWorkspaceScript? result;
    Finder keyed(String name) => find.byKey(ValueKey(name));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return TextButton(
            onPressed: () async {
              result =
                  await showPineStrategyEditor(context, workspace: workspace);
            },
            child: const Text('Open'),
          );
        }),
      ),
    ));

    Future<void> choose(String name) async {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('pine-editor-starters'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyed(name));
      await tester.tap(keyed(name));
      await tester.pumpAndSettle();
    }

    await choose('pine-starter-atr-channel');
    expect(result, isNull);
    await tester.tap(keyed('pine-editor-apply'));
    await tester.pumpAndSettle();
    expect(result?.kind, PineLaneKind.indicator);
    expect(result?.source, startsWith('//@version=5'));
    expect(result?.source, contains('ta.atr(period)'));
    expect(result?.enabled, isFalse);

    await choose('pine-starter-range-breakout');
    expect(result?.kind, PineLaneKind.indicator);
    await tester.tap(keyed('pine-editor-run'));
    await tester.pumpAndSettle();
    expect(result?.kind, PineLaneKind.strategy);
    expect(result?.source, contains('ta.highest(high, period)[1]'));
    expect(result?.source, contains('barstate.isconfirmed'));
    expect(result?.enabled, isTrue);
    expect(workspace.scripts, isEmpty);
  });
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
