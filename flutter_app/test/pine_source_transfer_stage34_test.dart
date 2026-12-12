import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const _old = '//@version=6\nindicator("Current")\nplot(close)\n';
const _replacement = '//@version=6\r\nstrategy("وارد")\r\n// café 😀\r\n';
const _menu = ValueKey('pine-source-transfer');
const _paste = ValueKey('pine-source-paste');
const _copy = ValueKey('pine-source-copy');
const _confirm = ValueKey('pine-source-replace-confirm');
const _code = ValueKey('pine-code-field');
const _apply = ValueKey('pine-editor-apply');

void main() {
  final initial = PineWorkspaceScript(
    id: 'pine_existing',
    title: 'Draft',
    kind: PineLaneKind.indicator,
    source: _old,
    inputs: const {'private input': 'not exported'},
    enabled: false,
  );
  late String? clipboard;
  late List<MethodCall> calls;
  late PineWorkspaceScript? saved;
  final workspace = PineWorkspaceSnapshot([]);

  setUp(() {
    clipboard = null;
    calls = [];
    saved = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        calls.add(call);
        return clipboard == null ? null : {'text': clipboard};
      }
      if (call.method == 'Clipboard.setData') {
        calls.add(call);
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> open(WidgetTester tester, [PineWorkspaceScript? item]) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () async => saved = await showPineStrategyEditor(
                    context,
                    workspace: workspace,
                    script: item,
                  ),
                  child: const Text('Open'),
                )),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> transfer(WidgetTester tester, ValueKey key) async {
    await tester.tap(find.byKey(_menu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  String draft(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(_code)).controller!.text;

  testWidgets(
      'exports only explicit plaintext, with no metadata or startup access',
      (tester) async {
    await open(tester, initial);
    expect(calls, isEmpty);
    await transfer(tester, _copy);
    expect(calls.map((x) => x.method), ['Clipboard.setData']);
    expect(calls.single.arguments, {'text': _old});
    expect(saved, isNull);
    expect(workspace.scripts, isEmpty);
  });

  testWidgets(
      'replacement can be cancelled; explicit confirmation keeps exact bytes',
      (tester) async {
    clipboard = _replacement;
    await open(tester, initial);
    await transfer(tester, _paste);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(draft(tester), _old);
    await transfer(tester, _paste);
    await tester.tap(find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(draft(tester), _replacement);
    expect(saved, isNull);
    expect(workspace.scripts, isEmpty);
    await tester.tap(find.byKey(_apply));
    await tester.pumpAndSettle();
    expect(saved?.source, _replacement);
    expect(saved?.id, initial.id);
    expect(saved?.inputs, isEmpty);
    expect(saved?.enabled, isFalse);
    expect(saved?.kind, PineLaneKind.strategy);
  });

  testWidgets(
      'rejects oversized UTF-8 and binary/empty clipboard without editing',
      (tester) async {
    await open(tester, initial);
    for (final invalid in ['ع' * 32769, 'plot(close)\u0000', ' \r\n', null]) {
      clipboard = invalid;
      await transfer(tester, _paste);
      expect(draft(tester), _old);
      expect(find.byKey(_confirm), findsNothing);
      expect(find.textContaining('exceeds 64 KiB'), findsOneWidget);
      expect(saved, isNull);
    }
  });

  testWidgets('a blank draft imports without a destructive confirmation',
      (tester) async {
    clipboard = _replacement;
    await open(tester);
    await transfer(tester, _paste);
    expect(draft(tester), _replacement);
    expect(find.byKey(_confirm), findsNothing);
    expect(saved, isNull);
  });
}
