import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';

void main() {
  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
        'Preview 34 chart actions fit a 320 dp screen in ${locale.languageCode}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final loading = Completer<PreviewFixture>();
      var immersive = false;
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onAccount: () {},
            onImmersive: (value) => immersive = value,
            loadMarket: (symbol, interval) => loading.future,
          ),
        ),
      ));
      await tester.pump();
      final bounds = <Rect>[];
      for (final control in [
        'symbol',
        'interval',
        'pine',
        'replay',
        'fullscreen',
        'chart-more'
      ]) {
        final action = find.byKey(Key('preview34-$control'));
        final frame = tester.getRect(action);
        expect(frame.left, greaterThanOrEqualTo(0));
        expect(frame.right, lessThanOrEqualTo(320));
        expect(frame.width, greaterThanOrEqualTo(44));
        expect(frame.height, greaterThanOrEqualTo(44));
        bounds.add(frame);
      }
      expect(bounds.every((rect) => rect.top == bounds.first.top), isTrue);
      for (var i = 0; i < bounds.length; i++) {
        expect(bounds.skip(i + 1).any(bounds[i].overlaps), isFalse);
      }
      await tester.tap(find.byKey(const Key('preview34-fullscreen')));
      await tester.pump();
      expect(immersive, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
