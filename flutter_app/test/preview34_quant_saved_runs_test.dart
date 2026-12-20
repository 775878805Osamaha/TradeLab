import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_report_store.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_saved_runs.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const _start = 1735689600000;
const _minute = 60000;
const _storage = FlutterSecureStorage();

PineWorkspaceScript _strategy(
  String id, {
  int threshold = 2,
  PineLaneKind kind = PineLaneKind.strategy,
}) => PineWorkspaceScript(
  id: id,
  title: 'Synthetic strategy $id',
  kind: kind,
  source: '//@version=6\nstrategy("Test only")',
  inputs: {'threshold': threshold},
);

PreviewDeepReceipt _receipt(
  int frame, {
  bool curve = true,
  bool ledger = false,
}) => PreviewDeepReceipt(
  window: (
    start: DateTime.fromMillisecondsSinceEpoch(_start, isUtc: true),
    end: DateTime.fromMillisecondsSinceEpoch(_start + 3 * frame, isUtc: true),
  ),
  processed: 3,
  sha256: 'd' * 64,
  marketProvenance: PreviewDeepMarketProvenance(
    archiveSha256: 'a' * 64,
    marketSha256: 'b' * 64,
  ),
  broker: PreviewDeepBrokerSummary(
    fills: 2,
    closedTrades: 1,
    equity: '103.00',
    netProfit: '3.00',
    openProfit: '0.00',
    maxDrawdown: '2.00',
    recentClosed: ledger
        ? const [
            (
              entryBar: 0,
              exitBar: 2,
              direction: 'long',
              quantity: '0.024',
              entryPrice: '100.00',
              exitPrice: '112.00',
              net: '0.21',
            ),
          ]
        : null,
    equityCurve: curve
        ? [
            (openMs: _start, equity: 100.0, drawdown: 0.0),
            (openMs: _start + frame, equity: 98.0, drawdown: 2.0),
            (openMs: _start + 2 * frame, equity: 103.0, drawdown: 0.0),
          ]
        : const [],
  ),
);

