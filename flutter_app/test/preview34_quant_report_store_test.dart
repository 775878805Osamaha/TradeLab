import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_report_store.dart';

const _first = 1764547200000;
const _pin = 1764619200000;
PreviewQuantWindow _window(int shift) => PreviewQuantWindow(
      interval: '5m',
      firstClose: _first + shift * 300000,
      lastClose: _first + (shift + 7) * 300000,
      samples: 7,
      btc: .01,
      eth: -.02,
      correlation: -.9,
    );

class _BlockingStorage extends FlutterSecureStorage {
  final readGate = Completer<String?>();
  var writeGate = Completer<void>();
  String? candidate;
  bool firstRead = true;
  String? committed;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (!firstRead) return committed;
    firstRead = false;
    return readGate.future;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    candidate = value;
    await writeGate.future;
    committed = candidate;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
      'only explicit pins persist bounded public metadata across store lifetime',
      () async {
    final fresh = PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin));
    await fresh.load();
    expect(fresh.reports, isEmpty);
    const storage = FlutterSecureStorage();
    expect(await storage.read(key: PreviewQuantReportStore.storageKey), isNull);
    final window = _window(0);
    expect(await fresh.pin(window), PreviewQuantReportResult.saved);
    expect(await fresh.pin(window), PreviewQuantReportResult.existing);
    for (var i = 1; i < PreviewQuantReportStore.maxReports; i++) {
      expect(await fresh.pin(_window(i)), PreviewQuantReportResult.saved);
    }
    expect(await fresh.pin(_window(99)), PreviewQuantReportResult.full);
    final text = (await storage.read(key: PreviewQuantReportStore.storageKey))!;
    expect(text.length, lessThan(8192));
    final payload = jsonDecode(text) as Map;
    expect(payload.keys.toSet(), {'version', 'source', 'reports'});
    expect(payload['version'], 1);
    expect(payload['source'], 'BINANCE_SPOT_BTCUSDT_ETHUSDT');
    expect((payload['reports'].last as Map).keys.toSet(), {
      'interval',
      'firstClose',
      'lastClose',
      'samples',
      'btc',
      'eth',
      'correlation',
      'pinnedAtUtc'
    });
    fresh.dispose();
    final restored = PreviewQuantReportStore();
    await restored.load();
    expect(restored.state, PreviewQuantReportState.ready);
    expect(restored.reports.last.window.id, window.id);
    expect(restored.reports.last.window.correlation, -.9);
    expect(restored.reports.last.pinnedAtUtc, _pin);
    expect(await restored.remove(window.id), PreviewQuantReportResult.removed);
    restored.dispose();
    final afterDelete = PreviewQuantReportStore();
    await afterDelete.load();
    expect(afterDelete.reports.any((r) => r.window.id == window.id), isFalse);
    expect(afterDelete.reports.length, PreviewQuantReportStore.maxReports - 1);
    afterDelete.dispose();
  });

  test(
      'unknown schema, forged rows and oversized payloads fail closed and remain untouched',
      () async {
    const key = PreviewQuantReportStore.storageKey;
    const storage = FlutterSecureStorage();
    for (final bad in [
      '{"version":2,"source":"BINANCE_SPOT_BTCUSDT_ETHUSDT","reports":[]}',
      '{"version":1,"source":"CTRADER","reports":[]}',
      '{"version":1,"source":"BINANCE_SPOT_BTCUSDT_ETHUSDT","reports":[{"raw":[1]}]}',
      'x' * 8193,
    ]) {
      FlutterSecureStorage.setMockInitialValues({key: bad});
      final store = PreviewQuantReportStore();
      await store.load();
      expect(store.state, PreviewQuantReportState.unavailable);
      expect(store.reports, isEmpty);
      expect(await store.pin(_window(0)), PreviewQuantReportResult.unavailable);
      expect(await storage.read(key: key), bad);
      store.dispose();
    }
  });

  test('impossible pin chronology never writes or silently repairs data',
      () async {
    const storage = FlutterSecureStorage();
    const key = PreviewQuantReportStore.storageKey;
    final w = _window(0);
    final early = PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(w.lastClose - 1));
    await early.load();
    expect(await early.pin(w), PreviewQuantReportResult.invalid);
    expect(await storage.read(key: key), isNull);
    early.dispose();

    final late = PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin));
    await late.load();
    expect(await late.pin(w), PreviewQuantReportResult.saved);
    late.dispose();
    final original = (await storage.read(key: key))!;
    final earlyRead = PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin - 1));
    await earlyRead.load();
    expect(earlyRead.state, PreviewQuantReportState.unavailable);
    expect(earlyRead.reports, isEmpty);
    expect(await storage.read(key: key), original);
    earlyRead.dispose();

    final forged = jsonDecode(original) as Map;
    forged['reports'][0]['pinnedAtUtc'] = w.lastClose - 1;
    final altered = jsonEncode(forged);
    FlutterSecureStorage.setMockInitialValues({key: altered});
    final reader = PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin));
    await reader.load();
    expect(reader.state, PreviewQuantReportState.unavailable);
    expect(await reader.pin(w), PreviewQuantReportResult.unavailable);
    expect(await storage.read(key: key), altered);
    reader.dispose();
  });

  test('concurrent report screens cannot overwrite a newer snapshot', () async {
    PreviewQuantReportStore open() => PreviewQuantReportStore(
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin));
    final left = open(), right = open();
    await Future.wait([left.load(), right.load()]);
    expect(await Future.wait([left.pin(_window(0)), right.pin(_window(1))]),
        [PreviewQuantReportResult.saved, PreviewQuantReportResult.unavailable]);
    await right.load();
    expect(right.reports.single.window.id, _window(0).id);
    expect(await right.pin(_window(1)), PreviewQuantReportResult.saved);
    expect(await left.remove(_window(0).id), PreviewQuantReportResult.unavailable);
    await left.load();
    expect(left.reports.map((e) => e.window.id), [_window(1).id, _window(0).id]);
    left.dispose();
    right.dispose();
  });

  test('unavailable first read preserves an existing pinned report through retry', () async {
    final storage = _BlockingStorage();
    final clock = DateTime.fromMillisecondsSinceEpoch(_pin);
    final seed = PreviewQuantReportStore(storage: storage, clock: () => clock);
    storage.readGate.complete(null);
    await seed.load();
    storage.writeGate.complete();
    expect(await seed.pin(_window(0)), PreviewQuantReportResult.saved);
    seed.dispose();
    final failed = _BlockingStorage()..committed = storage.committed;
    final report = PreviewQuantReportStore(storage: failed, clock: () => clock);
    addTearDown(report.dispose);
    final loading = report.load();
    await Future<void>.delayed(Duration.zero);
    failed.readGate.completeError(StateError('locked'));
    await loading;
    expect(await report.pin(_window(1)), PreviewQuantReportResult.unavailable);
    expect(failed.candidate, isNull);
    expect(failed.committed, storage.committed);
    await report.load();
    expect(report.reports.single.window.id,_window(0).id);
  });

  test('delayed read/write never publishes prematurely or races later events',
      () async {
    final storage = _BlockingStorage();
    final store = PreviewQuantReportStore(
        storage: storage,
        clock: () => DateTime.fromMillisecondsSinceEpoch(_pin));
    final pendingRead = store.load();
    expect(await store.pin(_window(0)), PreviewQuantReportResult.busy);
    expect(storage.candidate, isNull);
    storage.readGate.complete(null);
    await pendingRead;
    final pendingPin = store.pin(_window(0));
    expect(store.reports, isEmpty);
    expect(await store.pin(_window(1)), PreviewQuantReportResult.busy);
    storage.writeGate.complete();
    expect(await pendingPin, PreviewQuantReportResult.saved);
    expect(store.reports.single.window.id, _window(0).id);

    storage.writeGate = Completer<void>();
    final remove = store.remove(_window(0).id);
    await Future<void>.delayed(Duration.zero);
    expect(storage.candidate, isNot(storage.committed));
    storage.writeGate.completeError(StateError('Unable to confirm write'));
    expect(await remove, PreviewQuantReportResult.unavailable);
    expect(store.state, PreviewQuantReportState.unavailable);
    expect(store.reports, isEmpty,
        reason: 'Do not present uncertain stored state');
    expect(await store.pin(_window(1)), PreviewQuantReportResult.unavailable);
    await store.load();
    expect(store.reports.single.window.id, _window(0).id);
    store.dispose();
  });
}
