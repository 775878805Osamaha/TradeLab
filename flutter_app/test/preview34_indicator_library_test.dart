import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

void main() {
  test('public sources and input bindings cannot evade workspace limits', () {
    final ema = preview34Indicators.first;
    expect(ema.bind({'Length': 8}).inputs, {'Length': 8});
    expect(ema.bind({'Length': 8}).source, ema.bind({'Length': 20}).source);
    expect(ema.inputs.single.parse('١٢'), 12);
    expect(ema.inputs.single.parse('۱۲'), 12);
    expect(ema.inputs.single.parse('8.0'), isNull);
    expect(ema.inputs.single.parse('8e0'), isNull);
    expect(() => ema.bind({'Length': 251}), throwsArgumentError);
    expect(() => ema.bind({'Length': 8.0}), throwsArgumentError);
    for (final indicator
        in preview34Indicators.where((entry) => !entry.attachable)) {
      expect(() => indicator.bind({}), throwsArgumentError);
    }
  });

  testWidgets('search, favorite filter, and validated chart settings',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(
          child:
              Preview34IndicatorLibrary(workspace: PineWorkspaceSnapshot([]))),
    )));
    await tester.enterText(find.byType(TextField), 'EMA');
    await tester.pump();
    expect(keyed('preview34-indicator-rsi'), findsNothing);
    await tester.tap(keyed('preview34-favorite-ema'));
    await tester.pump();
    await tester.tap(keyed('preview34-indicator-favorites'));
    await tester.pump();
    expect(keyed('preview34-indicator-ema'), findsOneWidget);
    await tester.tap(keyed('preview34-indicator-ema'));
    await tester.pumpAndSettle();
    final length = keyed('preview34-indicator-input-Length');
    await tester.enterText(length, '0');
    await tester.tap(keyed('preview34-indicator-add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a value within the shown range.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
