import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_price_axis_gesture.dart';
import 'package:tradelab_flutter/chart/chart_time_axis_gesture.dart';

void main() {
  testWidgets(
      'Chart axes localize semantics and keep keyboard commands distinct',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final time = <(double, double)>[];
    final price = <(double, double)>[];
    var resets = 0;
    var menus = 0;
    Future<void> mount(String language) async {
      await tester.pumpWidget(MaterialApp(
        locale: Locale(language),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Center(
            child: SizedBox(
                width: 200,
                height: 80,
                child: Column(children: [
                  SizedBox(
                      height: 30,
                      width: 200,
                      child: ChartTimeAxisGesture(
                          onStart: () {},
                          onZoom: (d, a) => time.add((d, a)),
                          onReset: () => resets++,
                          child: const SizedBox.expand())),
                  SizedBox(
                      height: 50,
                      width: 200,
                      child: ChartPriceAxisGesture(
                          onStart: () {},
                          onZoom: (d, a) => price.add((d, a)),
                          onReset: () => resets++,
                          onMenu: () => menus++)),
                ]))),
      ));
      await tester.pumpAndSettle();
    }

    await mount('en');
    expect(find.bySemanticsLabel('Time scale'), findsOneWidget);
    expect(find.bySemanticsLabel('Price scale'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(time, [(24.0, 100.0)]);
    expect(resets, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(price, [(-24.0, 25.0)]);
    expect(menus, 1);
    await mount('ar');
    expect(find.bySemanticsLabel('مقياس الزمن'), findsOneWidget);
    expect(find.bySemanticsLabel('مقياس السعر'), findsOneWidget);
      semantics.dispose();
  });
}
