import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_indicator_templates.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_active_indicators.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_controls.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

PineWorkspaceScript _study(String id, int length, {StudyPrice price = StudyPrice.close}) =>
    preview34Indicators.singleWhere((d) => d.id == id).bind({'Length': length}, price: price);

PineWorkspaceScript _private(String id, {bool strategy = false}) =>
    PineWorkspaceScript(id: id, title: 'Local', source: 'private source',
        kind: strategy ? PineLaneKind.strategy : PineLaneKind.indicator);

void main() {
  const tall = Preview34StudyHeight.expanded;
  final ema = _study('ema', 19, price: StudyPrice.hlc3);
  final rsi = _study('rsi', 7);
  final private = _private('mine');
  final strategy = _private('rules', strategy: true);
  final source = changePreview34Indicator(PineWorkspaceSnapshot([
    ema, strategy, private, rsi,
  ]), rsi.id, Preview34IndicatorAction.hide);

  test('all current catalog and supported price bindings survive a template', () {
    var checked = 0;
    for (final study in preview34Indicators.where((s) => s.attachable)) {
      for (final price in StudyPrice.values) {
        if (study.pricedSource(price) == null) continue;
        final script = study.bind({
          for (final field in study.inputs) field.name: field.initial,
        }, price: price);
        final saved = Ep40IndicatorTemplate.capture('Study', PineWorkspaceSnapshot([script]), tall)!;
        final loaded = Ep40IndicatorTemplate.decode(Ep40IndicatorTemplate.encode([saved])).single;
        expect(loaded.studies.scripts.single.toJson(), script.toJson(),
            reason: '${study.id} ${price.name}');
        checked++;
      }
    }
    expect(checked, greaterThanOrEqualTo(131));
  });

  test('catalog settings round-trip without sources or private lanes', () {
    final saved = Ep40IndicatorTemplate.capture('الزخم', source, tall)!;
    final raw = Ep40IndicatorTemplate.encode([saved]);
    for (final forbidden in ['private source', 'mine', 'rules', '//@version', '"source"']) {
      expect(raw, isNot(contains(forbidden)));
    }
    final item = Ep40IndicatorTemplate.decode(raw).single;
    expect(item.name, 'الزخم');
    expect(item.height, tall);
    final result = item.apply(PineWorkspaceSnapshot([
      private, _study('sma', 9), strategy,
    ]))!;
    expect(result.scripts.map((s) => s.id), [private.id, ema.id, strategy.id, rsi.id]);
    expect(result.scripts[0], same(private));
    expect(result.scripts[2], same(strategy));
    expect(result.scripts[1].toJson(), ema.toJson());
    expect(result.scripts.last.toJson(), source.scripts.last.toJson());
    expect(item.apply(PineWorkspaceSnapshot([_private(ema.id)])), isNull);
    expect(item.apply(PineWorkspaceSnapshot([for (var i = 0; i < 4; i++) _private('a$i')])), isNull);
    expect(Ep40IndicatorTemplate.capture('test', PineWorkspaceSnapshot([private, strategy]), tall),
        isNull);
  });

  test('rejects unknown, conflicting and untrusted records as a whole', () {
    final saved = Ep40IndicatorTemplate.capture('Test', source, tall)!;
    final raw = Ep40IndicatorTemplate.encode([saved]);
    for (final value in [
      raw.replaceFirst('"v":1', '"v":2'),
      raw.replaceFirst('"name":"Test"', '"name":"x\\u202Ey"'),
      raw.replaceFirst('preview_builtin_ema', 'private'),
      raw.replaceFirst('hlc3', 'remote'),
      raw.replaceFirst('"Length":19', '"Length":999'),
      raw.replaceFirst('"Length":19', '"Length":19.5'),
      raw.replaceFirst('"enabled":true', '"source":"custom","enabled":true'),
      raw.replaceFirst('preview_builtin_rsi', 'preview_builtin_ema'),
    ]) {
      expect(value, isNot(raw));
      expect(() => Ep40IndicatorTemplate.decode(value), throwsFormatException);
    }
    final duplicate = Ep40IndicatorTemplate.capture('test', source, tall)!;
    expect(() => Ep40IndicatorTemplate.encode([saved, duplicate]), throwsFormatException);
    expect(() => Ep40IndicatorTemplate.encode([
      for (var i = 0; i < 9; i++) Ep40IndicatorTemplate.capture('T$i', source, tall)!,
    ]), throwsFormatException);
  });

  testWidgets('an unreadable or concurrently changed template book survives', (t) async {
    const key = Ep40IndicatorTemplate.storageKey;
    const storage = FlutterSecureStorage();
    const newer = '{"v":2,"items":[]}';
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    Future<void> open() async {
      await t.pumpWidget(MaterialApp(home: Ep40IndicatorTemplates(
        draft: PineWorkspaceSnapshot([ema]), height: tall,
      )));
      await t.pumpAndSettle();
    }
    await open();
    await storage.write(key: key, value: newer);
    await t.enterText(find.byKey(const Key('template-name')), 'Local');
    await t.pump();
    await t.tap(find.byKey(const Key('template-save')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('template-save')), findsNothing);
    expect(await storage.read(key: key), newer);
    await t.pumpWidget(const SizedBox.shrink());
    await open();
    expect(find.byKey(const Key('template-save')), findsNothing);
    expect(await storage.read(key: key), newer);
    expect(t.takeException(), isNull);
  });

  for (final ar in [true, false]) {
    testWidgets('save, load into a new draft, cancel, apply and delete ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const storage = FlutterSecureStorage();
      Future<String?> read() => storage.read(key: Ep40IndicatorTemplate.storageKey);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(340, 680);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        final item = key(id);
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }
      Preview34IndicatorChanges? result;
      var draft = source;
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          key: const Key('manage'), child: const Text('Manage'),
          onPressed: () async {
            result = await showPreviewPanel<Preview34IndicatorChanges>(
              context, 'Manage',
              Preview34ActiveIndicators(workspace: draft,
                  height: Preview34StudyHeight.compact, pinnedActions: true),
              fitContent: true, bodyOwnsScroll: true,
            );
          },
        ))),
      ));
      await t.pumpAndSettle();
      await tap('manage');
      await tap('preview34-study-height-expanded');
      await tap('ep40-indicator-templates');
      final name = ar ? 'الاتجاه' : 'Trend';
      await t.enterText(key('template-name'), name);
      await t.pump();
      await tap('template-save');
      expect(Ep40IndicatorTemplate.decode(await read()).single.name, name);
      // pageBack() looks up the English "Back" tooltip before falling
      // through to a Cupertino button. Tap the localized Material control.
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await tap('preview34-cancel-indicator-changes');
      expect(result, isNull);

      draft = PineWorkspaceSnapshot([private, strategy]);
      for (final apply in [false, true]) {
        await tap('manage');
        await tap('ep40-indicator-templates');
        expect(find.text(name), findsOneWidget);
        await tap('template-use-0');
        expect(key('preview34-indicator-hide-${ema.id}'), findsOneWidget);
        expect(key('preview34-indicator-show-${rsi.id}'), findsOneWidget);
        await tap(apply ? 'preview34-apply-indicator-changes' :
            'preview34-cancel-indicator-changes');
        if (!apply) expect(result, isNull);
      }
      expect(result?.height, tall);
      expect(result?.workspace.scripts.first, same(private));
      expect(result?.workspace.scripts[1], same(strategy));
      expect(result?.workspace.scripts[2].toJson(), ema.toJson());
      expect(result?.workspace.scripts.last.enabled, isFalse);
      expect(draft.scripts, hasLength(2));
      await tap('manage');
      await tap('ep40-indicator-templates');
      await tap('template-delete-0');
      await tap('template-confirm-delete');
      expect(jsonDecode((await read())!)['items'], isEmpty);
      expect(t.takeException(), isNull);
    });
  }
}
