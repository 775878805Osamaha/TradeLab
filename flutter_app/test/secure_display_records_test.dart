import 'package:tradelab_flutter/data/tradelab_data.dart' show TradeSource;
import 'package:tradelab_flutter/engineering_preview/preview34_timeframe_favorites.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_public_history.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_interval_memory.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_style_memory.dart';
import 'package:tradelab_flutter/chart/chart_series_renderer.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_preferences.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

class _Disk implements FlutterSecureStorage {
  String? data;
  bool unavailable = false, interrupt = false;
  Completer<void>? pause;
  int writes = 0;

  Future<void> commit(String next) async {
    writes++;
    if (pause != null) await pause!.future;
    if (interrupt) throw StateError('interrupted before commit');
    data = next;
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #read) {
      if (unavailable) throw StateError('locked');
      return Future<String?>.value(data);
    }
    if (call.memberName == #write) return commit(call.namedArguments[#value] as String);
    throw StateError('unexpected');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('chart interval and style preserve unreadable and stale records', () async {
    const intervals = Preview34ChartIntervalStore();
    const styles = Preview34ChartStyleStore();
    const style = (kind: ChartKind.line, input: ChartPriceInput.close, baselinePercent: 50);
    const key = 'tradelab-preview-chart-spot-intervals-v1';
    const other = 'tradelab-preview-chart-spot-appearance-v1';
    FlutterSecureStorage.setMockInitialValues({key:'{', other:'{'});
    await expectLater(intervals.remember('BTCUSDT','5m',()=>true), throwsFormatException);
    await expectLater(styles.save('BTCUSDT','5m',style,()=>true), throwsFormatException);
    expect(await intervals.read(), '{');
    expect(await const FlutterSecureStorage().read(key: other), '{');
    FlutterSecureStorage.setMockInitialValues({});
    await Future.wait([
      intervals.remember('BTCUSDT','5m',()=>true),
      intervals.remember('ETHUSDT','1m',()=>true),
      intervals.remember('BTCUSDT','1m',()=>false),
    ]);
    expect(Preview34ChartIntervalMemory.decode(await intervals.read()),
        {'BTCUSDT':'5m', 'ETHUSDT':'1m'});
    expect(await styles.save('BTCUSDT','5m',style,()=>false), isFalse);
    expect(await styles.save('BTCUSDT','5m',style,()=>true), isTrue);
    expect(await const Preview34ChartStyleStore().read('BTCUSDT','5m'), style);
  });
  test('history retains damaged bytes and ignores stale completion', () async {
    const store = PlatformPublicBookmarkStore();
    const key = 'preview34-public-history-pending-v1';
    final start = DateTime.utc(2025, 1, 1).millisecondsSinceEpoch;
    String hint(String symbol) => PreviewPublicPendingDownload.prepare(
        symbol, start, start + 60000, start + 120000)!.encode();
    final first = hint('BTCUSDT'), second = hint('ETHUSDT');
    FlutterSecureStorage.setMockInitialValues({key: '{'});
    await expectLater(store.save(first), throwsFormatException);
    await store.clearIf('{');
    expect(await store.read(), '{');
    FlutterSecureStorage.setMockInitialValues({});
    await Future.wait([store.save(first), store.save(second), store.clearIf(first)]);
    expect(await const PlatformPublicBookmarkStore().read(), second);
    await expectLater(store.save('{'), throwsFormatException);
    expect(await store.read(), second);
  });

  test('timeframe edits reject stale snapshots without crossing providers', () async {
    const store = Preview34FrameFavoriteStore();
    const spot = TradeSource.binance;
    const allowed = ['1m','5m'];
    final first = Preview34FrameFavorites.encode(['1m'], allowed);
    final next = Preview34FrameFavorites.encode(['5m'], allowed);
    FlutterSecureStorage.setMockInitialValues({});
    Future<void> save(String? prior, String raw, bool owns) =>
        Preview34FrameFavorites.saveIfCurrent(store, spot, prior, raw, allowed, () => owns);
    final a = save(null, first, true);
    final b = expectLater(save(null, next, true), throwsStateError);
    await Future.wait([a,b]);
    expect(await store.read(spot), first);
    expect(await store.read(TradeSource.ctrader), isNull);
    await save(first, next, false);
    expect(await store.read(spot), first);
    await save(first, next, true);
    expect(await const Preview34FrameFavoriteStore().read(spot), next);
    FlutterSecureStorage.setMockInitialValues({Preview34FrameFavoriteStore.key(spot):'{'});
    await expectLater(save('{', first, true), throwsFormatException);
    expect(await store.read(spot), '{');
  });
  const dark = Preview34Preferences(dark: true, language: 'en');
  const light = Preview34Preferences();
  for (final mode in ['locked', 'interrupted', 'malformed', 'newer']) {
    test('display protects prior bytes and retries after $mode', () async {
      final disk = _Disk()..data = dark.encode();
      final store = Preview34PreferenceStore(storage: disk);
      disk.unavailable = mode == 'locked';
      disk.interrupt = mode == 'interrupted';
      if (mode == 'malformed') disk.data = '{';
      if (mode == 'newer') disk.data = '{"version":2,"dark":true,"language":"en"}';
      final old = disk.data;
      await expectLater(store.save(light), throwsA(anything));
      expect(disk.data, old);
      expect(disk.writes, mode == 'interrupted' ? 1 : 0);
      disk.unavailable = disk.interrupt = false;
      disk.data = dark.encode();
      expect((await store.load()).language, 'en');
      await store.save(light);
      final reopened = await Preview34PreferenceStore(storage: disk).load();
      expect(reopened.dark, isFalse);
      expect(reopened.language, 'ar');
    });
  }

  test('queued display edits and remount preserve intent order', () async {
    final disk = _Disk()..pause = Completer<void>();
    final store = Preview34PreferenceStore(storage: disk);
    final first = store.save(dark);
    final second = store.save(light);
    final read = Preview34PreferenceStore(storage: disk).load();
    await Future<void>.delayed(Duration.zero);
    expect(disk.writes, 1);
    disk.pause!.complete();
    await Future.wait([first, second]);
    expect((await read).encode(), light.encode());
    expect(disk.writes, 2);
  });

  test('viewport refuses damaged records then serializes scoped changes', () async {
    const scope = (provider: 'BINANCE_SPOT', symbol: 'BTCUSDT', timeframe: '5m');
    final key = PineViewportBookmarkStore.key(scope);
    String record(int time) => jsonEncode({'version':1, 'scope':key,
        'openUtcMs':time, 'spacing':10, 'xFraction':0.5});
    const store = PineViewportBookmarkStore();
    FlutterSecureStorage.setMockInitialValues({key:'{'});
    await expectLater(store.write(scope, record(1)), throwsFormatException);
    await expectLater(store.delete(scope), throwsFormatException);
    expect(await store.read(scope), '{');
    FlutterSecureStorage.setMockInitialValues({});
    await Future.wait([store.write(scope, record(2)), store.write(scope, record(3))]);
    expect(await const PineViewportBookmarkStore().read(scope), record(3));
  });

  test('drawing rail preserves unknown values and recovers', () async {
    const store = PineDrawingRailStore();
    final defaults = PineDrawingRailFavorites.encode(PineDrawingRailFavorites.defaults);
    FlutterSecureStorage.setMockInitialValues({PineDrawingRailStore.key:'{'});
    await expectLater(store.write(defaults), throwsFormatException);
    expect(await store.read(), '{');
    FlutterSecureStorage.setMockInitialValues({});
    await store.write(defaults);
    expect(await const PineDrawingRailStore().read(), defaults);
  });
}
