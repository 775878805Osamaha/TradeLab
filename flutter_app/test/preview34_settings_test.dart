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

  testWidgets(
    'full settings row activates at the accessory edge in compact RTL',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.45)),
            child: child!,
          ),
          home: Scaffold(
            body: Preview34Settings(
              dark: false,
              locale: const Locale('ar'),
              onDark: (_) {},
              onLocale: (_) {},
            ),
          ),
        ),
      );
      final row = tester.getRect(
        find.byKey(const ValueKey('preview34-account')),
      );
      expect(row.height, greaterThanOrEqualTo(52));
      await tester.tapAt(Offset(row.left + 22, row.center.dy));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('preview34-panel-frame')),
        findsOneWidget,
      );
      expect(find.text('مصدر عام'), findsOneWidget);
      expect(find.text('غير متصل'), findsOneWidget);
      expect(
        find.textContaining('القراءة فقط بعد موافقة منفصلة'),
        findsOneWidget,
      );
      expect(find.text('اتصال'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
