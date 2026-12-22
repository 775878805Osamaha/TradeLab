import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_local_records.dart';
import 'package:tradelab_flutter/chart/chart_layout_library.dart';
import 'support/fault_records.dart';

void main() {
  String bar(int time) => jsonEncode({'v':1,'scope':'spot','timestamp':time,
      'ohlc':[1,2,1,2],'speed':'normal'});
  test('replay preserves unreadable and incompatible bytes until explicit recovery', () async {
    final disk = FaultRecords()..data = bar(1)..unreadable = true;
    final store = ChartLocalRecords(disk);
    await expectLater(store.restore(), throwsStateError);
    disk.unreadable = false;
    await store.checkpoint('spot', bar(2));
    expect(disk.data, bar(1));
    for (final bad in ['{','{"v":2}',bar(1).replaceFirst('{','{"future":1,')]) {
      disk.data = bad;
      await expectLater(store.restore(), throwsFormatException);
      await store.checkpoint('spot', bar(2));
      await store.checkpoint('spot', null);
      expect(disk.data, bad);
    }
    disk.data = bar(1);
    expect((await store.restore())!.timestamp, 1);
    disk.interrupted = true;
    await expectLater(store.checkpoint('spot', bar(2)), throwsStateError);
    expect(disk.data, bar(1));
    disk.interrupted = false;
    await store.restore();
    await store.checkpoint('spot',bar(3));
    expect((await ChartLocalRecords(disk).restore())!.timestamp, 3);
  });

  test('replay remount rejects stale saves and unrelated retirement', () async {
    final disk = FaultRecords()..data = bar(1);
    final a = ChartLocalRecords(disk), b = ChartLocalRecords(disk);
    await Future.wait([a.restore(), b.restore()]);
    disk.gate = Completer<void>();
    final first = a.checkpoint('spot',bar(2));
    final lateSave = expectLater(b.checkpoint('spot',bar(3)), throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(disk.writes, 0);
    disk.gate!.complete();
    await Future.wait([first,lateSave]);
    await a.checkpoint('other',null);
    expect(disk.data,bar(2));
    expect(disk.writes,1);
  });

  test('layout editor cannot overwrite new or malformed preferences', () async {
    final disk = FaultRecords();
    final a = ChartLocalRecords(disk), b = ChartLocalRecords(disk);
    final original = await a.layouts();
    final library = ChartLayoutLibrary();
    await b.saveLayouts(original,library,()=>true);
    await expectLater(a.saveLayouts(original,library,()=>true), throwsStateError);
    final saved = disk.data;
    disk.unreadable = true;
    await expectLater(b.saveLayouts(saved,library,()=>true), throwsStateError);
    disk.unreadable = false;
    expect(await ChartLocalRecords(disk).layouts(), saved);
    disk.data = '{"version":1,"items":{},"future":true}';
    await expectLater(a.saveLayouts(disk.data,library,()=>true), throwsFormatException);
    expect(disk.writes,1);
    disk.data = null;
    disk.interrupted = true;
    await expectLater(a.saveLayouts(null,library,()=>true), throwsStateError);
    disk.interrupted = false;
    await a.saveLayouts(null,library,()=>true);
    expect(await b.layouts(),saved);
  });
}
