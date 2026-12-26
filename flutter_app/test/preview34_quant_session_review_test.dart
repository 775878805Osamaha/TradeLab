import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_session_review.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  const roles = <String, Map<String, dynamic>>{
    'chief': {
      'status': 'evaluated',
      'disposition': 'further_research_only',
      'details': {
        'conflicts': [
          {'support': 'sniper', 'objection': 'risk'},
        ],
      },
    },
    'risk': {
      'status': 'evaluated',
      'disposition': 'veto',
      'details': {'execution_veto': true},
      'reason_codes': ['development_only', 'no_execution_authority'],
    },
    'rug': {'status': 'blocked'},
    'journal': {
      'status': 'evaluated',
      'reason_codes': ['no_order_created'],
    },
  };

  for (final direction in TextDirection.values) {
    testWidgets(
      'review renders verified decisions at narrow width ($direction)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(350, 750));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final rtl = direction == TextDirection.rtl;
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(rtl ? 'ar' : 'en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(Brightness.dark),
            home: Directionality(
              textDirection: direction,
              child: const Scaffold(
                body: SingleChildScrollView(
                  child: Preview34QuantSessionReview(
                    roles: roles,
                    contextReceipt: {
                      'observed_through': '2025-01-31T23:00:00Z',
                    },
                    backtest: {'bars': 744, 'final_equity': '12414.95'},
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const Key('quant-session-status-rug')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('quant-session-counts')), findsOneWidget);
        Future<void> open(String key) async {
          final entry = find.byKey(Key(key));
          await tester.ensureVisible(entry);
          await tester.tap(entry);
          await tester.pumpAndSettle();
        }

        Future<void> close() async {
          Navigator.of(
            tester.element(find.byKey(const Key('quant-session-review'))),
          ).pop();
          await tester.pumpAndSettle();
        }

        await open('quant-open-risk-review');
        expect(
          find.text(rtl ? 'رفض التنفيذ' : 'Execution vetoed'),
          findsOneWidget,
        );
        await close();
        await open('quant-open-debate');
        expect(
          find.text(rtl ? 'اعتراض: RISK' : 'Objection: RISK'),
          findsOneWidget,
        );
        await close();
        await open('quant-open-performance');
        expect(find.text('12414.95'), findsOneWidget);
        expect(find.text(rtl ? 'غير مسجّل' : 'Not recorded'), findsNWidgets(3));
        await close();
        await open('quant-open-journey-journal');
        expect(
          find.text(rtl ? 'لم يُنشأ أي أمر' : 'No order was created'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('empty receipt exposes no actionable result panels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: preview34Theme(Brightness.light),
        home: const Scaffold(
          body: Preview34QuantSessionReview(
            roles: {},
            contextReceipt: null,
            backtest: null,
          ),
        ),
      ),
    );
    for (final key in [
      'quant-open-debate',
      'quant-open-risk-review',
      'quant-open-performance',
      'quant-open-journey-journal',
    ]) {
      expect(
        tester.widget<PreviewAction>(find.byKey(Key(key))).onPressed,
        isNull,
      );
    }
    expect(
      find.text('Evaluated: 0 · Blocked: 0 · Not started: 10'),
      findsOneWidget,
    );
  });
}
