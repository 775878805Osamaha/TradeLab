import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  testWidgets(
    'settings groups expose only the owned routes and idle diagnostics',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: preview34Theme(Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Preview34Settings(
              dark: true,
              locale: const Locale('en'),
              onDark: (_) {},
              onLocale: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('preview34-account')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('preview34-panel-frame')),
        findsOneWidget,
      );
      expect(find.textContaining('after separate approval'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('preview34-advanced-diagnostics')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Record frames'), findsOneWidget);
      expect(find.text('Copy diagnostic JSON'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
