import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';

void main() {
  for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
    testWidgets('UTC equity endpoints remain distinct and ordered at 260dp $direction',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(260, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final left = find.byKey(const Key('deep-equity-first'));
      final right = find.byKey(const Key('deep-equity-last'));

      Future<void> check(String from, String to, String a, String b) async {
        final points = [
          for (final iso in [from, to])
            (openMs: DateTime.parse(iso).millisecondsSinceEpoch,
              equity: 100.0, drawdown: 0.0),
        ];
        await tester.pumpWidget(MaterialApp(home: MediaQuery(
          data: const MediaQueryData(size: Size(260, 850),
              textScaler: TextScaler.linear(1.4)),
          child: Directionality(textDirection: direction,
            child: Scaffold(body: SingleChildScrollView(
              child: PreviewDeepEquityCurve(points: points))),
          ),
        )));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(left).data, a);
        expect(tester.widget<Text>(right).data, b);
        expect(tester.widget<Text>(left).semanticsLabel, from);
        expect(tester.widget<Text>(right).semanticsLabel, to);
        expect(tester.getCenter(left).dx, lessThan(tester.getCenter(right).dx));
        expect(tester.takeException(), isNull);
      }

      await check('2026-01-02T00:00:00.000Z', '2026-01-02T06:39:00.000Z',
          '00:00', '06:39');
      await check('2026-01-02T23:55:00.000Z', '2026-01-03T00:18:00.000Z',
          '2026-01-02\n23:55', '2026-01-03\n00:18');
      await check('2026-01-02T03:04:05.000Z', '2026-01-02T03:04:05.500Z',
          '03:04:05.000', '03:04:05.500');
      await check('2026-01-02T03:04:05.000Z', '2026-03-02T09:09:10.000Z',
          '2026-01-02', '2026-03-02');
    });
  }
}
