import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview_strategy_library.dart';

Map<String, Object?> fixture({
  String id = 'ahv10',
  String kind = 'strategy',
  String source = 'strategy("demo")',
  int seconds = 60,
  bool emptyFeed = false,
}) => {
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
}
