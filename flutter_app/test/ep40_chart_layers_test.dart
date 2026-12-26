import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_drawing_layer_order.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

const _scope = (symbol: 'BTCUSDT', timeframe: '5m');
final _times = List.generate(70, (i) => 300000 * i);

class _MemoryShelf extends PineDrawingShelfStore {
  final values = <PineDrawingShelfScope, String>{};
  @override
  Future<String?> read(PineDrawingShelfScope scope) async => values[scope];
  @override
  Future<void> write(PineDrawingShelfScope scope, String value) async {
    values[scope] = value;
  }
}

List<PineWitnessTrend> _initial() => [
  for (var i = 0; i < 4; i++)
    PineWitnessTrend(
      (openUtcMs: _times[52 + i], price: 100.0 + i),
      (openUtcMs: _times[62 + i], price: 130.0 + i),
      objectName: ['Bravo', 'Charlie', 'Delta', 'Echo'][i],
      note: 'n$i',
    ),
];

void main() {
  test('step moves preserve future slots and selected order at either edge', () {
    final a = Object(), b = Object(), c = Object(), d = Object(), e = Object();
    final future = Object();
    final seen = [a, b, c, d, e];
    final all = [a, b, future, c, d, e];
    List<Object>? step(Set<Object> selected, bool front) =>
        PineDrawingLayerOrder.move(all, seen, selected,
            toFront: front, oneStep: true);
    expect(step({a, b, e}, true), [c, a, future, b, d, e]);
    expect(step({a, c, e}, false), [a, c, future, b, e, d]);
    expect(step({d, e}, true), isNull);
    expect(step({a, b}, false), isNull);
    expect(step({future}, true), isNull);
    expect(step({Object()}, false), isNull);
    expect(all, [a, b, future, c, d, e]);
  });

  test('version 1 metadata is optional, bounded and prefix-scoped', () {
    final old = _initial().first.copyWith(objectName: '');
    final legacy = PineDrawingShelfCodec.encode(_scope, [old], _times);
    expect(legacy, isNot(contains('objectName')));
    expect(legacy, isNot(contains('groupName')));
    final restored = PineDrawingShelfCodec.decode(_scope, legacy, _times).single;
    expect(restored.objectName, isEmpty);
    expect(restored.groupName, isEmpty);
    final changed = restored.copyWith(objectName: 'دعم', groupName: 'Morning');
    expect(changed.sameAnchorsAndStyle(restored), isFalse);
    final data = PineDrawingShelfCodec.encode(_scope, [changed], _times);
    final named = PineDrawingShelfCodec.decode(_scope, data, _times).single;
    expect(named.copyWith(hidden: true).objectName, 'دعم');
    expect(named.groupName, 'Morning');
    expect(named.note, old.note);
    expect(() => PineDrawingShelfCodec.decode(_scope, data, _times.take(60).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    for (final field in ['objectName', 'groupName']) {
      for (final bad in [null, false, 1, 'x' * 49, 'x\u202ey', 'x\ny', ' x']) {
        final value = jsonDecode(data) as Map;
        value['drawings'][0][field] = bad;
        expect(() => PineDrawingShelfCodec.decode(_scope, jsonEncode(value), _times),
            throwsFormatException);
      }
    }
  });

  for (final ar in [false, true]) {
    testWidgets('object names, groups, draw order and remount ar=$ar', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final shelf = _MemoryShelf();
      await shelf.write(_scope, PineDrawingShelfCodec.encode(_scope, _initial(), _times));
      final count = ValueNotifier(_times.length);
      addTearDown(count.dispose);
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(Finder item) async {
        expect(item, findsOneWidget);
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      Future<void> tools() => tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      Future<void> manager() async {
        await tools();
        await tap(key('drawing-open-objects'));
      }

      Future<void> mount() async {
        await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light),
          home: Scaffold(body: ValueListenableBuilder<int>(
            valueListenable: count,
            builder: (_, n, child) => PineViewportGesturePane(
              candles: List.filled(n, const TradeCandle(110, 160, 90, 120)),
              revealedOpenUtcMs: _times.take(n).toList(),
              plot: (_, size, plot) => const SizedBox.expand(),
              drawingWitness: true,
              drawingShelfStore: shelf,
              drawingShelfScope: _scope,
              seriesIdentity: _scope.symbol,
              witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true, editDrawings: true),
            ),
          )),
        ));
        await t.pumpAndSettle();
        await tools();
        await tap(find.text(ar ? 'استعادة الرسومات المحلية' : 'Restore local drawings'));
      }

      List<PineWitnessTrend> lines() {
        final dynamic painter = t.widget<CustomPaint>(find.byWidgetPredicate((w) =>
            w is CustomPaint && w.painter.runtimeType.toString() == '_TrendPainter')).painter;
        return painter.lines as List<PineWitnessTrend>;
      }

      Future<void> apply(String name) async {
        await t.enterText(key('drawing-name-field'), name);
        await t.pumpAndSettle();
        await tap(key('drawing-name-apply'));
      }

      await mount();
      await manager();
      await tap(key('drawing-object-rename-2'));
      await apply('Alpha');
      expect(lines()[2].objectName, 'Alpha');
      expect(lines()[2].note, 'n2');
      await tap(key('drawing-object-sort-name'));
      expect(t.getTopLeft(key('drawing-object-rename-2')).dy,
          lessThan(t.getTopLeft(key('drawing-object-rename-0')).dy));
      expect(lines().map((d) => d.note), ['n0', 'n1', 'n2', 'n3']);
      await tap(key('drawing-object-forward-2'));
      expect(lines().map((d) => d.note), ['n0', 'n1', 'n3', 'n2']);
      final batch = key('drawing-object-open-batch');
      await tap(batch);
      await tap(key('drawing-batch-item-0'));
      await tap(key('drawing-batch-item-1'));
      await tap(key('drawing-batch-set-group'));
      final name = ar ? 'الجلسة' : 'Session';
      await apply(name);
      expect(lines().map((d) => d.groupName), [name, name, '', '']);
      await t.ensureVisible(key('drawing-object-search'));
      await t.enterText(key('drawing-object-search'), ar ? 'الجَلْسَة' : 'session');
      await t.pumpAndSettle();
      expect(key('drawing-object-rename-3'), findsNothing);
      expect(key('drawing-object-rename-0'), findsOneWidget);
      await tap(key('drawing-object-clear-search'));
      await tap(batch);
      await tap(key('drawing-batch-group-0'));
      await tap(key('drawing-batch-forward'));
      expect(lines().map((d) => d.note), ['n3', 'n0', 'n1', 'n2']);
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      await tools();
      await tap(find.text(ar ? 'حفظ الرسومات محليًا' : 'Save drawings locally'));
      await tap(find.text(ar ? 'استبدال' : 'Overwrite'));
      await mount();
      expect(lines().map((d) => d.note), ['n3', 'n0', 'n1', 'n2']);
      expect(lines().map((d) => d.groupName), ['', name, name, '']);
      expect(lines().last.objectName, 'Alpha');
      await manager();
      await tap(batch);
      await tap(key('drawing-batch-group-0'));
      await tap(key('drawing-batch-hide'));
      expect(lines().map((d) => d.hidden), [false, true, true, false]);
      await tap(batch);
      await tap(key('drawing-batch-group-0'));
      await tap(key('drawing-batch-set-group'));
      await apply('');
      expect(lines().every((d) => d.groupName.isEmpty), isTrue);

      // Even after restoring the same prefix, reject the suspended editor.
      await tap(key('drawing-object-rename-0'));
      count.value = 10;
      await t.pumpAndSettle();
      count.value = _times.length;
      await t.pumpAndSettle();
      await apply('Rejected');
      expect(lines().first.objectName, 'Echo');
      expect(t.takeException(), isNull);
    });
  }
}
