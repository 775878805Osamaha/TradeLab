import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_active_indicators.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_controls.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

PineWorkspaceScript script(String id,
        {bool enabled = true, bool strategy = false}) =>
    PineWorkspaceScript(
      id: id,
      title: id.toUpperCase(),
      kind: strategy ? PineLaneKind.strategy : PineLaneKind.indicator,
      source: 'local source for $id',
      enabled: enabled,
      inputs: const {'Length': 12},
    );

final class SlowFavoritesStorage extends FlutterSecureStorage {
  final initial = Completer<String?>();
  final writes = <String?>[];

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) =>
      initial.future;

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
    writes.add(value);
  }
}

void main() {
  test('hidden EMA keeps edited price and period through a fresh workspace store', () async {
    final folder = await Directory.systemTemp.createTemp('study-restore-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/studies.json');
    final ema = preview34Indicators.firstWhere((item) => item.workspaceId == 'preview_builtin_ema');
    final hidden = PineWorkspaceScript(id: ema.workspaceId, title: 'Pinned EMA',
      kind: PineLaneKind.indicator, enabled: false, source: ema.source!, inputs: const {'Length': 9});
    final original = PineWorkspaceSnapshot([hidden, script('neighbor')]);
    await PineWorkspaceStore(file).save(original);
    final restored = await PineWorkspaceStore(file).load();
    final price = StudyPrice.values.firstWhere((p) => p.name.toLowerCase() == 'hl2');
    final edited = ema.bind({'Length': 31}, existing: restored.scripts.first, price: price);
    await PineWorkspaceStore(file).save(restored.upsert(edited));
    final saved = await PineWorkspaceStore(file).load();
    final indicator = saved.scripts.singleWhere((s) => s.id == ema.workspaceId);
    expect(ema.priceOf(indicator.source), price);
    expect(indicator.inputs, {'Length': 31});
    expect(indicator.enabled, isFalse);
    expect(indicator.title, 'Pinned EMA');
    expect(saved.enabled.single.id, 'neighbor');
    expect(original.scripts.first.inputs, {'Length': 9});
  });

  test('indicator swaps only occupy indicator slots and preserve source', () {
    final a = script('ema');
    final b = script('rsi');
    final strategy = script('backtest', strategy: true);
    final initial = PineWorkspaceSnapshot([a, strategy, b]);
    final ordered = changePreview34Indicator(
        initial, b.id, Preview34IndicatorAction.earlier);
    expect(ordered.scripts, [b, strategy, a]);
    expect(
        changePreview34Indicator(
            initial, strategy.id, Preview34IndicatorAction.delete),
        same(initial));
    final hidden =
        changePreview34Indicator(ordered, b.id, Preview34IndicatorAction.hide);
    expect(hidden.enabled, [strategy, a]);
    expect(hidden.scripts.first.source, b.source);
    expect(hidden.scripts.first.inputs, b.inputs);
    expect(initial.scripts, [a, strategy, b]);
  });

  test('indicator manager cannot exceed cap; viewport does not enlarge replay',
      () {
    final initial = PineWorkspaceSnapshot([
      for (var i = 0; i < PineWorkspaceSnapshot.maxEnabled; i++)
        script('active_$i'),
      script('hidden', enabled: false),
    ]);
    expect(
        () => changePreview34Indicator(
            initial, 'hidden', Preview34IndicatorAction.show),
        throwsArgumentError);
    double? h(double pixels, {bool replay = false}) =>
        preview34StudyHeightFor(pixels,
            replay: replay, setting: Preview34StudyHeight.expanded);
    expect(h(double.infinity), isNull);
    expect(h(219), isNull);
    expect(h(220), 92);
    expect(h(400), 174);
    expect(h(400, replay: true), 57);
  });

  testWidgets('indicator sheet stages edits until Apply; Cancel discards',
      (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final initial = PineWorkspaceSnapshot([script('ema'), script('rsi')]);
    Preview34IndicatorChanges? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => PreviewAction(
        key: const Key('open-manager'),
        label: 'Open manager',
        showLabel: true,
        onPressed: () async {
          result = await showPreviewPanel<Preview34IndicatorChanges>(
              context,
              'Manager',
              Preview34ActiveIndicators(
                workspace: initial,
                height: Preview34StudyHeight.compact,
              ));
        },
      ),
    ))));
    final open = keyed('open-manager');
    final apply = keyed('preview34-apply-indicator-changes');
    final cancel = keyed('preview34-cancel-indicator-changes');
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.ensureVisible(keyed('preview34-indicator-delete-ema'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-indicator-delete-ema'));
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(initial.enabled.map((item) => item.id), ['ema', 'rsi']);
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.ensureVisible(keyed('preview34-indicator-earlier-rsi'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-indicator-earlier-rsi'));
    await tester.pump();
    await tester.ensureVisible(keyed('preview34-indicator-hide-ema'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-indicator-hide-ema'));
    await tester.pump();
    await tester.ensureVisible(keyed('preview34-study-height-expanded'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-study-height-expanded'));
    await tester.ensureVisible(apply);
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(result?.height, Preview34StudyHeight.expanded);
    expect(result?.workspace.scripts.map((item) => item.id), ['rsi', 'ema']);
    expect(result?.workspace.enabled.single.id, 'rsi');
    expect(tester.takeException(), isNull);
  });

  testWidgets('active settings stage owned inputs without enabling a hidden study',
      (tester) async {
    tester.view.physicalSize = const Size(240, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ema = preview34Indicators.first;
    final enabled = ema.bind({'Length': 20});
    final initial = changePreview34Indicator(PineWorkspaceSnapshot([
      enabled,
      script('custom'),
    ]), enabled.id, Preview34IndicatorAction.hide);
    Preview34IndicatorChanges? outcome;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        key: const Key('open-active-settings'),
        onPressed: () async {
          outcome = await showPreviewPanel<Preview34IndicatorChanges>(
            context, 'Manager', Preview34ActiveIndicators(
              workspace: initial, height: Preview34StudyHeight.balanced,
            ),
          );
        },
        child: const Text('Open'),
      ),
    ))));
    Future<void> tap(String key) async {
      final findKey = keyed(key);
      await tester.ensureVisible(findKey);
      await tester.pumpAndSettle();
      await tester.tap(findKey);
      await tester.pumpAndSettle();
    }
    for (final commit in [false, true]) {
      await tap('open-active-settings');
      expect(keyed('preview34-indicator-settings-custom'), findsNothing);
      await tap('preview34-indicator-settings-${enabled.id}');
      final input = keyed('preview34-indicator-input-Length');
      await tester.enterText(input, '٢٥١');
      await tap('preview34-indicator-add');
      expect(find.text('Out of range'), findsOneWidget);
      await tester.enterText(input, '١٣');
      if (commit) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      } else {
        await tap('preview34-indicator-add');
      }
      expect(find.text('Hidden · Length: 13'), findsOneWidget);
      expect(initial.scripts.first.inputs['Length'], 20);
      await tap(commit
          ? 'preview34-apply-indicator-changes'
          : 'preview34-cancel-indicator-changes');
      if (!commit) expect(outcome, isNull);
    }
    expect(outcome?.workspace.scripts.first.inputs['Length'], 13);
    expect(outcome?.workspace.scripts.first.enabled, false);
    expect(outcome?.workspace.scripts.first.source, enabled.source);
    expect(outcome?.workspace.scripts.last.id, 'custom');
    expect(tester.takeException(), isNull);
  });

  test('managed projections preserve bindings and reject source edits', () {
    final empty = PineWorkspaceSnapshot([]);
    final items = preview34Indicators.where((item)=>item.priceSelectable);
    expect(items.map((item) => item.id), unorderedEquals([
      'ema','sma','wma','hma','bb','rsi','macd','stoch-rsi','kc','kcw',
      'roc','dema','tema','kama','bbw','stdev','dev','linreg','mom',
    ]));
    for(final item in items) {
      final inputs = {for(final spec in item.inputs) spec.name:spec.initial};
      final sources = <String>{};
      for(final price in StudyPrice.values) {
        final script = item.bind(inputs,price:price);
        final restored = PineWorkspaceScript.fromJson(script.toJson());
        expect(item.priceOf(restored.source),price);
        sources.add(restored.source);
        expect(mergePreviewIndicatorSelection(empty,empty,restored)?.source,script.source);
        final edited = PineWorkspaceScript.fromJson({...script.toJson(),'source':'${script.source}\nplot(close)'});
        expect(mergePreviewIndicatorSelection(empty,empty,edited),isNull);
      }
      expect(sources.length,6);
    }
  });

  test('public sources and input bindings cannot evade workspace limits', () {
    final ema = preview34Indicators.first;
    expect(ema.bind({'Length': 8}).inputs, {'Length': 8});
    expect(ema.bind({'Length': 8}).source, ema.bind({'Length': 20}).source);
    expect(ema.inputs.single.parse('١٢'), 12);
    expect(ema.inputs.single.parse('۱۲'), 12);
    expect(ema.inputs.single.parse('8.0'), isNull);
    expect(ema.inputs.single.parse('8e0'), isNull);
    expect(() => ema.bind({'Length': 251}), throwsArgumentError);
    expect(() => ema.bind({'Length': 8.0}), throwsArgumentError);
    for (final indicator
        in preview34Indicators.where((entry) => !entry.attachable)) {
      expect(() => indicator.bind({}), throwsArgumentError);
    }
  });

  test('legacy MACD settings migrate only the exact owned source', () {
    final macd = preview34Indicators.singleWhere((item) => item.id == 'macd');
    PineWorkspaceScript legacy({String? source, String title = 'Old name'}) =>
        PineWorkspaceScript(
          id: macd.workspaceId,
          title: title,
          kind: PineLaneKind.indicator,
          enabled: false,
          source: source ?? macd.legacySource!,
        );
    final old = legacy();
    final renamed = legacy(title: 'Latest name');
    final values = {'Fast': 8, 'Slow': 21, 'Signal': 5};
    final edited = macd.bind(values, existing: old);
    final result = mergePreviewIndicatorSelection(
      PineWorkspaceSnapshot([old]),
      PineWorkspaceSnapshot([renamed]),
      edited,
    );
    expect(result?.source, macd.source);
    expect(result?.inputs, values);
    expect(result?.title, 'Latest name');
    expect(result?.enabled, false);
    final stale = PineWorkspaceSnapshot([edited]);
    expect(
      mergePreviewIndicatorSelection(
        PineWorkspaceSnapshot([old]),
        stale,
        edited,
      ),
      isNull,
    );
    expect(
      mergePreviewIndicatorSelection(stale, PineWorkspaceSnapshot([]), edited),
      isNull,
    );
    final custom = legacy(source: '${macd.legacySource}\n// personal edit');
    expect(macd.owns(custom), false);
    expect(() => macd.bind(values, existing: custom), throwsArgumentError);
    expect(
      mergePreviewIndicatorSelection(
        stale,
        PineWorkspaceSnapshot([custom]),
        edited,
      ),
      isNull,
    );
  });

  test('stale Stochastic settings cannot overwrite newly saved parameters', () {
    final item = preview34Indicators.singleWhere(
      (entry) => entry.id == 'stochastic',
    );
    const saved = {'Length': 14, '%K smoothing': 3, '%D smoothing': 3};
    final before = item.bind(saved);
    final oldSheet = item.bind({...saved, 'Length': 12});
    final newer = item.bind({...saved, '%K smoothing': 5});
    expect(
      mergePreviewIndicatorSelection(
        PineWorkspaceSnapshot([before]),
        PineWorkspaceSnapshot([newer]),
        oldSheet,
      ),
      isNull,
    );
  });

  testWidgets('editing a hidden study preserves visibility at the active cap',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final ema = preview34Indicators.first;
    final hidden = PineWorkspaceScript(
      id: ema.workspaceId,
      title: 'Saved custom title',
      kind: PineLaneKind.indicator,
      source: ema.source!,
      inputs: const {'Length': 8},
      enabled: false,
    );
    final workspace = PineWorkspaceSnapshot([
      hidden,
      for (var i = 0; i < PineWorkspaceSnapshot.maxEnabled; i++)
        script('active_$i', strategy: true),
    ]);
    PineWorkspaceScript? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      Scaffold(body: TextButton(
        onPressed: () async {
          result = await showPreviewPanel<PineWorkspaceScript>(
            context, 'Indicator library',
            Preview34IndicatorLibrary(workspace: workspace),
          );
        },
        child: const Text('Open library'),
      )),
    )));
    await tester.tap(find.text('Open library'));
    await tester.pumpAndSettle();
    expect(find.text('Saved · hidden on chart'), findsOneWidget);
    await tester.tap(keyed('preview34-indicator-ema'));
    await tester.pumpAndSettle();
    await tester.enterText(keyed('preview34-indicator-input-Length'), '31');
    expect(find.text('Save settings'), findsOneWidget);
    await tester.tap(keyed('preview34-indicator-add'));
    await tester.pumpAndSettle();

    expect(result?.enabled, isFalse);
    expect(result?.title, 'Saved custom title');
    expect(result?.inputs, {'Length': 31});
    expect(workspace.upsert(result!).enabled, workspace.enabled);
    expect(workspace.scripts.first.inputs, {'Length': 8});
  });

  for (final invalid in ['["rsi",123]', '["rsi","future"]', '["ema","ema"]']) {
    testWidgets('favorite edits preserve unsupported list $invalid', (tester) async {
      final storage = SlowFavoritesStorage();
      storage.initial.complete(invalid);
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: SingleChildScrollView(child: Preview34IndicatorLibrary(
          workspace: PineWorkspaceSnapshot([]), storage: storage,
        )),
      )));
      await tester.pumpAndSettle();
      tester.widget<PreviewAction>(keyed('preview34-favorite-ema')).onPressed!();
      await tester.pump();
      expect(storage.writes, isEmpty);
    });
  }

  testWidgets(
    'favorite taps cannot overwrite storage before its initial read',
    (tester) async {
      final storage = SlowFavoritesStorage();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Preview34IndicatorLibrary(
                workspace: PineWorkspaceSnapshot([]),
                storage: storage,
              ),
            ),
          ),
        ),
      );
      PreviewAction button(String id) =>
          tester.widget<PreviewAction>(keyed('preview34-favorite-$id'));
      expect(button('ema').onPressed, isNull);
      await tester.tap(keyed('preview34-favorite-ema'));
      expect(storage.writes, isEmpty);
      storage.initial.complete('["rsi"]');
      await tester.pump();
      button('ema').onPressed!();
      await tester.pump();
      expect(storage.writes, ['["ema","rsi"]']);
    },
  );

  testWidgets(
    'favorite load timeout allows local edits without overwriting disk',
    (tester) async {
      final storage = SlowFavoritesStorage();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Preview34IndicatorLibrary(
                workspace: PineWorkspaceSnapshot([]),
                storage: storage,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      PreviewAction button() =>
          tester.widget<PreviewAction>(keyed('preview34-favorite-ema'));
      button().onPressed!();
      await tester.pump();
      expect(button().selected, isTrue);
      storage.initial.complete('["rsi"]');
      await tester.pump();
      expect(storage.writes, isEmpty);
      expect(button().selected, isTrue);
    },
  );

  for (final (lang, width) in [('ar', 240.0), ('en', 320.0)]) {
    testWidgets('$lang library scope and close remain reachable over keyboard',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        Preview34IndicatorLibrary.favoritesKey: '["ema"]',
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      var outcomes = 0;
      PineWorkspaceScript? result;
      final workspace = PineWorkspaceSnapshot([]);
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(lang == 'ar' ? Brightness.dark : Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.25),
          ),
          child: child!,
        ),
        home: Builder(builder: (context) => Scaffold(body: TextButton(
          onPressed: () async {
            result = await showPreviewIndicatorLibrary(context, workspace);
            outcomes++;
          },
          child: const Text('Open test library'),
        ))),
      ));
      await tester.tap(find.text('Open test library'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: keyed('preview34-indicator-search'),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'EMA');
      await tester.pumpAndSettle();
      final editing = tester.widget<TextField>(field).controller;
      final focus = tester.widget<TextField>(field).focusNode!;
      final keyboard = FakeViewPadding(bottom: 492); // 148dp result viewport.
      tester.view.viewInsets = keyboard;
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller, same(editing));
      expect(focus.hasFocus, isTrue);
      expect(editing!.text, 'EMA');
      expect(tester.widget<TextField>(field).decoration?.prefixIcon, isNull);
      expect(tester.getRect(field).width, greaterThanOrEqualTo(136));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller, same(editing));
      expect(tester.widget<TextField>(field).focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
      expect(editing.text, 'EMA');
      tester.view.viewInsets = keyboard;
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller, same(editing));
      expect(focus.hasFocus, isTrue);

      final scope = keyed('preview34-indicator-compact-scope');
      final close = keyed('preview34-indicator-compact-close');
      for (final target in [scope, close]) {
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(target).width, greaterThanOrEqualTo(44));
        expect(tester.getRect(target).bottom, lessThanOrEqualTo(148));
      }

      Future<void> choose(String option) async {
        final action = keyed('preview34-indicator-scope-$option');
        await tester.ensureVisible(action);
        expect(action.hitTestable(), findsOneWidget);
        await tester.tap(action);
        await tester.pumpAndSettle();
      }
      Future<void> openScopeFromKeyboard() async {
        await tester.tap(scope);
        tester.view.resetViewInsets(); // OS hides the keyboard after unfocus.
        await tester.pumpAndSettle();
      }
      void shortAgain() => tester.view.viewInsets = keyboard;

      await openScopeFromKeyboard();
      expect(focus.hasFocus, isFalse);
      await choose('momentum');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(); // Cancel: stage does not change query/scope.
      expect(editing.text, 'EMA');
      expect(keyed('preview34-indicator-ema'), findsOneWidget);
      shortAgain();
      await tester.pumpAndSettle();
      await openScopeFromKeyboard();
      await choose('momentum');
      await choose('apply');
      expect(keyed('preview34-indicator-ema'), findsNothing);
      expect(editing.text, 'EMA');
      shortAgain();
      await tester.pumpAndSettle();
      expect(tester.widget<PreviewAction>(scope).selected, isTrue);
      await openScopeFromKeyboard();
      await choose('reset');
      await choose('favorites');
      await choose('apply');
      expect(keyed('preview34-indicator-ema'), findsOneWidget);
      expect(editing.text, 'EMA');
      shortAgain();
      await tester.pumpAndSettle();
      expect(close.hitTestable(), findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(outcomes, 1);
      expect(result, isNull);
      expect(workspace.scripts, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('MACD keyboard stays on invalid input then advances in order',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(
        child: Preview34IndicatorLibrary(workspace: PineWorkspaceSnapshot([])),
      )),
    ));
    await tester.enterText(find.byType(TextField), 'MACD');
    await tester.pumpAndSettle();
    final macd = keyed('preview34-indicator-macd');
    await tester.ensureVisible(macd);
    await tester.pumpAndSettle();
    await tester.tap(macd);
    await tester.pumpAndSettle();
    final fast = keyed('preview34-indicator-input-Fast');
    final slow = keyed('preview34-indicator-input-Slow');
    await tester.enterText(fast, '٠');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fast).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(fast).decoration!.errorText, isNotNull);
    await tester.enterText(fast, '١٢');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(slow).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(fast).decoration!.errorText, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search, favorite filter, and validated chart settings',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: SingleChildScrollView(
          child:
              Preview34IndicatorLibrary(workspace: PineWorkspaceSnapshot([]))),
    )));
    await tester.enterText(find.byType(TextField), 'EMA');
    await tester.pump();
    expect(keyed('preview34-indicator-rsi'), findsNothing);
    await tester.tap(keyed('preview34-favorite-ema'));
    await tester.pump();
    await tester.tap(keyed('preview34-indicator-favorites'));
    await tester.pump();
    expect(keyed('preview34-indicator-ema'), findsOneWidget);
    await tester.tap(keyed('preview34-indicator-ema'));
    await tester.pumpAndSettle();
    final length = keyed('preview34-indicator-input-Length');
    final source = keyed('indicator-price-source');
    await tester.tap(source);
    await tester.pumpAndSettle();
    await tester.tap(find.text('HL2'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: source, matching: find.text('HL2')), findsOneWidget);
    final formula = tester.widget<Text>(keyed('indicator-source-formula'));
    expect(formula.data, 'HL2 = (H + L) / 2');
    expect(formula.textDirection, TextDirection.ltr);
    await tester.ensureVisible(keyed('preview34-indicator-reset'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-indicator-reset'));
    await tester.pumpAndSettle();
    expect(keyed('indicator-source-formula'), findsNothing);
    expect(find.descendant(of: source, matching: find.text('CLOSE')), findsOneWidget);
    await tester.enterText(length, '0');
    await tester.tap(keyed('preview34-indicator-add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a value within the shown range.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
