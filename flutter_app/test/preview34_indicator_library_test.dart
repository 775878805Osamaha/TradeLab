import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
    await tester.tap(keyed('preview34-indicator-delete-ema'));
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(initial.enabled.map((item) => item.id), ['ema', 'rsi']);
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.tap(keyed('preview34-indicator-earlier-rsi'));
    await tester.pump();
    await tester.tap(keyed('preview34-indicator-hide-ema'));
    await tester.pump();
    await tester.tap(keyed('preview34-study-height-expanded'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(result?.height, Preview34StudyHeight.expanded);
    expect(result?.workspace.scripts.map((item) => item.id), ['rsi', 'ema']);
    expect(result?.workspace.enabled.single.id, 'rsi');
    expect(tester.takeException(), isNull);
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
    await tester.enterText(length, '0');
    await tester.tap(keyed('preview34-indicator-add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a value within the shown range.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
