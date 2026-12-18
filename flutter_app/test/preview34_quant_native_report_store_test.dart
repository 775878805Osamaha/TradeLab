import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_report_store.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_backtest_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const t0 = 1735689600000;
const period = 60000;
const source = '//@version=6\nstrategy("Private witness")';

PineWorkspaceScript _script({
  String code = source,
  Map<String, Object> inputs = const {'x': 2, 'y': true},
}) => PineWorkspaceScript(
  id: 'native-test', title: 'Private title', kind: PineLaneKind.strategy,
  source: code, inputs: inputs,
);

PreviewDeepReceipt _result({
  bool provenance = true, bool malformed = false, bool points = true,
}) => PreviewDeepReceipt(
  window: (
    start: DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
    end: DateTime.fromMillisecondsSinceEpoch(t0 + 3 * period, isUtc: true),
  ),
  processed: 3,
  sha256: 'd' * 64,
  marketProvenance: provenance ? PreviewDeepMarketProvenance(
    archiveSha256: 'a' * 64, marketSha256: 'b' * 64,
  ) : null,
  broker: PreviewDeepBrokerSummary(
    fills: 2, closedTrades: 1, equity: '103.00', netProfit: '3.00',
    openProfit: '0.00', maxDrawdown: '2.00',
    equityCurve: points ? [
      (openMs: t0, equity: 100.0, drawdown: 0.0),
      (openMs: t0 + period, equity: 98.0, drawdown: 2.0),
      (openMs: t0 + 2 * period, equity: malformed ? 104.0 : 103.0, drawdown: 0.0),
    ] : const [],
  ),
);

Future<PreviewDeepReceipt?> _read(QuantNativeReportStore store, {
  String symbol = 'BTCUSDT', int frame = period, PineWorkspaceScript? script,
}) => store.read(symbol: symbol, timeframeMs: frame, script: script ?? _script());

Future<void> _save(QuantNativeReportStore store, PreviewDeepReceipt result) =>
    store.save(symbol: 'BTCUSDT', timeframeMs: period, script: _script(), receipt: result);

final class _SignedFixtureWorker implements PreviewDeepHistoryWorker {
  _SignedFixtureWorker(this.wire);
  final Map<String, dynamic> wire;
  var released = false;
  @override
  Future<Map<String, Object?>> deepBacktestCoverage(
      Map<String, Object?> scope) async => Map<String, Object?>.from(wire['coverage'] as Map);
  @override
  Future<Map<String, Object?>> deepBacktestRun(Map<String, Object?> scope, {
    required String source, required Map<String, Object?> inputs,
  }) async {
    expect(source, wire['source']);
    expect(inputs, isEmpty);
    expect(scope['start_ms'], 0);
    expect(scope['end_ms'], 400 * period);
    return Map<String, Object?>.from(wire['result'] as Map);
  }

  @override
  Future<void> dispose() async { released = true; }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  const fixturePath = String.fromEnvironment('TRADELAB_NATIVE_QUANT_FIXTURE');
  test('reopens engine-generated signed worker results, no clipboard import', () async {
    final wire = jsonDecode(File(fixturePath).readAsStringSync()) as Map<String, dynamic>;
    expect(wire['fixture'], 'signed_synthetic_native_worker');
    final strategy = _script(code: wire['source'] as String, inputs: const {});
    final workers = <_SignedFixtureWorker>[];
    final token = PreviewDeepCancellation();
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: period, script: strategy,
      cancellation: token, current: () => true,
      worker: () async {
        final worker = _SignedFixtureWorker(wire);
        workers.add(worker);
        return worker;
      },
    ))!;
    final report = await driver.run((
      start: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      end: DateTime.fromMillisecondsSinceEpoch(400 * period, isUtc: true),
    ), cancellation: token, onProcessed: (_) {});
    expect(workers, hasLength(2));
    expect(workers.every((w) => w.released), isTrue);
    expect(report.processed, 400);
    expect(report.broker!.fills, 48);
    expect(report.broker!.closedTrades, 24);
    expect(report.broker!.equityCurve, hasLength(256));
    await QuantNativeReportStore().save(
      symbol: 'BTCUSDT', timeframeMs: period, script: strategy, receipt: report);
    final reopened = (await _read(QuantNativeReportStore(), script: strategy))!;
    expect(reopened.sha256, report.sha256);
    expect(reopened.broker!.equityCurve, report.broker!.equityCurve);
    expect(reopened.marketProvenance!.archiveSha256, report.marketProvenance!.archiveSha256);
    expect(await _read(QuantNativeReportStore(), script: _script()), isNull);
  }, skip: fixturePath.isEmpty ? 'Run with the real signed-worker synthetic fixture' : false);

  test('reopens only the same symbol, frame, source and input revision', () async {
    final store = QuantNativeReportStore();
    final fixture = _result();
    expect(await _read(store), isNull);
    await _save(store, fixture);
    final fresh = QuantNativeReportStore();
    final saved = (await _read(fresh))!;
    expect(saved.sha256, fixture.sha256);
    expect(saved.processed, 3);
    expect(saved.window, fixture.window);
    expect(saved.broker!.equityCurve, fixture.broker!.equityCurve);
    expect(saved.marketProvenance!.marketSha256, 'b' * 64);
    expect(await _read(fresh, symbol: 'ETHUSDT'), isNull);
    expect(await _read(fresh, frame: 5 * period), isNull);
    expect(await _read(fresh, script: _script(code: '$source\nplot(close)')), isNull);
    expect(await _read(fresh, script: _script(inputs: {'x': 3, 'y': true})), isNull);
    expect(await _read(fresh, script: _script(inputs: {'y': true, 'x': 2})), isNotNull);
    final record = (await storage.read(key: QuantNativeReportStore.storageKey))!;
    expect(record, isNot(contains('Private')));
    expect(record, isNot(contains('BTCUSDT')));
  });

  test('rejects broken receipts and damaged storage without inventing curves', () async {
    final store = QuantNativeReportStore();
    await _save(store, _result(points: false));
    for (final result in [_result(provenance: false), _result(malformed: true)]) {
      await expectLater(_save(store, result), throwsFormatException);
      expect((await _read(store))!.broker!.equityCurve, isEmpty);
    }
    final raw = (await storage.read(key: QuantNativeReportStore.storageKey))!;
    final record = jsonDecode(raw) as Map;
    record['body'] = (record['body'] as String).replaceFirst('103.00', '999.00');
    await storage.write(key: QuantNativeReportStore.storageKey, value: jsonEncode(record));
    await expectLater(_read(store), throwsFormatException);
  });
}
