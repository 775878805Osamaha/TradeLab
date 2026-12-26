import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

void main() {
  for (final locale in const [Locale('en'), Locale('ar')]) {
    final ar = locale.languageCode == 'ar';
    testWidgets(
        'Shared Preview chrome keeps owned routes usable in ${locale.languageCode}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final route = ValueNotifier<int>(0);
      addTearDown(route.dispose);
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
            body: ValueListenableBuilder(
          valueListenable: route,
          builder: (context, value, child) => switch (value) {
            0 => Preview34Settings(
                dark: ar, locale: locale, onDark: (_) {}, onLocale: (_) {}),
            1 => const Preview34StrategyResults(lanes: []),
            _ => Center(
                  child: PreviewAction(
                label: 'Editor',
                showLabel: true,
                onPressed: () => showPineStrategyEditor(context,
                    workspace: PineWorkspaceSnapshot([])),
              )),
          },
        )),
      ));
      await tester.pumpAndSettle();
      final settingsTitle = find.text(ar ? 'الإعدادات' : 'Settings');
      expect(settingsTitle, findsOneWidget);
      expect(find.text(ar ? 'العرض' : 'Display'), findsOneWidget);
      expect(find.text(ar ? 'البيانات والحساب' : 'Data and account'), findsOneWidget);
      expect(
          find.ancestor(
              of: settingsTitle, matching: find.byType(PreviewHeading)),
          findsOneWidget);
      final advanced = find.text(ar ? 'متقدم' : 'Advanced');
      await tester.scrollUntilVisible(advanced, 80);
      expect(
          find.ancestor(of: advanced, matching: find.byType(PreviewSectionLabel)),
          findsOneWidget);
      route.value = 1;
      await tester.pumpAndSettle();
      final testerTitle =
          find.text(ar ? 'مختبر الاستراتيجية' : 'Strategy Tester');
      expect(testerTitle, findsOneWidget);
      expect(
          find.ancestor(of: testerTitle, matching: find.byType(PreviewHeading)),
          findsOneWidget);
      expect(find.textContaining(ar ? 'لا صفقات حقيقية' : 'No live trades'),
          findsOneWidget);
      route.value = 2;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editor'));
      await tester.pumpAndSettle();
      final more = find.byKey(const ValueKey('pine-editor-more'));
      final title = find.byKey(const ValueKey('pine-editor-title'));
      expect(more.hitTestable(), findsOneWidget);
      expect(tester.getSize(more).width, greaterThanOrEqualTo(44));
      final decoration = tester.widget<TextField>(title).decoration!;
      expect(decoration.filled, true);
      expect(decoration.focusedBorder!.borderSide.width, 2);
      await tester.enterText(title, 'Stage52');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
            of: find.byType(PreviewHeading), matching: find.text('Stage52')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'Shared Preview command preserves keyboard activate and flat selection',
      (tester) async {
    int clicks = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Center(
              child: PreviewAction(
        label: 'Equity',
        showLabel: true,
        selected: true,
        flatSelection: true,
        tabIndicator: true,
        labelLines: 2,
        onPressed: () {
          clicks++;
        },
      ))),
    ));
    final caption = find.text('Equity');
    Focus.of(tester.element(caption)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(clicks, 2);
    final command = find.byType(PreviewAction);
    expect(tester.getSize(command).height, greaterThanOrEqualTo(44));
    final surface = tester
        .widgetList<Container>(find.descendant(
          of: command,
          matching: find.byType(Container),
        ))
        .firstWhere((candidate) => candidate.foregroundDecoration != null);
    expect((surface.decoration as BoxDecoration).color, isNull);
    expect(
        ((surface.foregroundDecoration as BoxDecoration).border! as Border)
            .bottom
            .width,
        2);
  });
}
