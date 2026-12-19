import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_report_delta.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_report_store.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_saved_reports.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const tick = 300000;
const from = 1764547200000;

PreviewQuantObservation observation({
  String frame = '5m',
  int count = 7,
  double btc = .01,
  double eth = .03,
  double? correlation = .9,
}) => (
  interval: frame,
  samples: count,
  btc: btc,
  eth: eth,
  correlation: correlation,
);

PreviewQuantWindow window(int start, PreviewQuantObservation value) =>
    PreviewQuantWindow(
      interval: value.interval,
      firstClose: start,
      lastClose:
          start + value.samples * tick * (value.interval == '5m' ? 1 : 3),
      samples: value.samples,
      btc: value.btc,
      eth: value.eth,
      correlation: value.correlation,
    );

Finder key(String value) => find.byKey(Key(value));

void registerQuantReportComparisonCases() {
  test('subtraction is signed, bounded, typed and never inferred', () {
    final a = observation();
    final b = observation(btc: .03, eth: .01, correlation: .4);
    final comparable = previewQuantReportDelta(a, b)!;
    expect(comparable.btcPercentagePoints, closeTo(2, 1e-12));
    expect(comparable.ethPercentagePoints, closeTo(-2, 1e-12));
    expect(comparable.correlation, closeTo(-.5, 1e-12));
    expect(previewQuantReportDelta(a, observation(frame: '15m')), isNull);
    expect(previewQuantReportDelta(a, observation(count: 8)), isNull);
    expect(
      previewQuantReportDelta(a, observation(correlation: null))!.correlation,
      isNull,
    );
    expect(
      previewQuantReportDelta(
        observation(btc: -1e308),
        observation(btc: 1e308),
      )!.btcPercentagePoints,
      isNull,
    );
  });

  for (final (locale, width) in [('ar', 240.0), ('en', 320.0)]) {
    testWidgets(
      '$locale compares explicitly pinned reports without another write',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({});
        addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
        t.view.physicalSize = Size(width, 720);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        const storage = FlutterSecureStorage();
        final store = PreviewQuantReportStore(
          storage: storage,
          clock: () => DateTime.utc(2026),
        );
        addTearDown(store.dispose);
        final a = window(from, observation());
        final b = window(
          from + 12 * tick,
          observation(btc: .03, eth: .01, correlation: .4),
        );
        final c = window(from + 24 * tick, observation(frame: '15m', count: 8));
        await store.load();
        for (final report in [a, b, c]) {
          expect(await store.pin(report), PreviewQuantReportResult.saved);
        }
        final before = await storage.read(
          key: PreviewQuantReportStore.storageKey,
        );
        await t.pumpWidget(
          MaterialApp(
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
              locale == 'ar' ? Brightness.dark : Brightness.light,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.25)),
              child: child!,
            ),
            home: Preview34QuantSavedReports(reports: store),
          ),
        );
        Future<void> tap(Finder target) async {
          await t.ensureVisible(target);
          expect(target.hitTestable(), findsOneWidget);
          await t.tap(target);
          await t.pumpAndSettle();
        }

        Finder option(String slot, PreviewQuantWindow w) =>
            find.byKey(ValueKey(('quant-compare-pick', slot, w.id)));
        Future<void> choose(String slot, PreviewQuantWindow w) async {
          await tap(key('quant-compare-slot-$slot'));
          await tap(option(slot, w));
        }

        await tap(key('preview-quant-saved-compare'));
        expect(key('quant-compare-delta-correlation'), findsNothing);
        await choose('A', a);
        await tap(key('quant-compare-slot-B'));
        expect(option('B', a), findsNothing, reason: 'Slots must be distinct');
        await tap(option('B', b));
        expect(
          t.widget<Text>(key('quant-compare-correlation-A')).data,
          '0.9000',
        );
        expect(
          t.widget<Text>(key('quant-compare-correlation-B')).data,
          '0.4000',
        );
        expect(
          t.widget<Text>(key('quant-compare-window-A')).data,
          '2025-12-01 00:00 UTC\n2025-12-01 00:35 UTC',
        );
        expect(
          t.widget<Text>(key('quant-compare-window-B')).data,
          '2025-12-01 01:00 UTC\n2025-12-01 01:35 UTC',
        );
        final btcDifference = key('quant-compare-delta-btc');
        await t.ensureVisible(btcDifference);
        await t.pumpAndSettle();
        expect(btcDifference.hitTestable(), findsOneWidget);
        expect(
          t.widget<Text>(key('quant-compare-delta-btc')).data,
          'BTCUSDT: +2.000',
        );
        expect(
          t.widget<Text>(key('quant-compare-delta-eth')).data,
          'ETHUSDT: -2.000',
        );
        expect(
          t.widget<Text>(key('quant-compare-delta-correlation')).data,
          endsWith('\u2066-0.5000\u2069'),
        );
        await choose('B', c);
        final incomparable = key('quant-compare-incomparable');
        await t.ensureVisible(incomparable);
        await t.pumpAndSettle();
        expect(incomparable.hitTestable(), findsOneWidget);
        expect(key('quant-compare-incomparable'), findsOneWidget);
        expect(key('quant-compare-delta-correlation'), findsNothing);
        expect(key('quant-compare-window-B'), findsOneWidget);
        await choose('B', b);
        expect(
          await storage.read(key: PreviewQuantReportStore.storageKey),
          before,
        );

        // The popup can return a value before it has finished dismissing.
        // A report removed in that interval must not replace the admitted slot.
        await tap(key('quant-compare-slot-B'));
        final leaving = option('B', c);
        await t.ensureVisible(leaving);
        expect(leaving.hitTestable(), findsOneWidget);
        await t.tap(leaving);
        expect(await store.remove(c.id), PreviewQuantReportResult.removed);
        await t.pumpAndSettle();
        expect(
          t.widget<Text>(key('quant-compare-correlation-B')).data,
          '0.4000',
        );

        expect(await store.remove(a.id), PreviewQuantReportResult.removed);
        await t.pumpAndSettle();
        expect(key('quant-compare-retired'), findsOneWidget);
        expect(key('quant-compare-window-A'), findsNothing);
        expect(key('quant-compare-window-B'), findsOneWidget);
        expect(key('quant-compare-delta-correlation'), findsNothing);
        final updated = window(from, observation(correlation: .2));
        expect(await store.pin(updated), PreviewQuantReportResult.saved);
        await t.pumpAndSettle();
        expect(
          key('quant-compare-window-A'),
          findsNothing,
          reason: 'Repinning the same window does not revive an old selection',
        );
        await choose('A', updated);
        expect(
          t.widget<Text>(key('quant-compare-correlation-A')).data,
          '0.2000',
        );
        await tap(key('quant-compare-reset'));
        expect(key('quant-compare-window-A'), findsNothing);
        expect(key('quant-compare-window-B'), findsNothing);
        await tap(key('quant-compare-back'));
        expect(key('preview-quant-saved-reports'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
