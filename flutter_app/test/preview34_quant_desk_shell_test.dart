import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

Finder key(String value) => find.byKey(ValueKey(value));

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets('$language Quant is a direct destination with revocable visits',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 790);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final loads = <TradeSymbol>[];
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(language),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(
            language == 'ar' ? Brightness.dark : Brightness.light),
        home: Preview34Shell(
          dark: language == 'ar',
          onDark: (_) {},
          locale: Locale(language),
          onLocale: (_) {},
          marketLoader: (symbol, frame) async {
            loads.add(symbol);
            const start = 1764547200000;
            return PreviewFixture(
              '',
              'BINANCE:${symbol.code}',
              '5',
              [
                for (var i = 0; i < 20; i++)
                  PineChartCandle(
                    const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                    start + i * 300000,
                    start + (i + 1) * 300000,
                  ),
              ],
              const [],
              null,
            );
          },
        ),
      ));
      await tester.pumpAndSettle();
      final research = key('preview34-tab-4');
      final settings = key('preview34-tab-2');
      final chart = key('preview34-tab-1');
      expect(key('preview-quant-workspace'), findsNothing);
      expect(tester.getSize(research).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(research).height, greaterThanOrEqualTo(48));
      expect(tester.getCenter(research).dx > tester.getCenter(chart).dx,
          language == 'en');

      await tester.tap(research);
      await tester.pumpAndSettle();
      final workspace = find.byType(Preview34QuantWorkspaceScreen);
      expect(workspace.hitTestable(), findsOneWidget);
      final state = tester.widget<Preview34QuantWorkspaceScreen>(workspace);
      expect(state.embedded, isTrue);
      expect(key('preview-quant-back'), findsNothing);
      expect(key('preview-quant-open-intent-receipt'), findsNothing);
      expect(state.launcher, isNotNull);
      final first = state.researchCurrent!();
      expect(first(), isTrue);
      final initialLoads = loads.length;

      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(first(), isFalse);
      expect(workspace.hitTestable(), findsNothing);
      await tester.tap(research);
      await tester.pumpAndSettle();
      expect(first(), isFalse);
      expect(loads, hasLength(initialLoads),
          reason: 'Quant navigation must not reload or activate the chart');
      final second = tester
          .widget<Preview34QuantWorkspaceScreen>(workspace)
          .researchCurrent!();
      expect(second(), isTrue);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(second(), isFalse);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(second(), isFalse,
          reason: 'Returning from background cannot revive a retired run');
      final third = tester
          .widget<Preview34QuantWorkspaceScreen>(workspace)
          .researchCurrent!();
      expect(third(), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(third(), isFalse);
    });
  }
}
