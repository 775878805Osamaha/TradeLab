import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_ahv10.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_ahv10_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';

Widget _tester(String language, {bool admitted = false}) => MaterialApp(
  locale: Locale(language),
  supportedLocales: const [Locale('ar'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(
    body: Preview34StrategyResults(lanes: const [], showAnnualResearch: admitted),
  ),
);

void main() {
  test('annual packet rejects truncation and changed market or strategy identity', () {
    final doc = ep40ReadAhv10(ep40Ahv10Json)!;
    expect(doc['minutes'], 525600);
    expect(doc['bars'], 175200);
    expect(doc['positive_days'], 183);
    expect(doc['monthly_pct'], hasLength(12));
    expect(ep40ReadAhv10(ep40Ahv10Json.substring(1)), isNull);
    expect(ep40ReadAhv10(ep40Ahv10Json.replaceFirst('175200', '175201')), isNull);
    expect(ep40ReadAhv10(ep40Ahv10Json.replaceFirst('c56228d7', '00000000')), isNull);
  });

  test('accepted default year has no fills and excludes the prior sizing experiment', () {
    final doc = ep40ReadAhv10(ep40Ahv10Json)!;
    final run = doc['fixed'] as Map<String, dynamic>;
    expect(run['timeline'], 'fb9d1745741f92ba51cea0992aa04db3ddeb134b0948734cee4e9f44cd279578');
    expect(run['entries'], 11602);
    expect(run['unfilled'], run['entries']);
    expect(run['fills'], 0);
    expect(run['end'], '10000');
    expect(doc['sensitivity'], isNull);
  });

  testWidgets('historical reference is hidden by default', (tester) async {
    await tester.pumpWidget(_tester('en'));
    await tester.pumpAndSettle();
    expect(find.byType(Ep40Ahv10Link), findsNothing);
  });

  for (final language in ['ar', 'en']) {
    testWidgets('narrow $language study separates verified results from absent runs', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_tester(language, admitted: true));
      await tester.pumpAndSettle();
      final doc = ep40ReadAhv10(ep40Ahv10Json)!;
      await tester.tap(find.byKey(const Key('ahv10-reference')));
      await tester.pumpAndSettle();
      expect(find.text('BINANCE:BTCUSDT · 3m · 2025 UTC'), findsOneWidget);
      final text = tester.element(find.byKey(const Key('ahv10-assumption')));
      expect(Directionality.of(text),
          language == 'ar' ? TextDirection.rtl : TextDirection.ltr);
      for (final profile in ['fixed', 'sensitivity']) {
        final chip = find.byKey(Key(profile == 'fixed' ? 'ahv10-default' : 'ahv10-equity'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
        expect(find.byKey(const Key('ahv10-result')),
            doc[profile] == null ? findsNothing : findsOneWidget);
        expect(find.byKey(const Key('ahv10-unavailable')),
            doc[profile] == null ? findsOneWidget : findsNothing);
        expect(find.byKey(const Key('ahv10-no-trades')),
            doc[profile]?['fills'] == 0 ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      }
      final months = find.byKey(const Key('ahv10-months'));
      await tester.ensureVisible(months);
      await tester.pumpAndSettle();
      await tester.tap(months);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ahv10-month-1')), findsOneWidget);
      expect(find.byKey(const Key('ahv10-month-12')), findsOneWidget);
      expect(find.text('9.46%'), findsOneWidget);
      expect(find.text('-17.65%'), findsOneWidget);
      final button = find.byKey(const Key('ahv10-integrity'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(doc['source'] as String), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
