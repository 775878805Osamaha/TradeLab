import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_private_strategy_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/engineering_preview/preview_strategy_library.dart';

Map<String, Object?> fixture({
  String id = 'ahv10',
  String kind = 'strategy',
  String source = 'strategy("demo")',
  int seconds = 60,
  bool emptyFeed = false,
}) =>
    {
      'schema': 1,
      'symbol': 'TEST:SYMBOL',
      'timeframe': '1',
      'rows': [
        [0, 60000, 1, 2, 0, 1, 4],
      ],
      'script': {'id': id, 'kind': kind, 'source': source},
      'feeds': [
        {
          'symbol': 'TEST:PEER',
          'timeframe': '1',
          'rows': [
            if (!emptyFeed) [0, seconds * 1000, 1, 2, 0, 1, 4],
          ],
        },
      ],
    };

void main() {
  test('choice does not authenticate or silently normalize data', () {
    expect(
      inspectPreviewStrategyFixture(fixture(), PreviewPrivateStrategy.ahv10),
      PreviewStrategyIntake.admittedForPreview,
    );
    expect(
      inspectPreviewStrategyFixture(fixture(), PreviewPrivateStrategy.fractal),
      PreviewStrategyIntake.wrongStrategy,
    );
    expect(
      inspectPreviewStrategyFixture(
        fixture(seconds: 30),
        PreviewPrivateStrategy.ahv10,
      ),
      PreviewStrategyIntake.unsupportedSessionFeed,
    );
    expect(
      inspectPreviewStrategyFixture(
        fixture(emptyFeed: true),
        PreviewPrivateStrategy.ahv10,
      ),
      PreviewStrategyIntake.invalidFile,
    );
    expect(
      inspectPreviewStrategyFixture(
        fixture(id: 'forever', kind: 'indicator', source: 'أ' * 32769),
        PreviewPrivateStrategy.forever,
      ),
      PreviewStrategyIntake.sourceTooLarge,
    );
  });

  testWidgets('private catalog selects file intent only', (tester) async {
    PreviewPrivateStrategy? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PreviewStrategyLibrary(onChoose: (value) => chosen = value),
        ),
      ),
    );
    expect(find.text('AHV10'), findsOneWidget);
    expect(find.text('Fractal'), findsOneWidget);
    expect(find.text('Forever'), findsOneWidget);
    expect(chosen, isNull);
    await tester.tap(find.text('Fractal'));
    expect(chosen, PreviewPrivateStrategy.fractal);
  });
  test('the decoded restricted private input retains its historical source',
      () {
    final data = fixture();
    data['script'] = <String, Object?>{
      ...data['script']! as Map<String, Object?>,
      'title': 'Synthetic receipt fixture',
      'enabled': true,
      'inputs': <String, Object>{},
    };
    expect(inspectPreviewStrategyFixture(data, PreviewPrivateStrategy.ahv10),
        PreviewStrategyIntake.admittedForPreview);
    final decoded = PreviewFixture.fromJson(data);
    expect(decoded.symbol, 'TEST:SYMBOL');
    expect(decoded.previewCandles.single.closeUtcMs, 60000);
    expect(decoded.script!.title, 'Synthetic receipt fixture');
    expect(decoded.script!.source, 'strategy("demo")');
    expect(decoded.feeds.single.symbol, 'TEST:PEER');
  });

  testWidgets('isolated library is owned chrome and a deliberate file choice',
      (tester) async {
    PreviewPrivateStrategy? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await choosePreview34PrivateStrategy(context);
                  },
                  child: const Text('Open'),
                )),
      ),
    ));
    final open = find.text('Open');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview34-panel-frame')), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    expect(selected, isNull);
    await tester.tap(find.byKey(const ValueKey('preview34-open-local-ahv10')));
    await tester.pumpAndSettle();
    expect(selected, PreviewPrivateStrategy.ahv10);
    expect(find.byKey(const ValueKey('preview34-panel-frame')), findsNothing);
  });
}
