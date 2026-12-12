import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_literal_inputs.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const script = '''
//@version=6
indicator("Example")
len = input.int(14, "Period")
ok = input.bool(true, 'Toggle')
t = input.string("A, B", "Message")
n = input.float(-1.25, "Threshold")
var n2 = input.int(2, "Not inferred")
n3 = input.float(1.0, "Range", minval=1)
n4 = input.int(1, "Repeated")
n5 = input.int(2, 'Repeated')
n6 = input.int(2.5, 'Bad int')
// n7 = input.int(4, 'Comment')
plot(close * len)
''';

void main() {
  test('discovery keeps only unambiguous typed literal declarations', () {
    final fields = discoverPineLiteralInputs(script);
    expect(fields.map((e) => e.title), [
      'Period',
      'Toggle',
      'Message',
      'Threshold',
    ]);
    expect(fields.map((e) => e.defaultValue), [14, true, 'A, B', -1.25]);
    expect(fields.first.site, '3:7');
    expect(fields.first.parseField('2.5'), isNull);
    expect(fields.first.parseField('20'), 20);
    expect(fields.last.parseField('1e+4'), 10000);
    expect(fields.last.parseField('1e+999'), isNull);
    expect(discoverPineLiteralInputs('x' * 65537), isEmpty);
  });

  testWidgets(
    'guided overrides apply only intended values; source stays exact',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(444, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const open = ValueKey('pine-inputs-open');
      const apply = ValueKey('pine-guided-inputs-apply');
      const edit = ValueKey(('pine-input-override', 'Period'));
      const input = ValueKey(('pine-input-value', 'Period'));
      final item = PineWorkspaceScript(
        id: 'example',
        title: 'Example',
        kind: PineLaneKind.indicator,
        source: script,
        inputs: const {
          '4:6': false,
          'Toggle': true,
          'Unrelated override': 'untouched',
        },
      );
      final workspace = PineWorkspaceSnapshot([item]);
      PineWorkspaceScript? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await showPineStrategyEditor(
                    context,
                    workspace: workspace,
                    script: item,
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
      await tester.tap(find.byKey(open));
      await tester.pumpAndSettle();
      expect(
        find.text('Toggle'),
        findsNothing,
      ); // Legacy title controls are manual.
      await tester.tap(find.byKey(edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(input), '2.5');
      await tester.ensureVisible(find.byKey(apply));
      await tester.tap(find.byKey(apply));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a valid value of the declared type.'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(input));
      await tester.enterText(find.byKey(input), '21');
      await tester.ensureVisible(find.byKey(apply));
      await tester.tap(find.byKey(apply));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(open));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(input)).controller!.text,
        '21',
      );
      await tester.tap(find.byKey(edit)); // Reset locally to default...
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2)); // ...but discard the reset.
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pine-editor-apply')));
      await tester.pumpAndSettle();
      expect(saved?.source, script);
      expect(saved?.inputs, {
        '3:7': 21,
        '4:6': false,
        'Toggle': true,
        'Unrelated override': 'untouched',
      });
      expect(item.inputs.containsKey('3:7'), isFalse);
    },
  );
}