Future<void> _save(
  PineWorkspaceScript script,
  String symbol,
  int frame, {
  bool curve = true,
  bool ledger = false,
}) => QuantNativeReportStore().save(
  symbol: symbol,
  timeframeMs: frame,
  script: script,
  receipt: _receipt(frame, curve: curve, ledger: ledger),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'enumerates exact retained scopes without changing secure storage',
    () async {
      final old = _strategy('old');
      final keep = _strategy('keep');
      await _save(old, 'BTCUSDT', _minute);
      await _save(keep, 'BTCUSDT', _minute);
      await _save(keep, 'ETHUSDT', 3 * _minute);
      await _save(keep, 'SOLUSDT', _minute);
      final bytes = await _storage.read(key: QuantNativeReportStore.storageKey);
      final fresh = QuantNativeReportStore();
      final runs = await fresh.listForWorkspace([
        _strategy('old', threshold: 3),
        keep,
        _strategy('indicator', kind: PineLaneKind.indicator),
      ]);
      expect(runs.map((r) => (r.strategyTitle, r.symbol, r.interval)), [
        ('Synthetic strategy keep', 'ETHUSDT', '3m'),
        ('Synthetic strategy keep', 'BTCUSDT', '1m'),
      ]);
      expect(
        runs.first.receipt.broker!.equityCurve,
        _receipt(3 * _minute).broker!.equityCurve,
      );
      expect(
        await fresh.listForWorkspace([_strategy('keep', threshold: 4)]),
        isEmpty,
      );
      expect(
        await _storage.read(key: QuantNativeReportStore.storageKey),
        bytes,
      );
      expect(
        await fresh.read(symbol: 'SOLUSDT', timeframeMs: _minute, script: keep),
        isNotNull,
      );
      expect(
        await fresh.read(symbol: 'BTCUSDT', timeframeMs: _minute, script: old),
        isNotNull,
      );
      expect(() => runs.clear(), throwsUnsupportedError);
    },
  );

  test(
    'damaged storage is unavailable, not represented as an empty shelf',
    () async {
      await _save(_strategy('keep'), 'BTCUSDT', _minute);
      final old = await _storage.read(key: QuantNativeReportStore.storageKey);
      final broken = jsonDecode(old!) as Map<String, dynamic>;
      broken['sha256'] = '0' * 64;
      final raw = jsonEncode(broken);
      await _storage.write(key: QuantNativeReportStore.storageKey, value: raw);
      final fresh = QuantNativeReportStore();
      await expectLater(
        fresh.listForWorkspace([_strategy('keep')]),
        throwsFormatException,
      );
      expect(await _storage.read(key: QuantNativeReportStore.storageKey), raw);
    },
  );

  for (final code in ['ar', 'en']) {
    testWidgets('stored scope shows archived result and retires it ($code)', (
      t,
    ) async {
      final script = _strategy('keep');
      final retirement = ValueNotifier<bool>(false);
      addTearDown(retirement.dispose);
      final runs = (await t.runAsync(() async {
        await _save(script, 'BTCUSDT', _minute, ledger: true);
        await _save(script, 'ETHUSDT', 3 * _minute, curve: false);
        return QuantNativeReportStore().listForWorkspace([script]);
      }))!;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 850);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Preview34QuantSavedRuns(
            runs: runs,
            current: () => true,
            retirement: retirement,
          ),
        ),
      );
      final withoutCurve = find.byKey(const Key('quant-saved-run-open-0'));
      await t.ensureVisible(withoutCurve);
      await t.tap(withoutCurve);
      await t.pumpAndSettle();
      expect(find.byType(PreviewDeepEquityCurve), findsNothing);
      expect(
        find.text(
          code == 'ar'
              ? 'لا يوجد منحنى محفوظ لهذه النتيجة.'
              : 'No curve was retained for this result.',
        ),
        findsOneWidget,
      );
      final withCurve = find.byKey(const Key('quant-saved-run-open-1'));
      final scrollable = find
          .descendant(
            of: find.byKey(const Key('quant-saved-runs-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      await t.scrollUntilVisible(withCurve, 180, scrollable: scrollable);
      await t.pumpAndSettle();
      expect(withCurve.hitTestable(), findsOneWidget);
      await t.tap(withCurve);
      await t.pumpAndSettle();
      expect(find.text('2025-01-01T00:03:00.000Z'), findsOneWidget);
      expect(
        find.text(code == 'ar' ? 'الصفقات المغلقة' : 'Closed trades'),
        findsOneWidget,
      );
      expect(find.byType(PreviewDeepEquityCurve), findsOneWidget);
      expect(find.text('3.00'), findsOneWidget);
      expect(find.text('d' * 64), findsNothing);
      expect(find.byKey(const Key('quant-saved-runs-back')), findsOneWidget);

      final drawdown = find.byKey(const Key('deep-curve-select-drawdown'));
      await t.scrollUntilVisible(drawdown, 120, scrollable: scrollable);
      await t.tap(drawdown);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('deep-drawdown-curve')), findsOneWidget);

      final trades = find.byKey(const Key('quant-saved-run-trades'));
      await t.scrollUntilVisible(trades, 140, scrollable: scrollable);
      await t.tap(trades);
      await t.pumpAndSettle();
      final trade = find.byKey(const Key('quant-saved-run-trade-0'));
      await t.scrollUntilVisible(trade, 160, scrollable: scrollable);
      expect(
        find.descendant(of: trade, matching: find.text('0.024')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: trade,
          matching: find.text('2025-01-01T00:02:00.000Z'),
        ),
        findsOneWidget,
      );
      final risk = find.byKey(const Key('quant-saved-run-monthly-risk'));
      // The list contains a built but offscreen row at this offset.
      // Bring its real control into view before touching it.
      await t.ensureVisible(risk);
      await t.pumpAndSettle();
      expect(risk.hitTestable(), findsOneWidget);
      await t.tap(risk);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('strategy-monthly-sharpe')), findsNothing);
      expect(
        find.textContaining(
          code == 'ar'
              ? 'شهريتان متتاليتان'
              : 'Two consecutive complete UTC months',
        ),
        findsOneWidget,
      );

      retirement.value = true;
      await t.pumpAndSettle();
      expect(find.byKey(const Key('quant-saved-runs-retired')), findsOneWidget);
      expect(find.byType(PreviewDeepEquityCurve), findsNothing);
      expect(find.text(script.title), findsNothing);
      expect(trade, findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
