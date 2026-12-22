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
