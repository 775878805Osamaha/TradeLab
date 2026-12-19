import 'dart:convert';
import 'dart:io';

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

  test('wire aliases and overlapping companion rows do not pass intake', () {
    final alias = fixture();
    final feed =
        (alias['feeds']! as List<Object?>).single as Map<String, Object?>;
    alias['feeds'] = [
      feed,
      {...feed, 'timeframe': '60S'}
    ];
    expect(inspectPreviewStrategyFixture(alias, PreviewPrivateStrategy.ahv10),
        PreviewStrategyIntake.duplicateSupplementalFeed);

    alias['feeds'] = [
      {
        ...feed,
        'rows': [
          [0, 60000, 1, 2, 0, 1, 4],
          [30000, 90000, 1, 2, 0, 1, 4],
        ],
      }
    ];
    expect(inspectPreviewStrategyFixture(alias, PreviewPrivateStrategy.ahv10),
        PreviewStrategyIntake.invalidFile);
  });

  test('app-owned picker copy is bounded, sanitized and removed', () async {
    final directory = await Directory.systemTemp.createTemp('preview-owner-');
    addTearDown(() => directory.delete(recursive: true));
    final original = File('${directory.path}/provider-original.json');
    final copy = File('${directory.path}/picker-copy.json');
    final data = fixture();
    data['script'] = <String, Object?>{
      ...data['script']! as Map<String, Object?>,
      'title': 'Synthetic copy',
      'enabled': true,
      'inputs': <String, Object>{},
    };
    final payload = jsonEncode(data);
    await original.writeAsString(payload);
    await original.copy(copy.path);
    final admitted =
        await loadPreviewStrategyPickerCopy(copy, PreviewPrivateStrategy.ahv10);
    expect(admitted.script!.title, 'Synthetic copy');
    expect(await copy.exists(), false);
    expect(await original.readAsString(), payload);

    for (final bytes in <List<int>>[
      [],
      [0xff],
      utf8.encode('{synthetic_token}'),
      utf8.encode(jsonEncode({...data, 'rows': []})),
    ]) {
      await copy.writeAsBytes(bytes);
      await expectLater(
        loadPreviewStrategyPickerCopy(copy, PreviewPrivateStrategy.ahv10),
        throwsA(isA<PreviewStrategyReadFailure>().having(
            (e) => e.verdict, 'verdict', PreviewStrategyIntake.invalidFile)),
      );
      expect(await copy.exists(), false);
    }

    final large = await copy.open(mode: FileMode.write);
    await large.truncate(previewOwnerFixtureMaxBytes + 1);
    await large.close();
    await expectLater(
      loadPreviewStrategyPickerCopy(copy, PreviewPrivateStrategy.ahv10),
      throwsA(isA<PreviewStrategyReadFailure>().having(
          (e) => e.verdict, 'verdict', PreviewStrategyIntake.fileTooLarge)),
    );
    expect(await copy.exists(), false);
    expect(await original.readAsString(), payload);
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
