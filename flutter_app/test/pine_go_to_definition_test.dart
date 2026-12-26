import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const _header = '//@version=6\nindicator("Local function")\n';
const _definition = 'twice(x) => x * 2\n';
final _script = _header +
    _definition +
    List.generate(30, (i) => '// public fixture row $i\n').join() +
    'plotted =                               twice(close)\nplot(plotted)\n';
const _frame = Key('pine-definition-capture');
Finder key(String id) => find.byKey(ValueKey(id));

void main() {
  final env = Platform.environment;
  final folder = env['TRADELAB_PINE_DEFINITION_EVIDENCE'];
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES'
  ].every(env.containsKey);
  if (folder != null) {
    setUpAll(() async {
      for (final (name, file) in [
        ('DefLatin', 'NotoSans-Regular.ttf'),
        ('DefArabic', 'NotoSansArabic-Regular.ttf'),
        ('monospace', 'NotoSansMono-Regular.ttf'),
      ]) {
        final original = File('/usr/share/fonts/truetype/noto/$file');
        final selected = original.existsSync()
            ? original
            : File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
        final data = ByteData.sublistView(selected.readAsBytesSync());
        await (FontLoader(name)..addFont(Future.value(data))).load();
      }
    });
  }

  test(
      'only witnessed top-level earlier local functions resolve without scope guesses',
      () {
    PineOutlineEntry? resolve(String input, {String token = 'twice'}) {
      final source = PineSourceController(text: input);
      source.selection =
          TextSelection.collapsed(offset: input.lastIndexOf(token) + 1);
      try {
        return source.localFunctionAtSelection();
      } finally {
        source.dispose();
      }
    }

    final ok = resolve(_script)!;
    expect(ok.name, 'twice');
    expect(ok.line, 3);
    expect(_script.substring(ok.range.start, ok.range.end), 'twice');
    for (final rejected in [
      _header + _definition + 'plot(obj.twice(close))',
      _header + _definition + 'plot("twice(close)")',
      _header + _definition + '// twice(close)',
      _header + _definition + 'plot(\ntwice(close)\n)',
      _header + _definition + 'if true\n    twice(close)',
      _header + _definition + 'other(x) => twice(x)',
      _header + _definition + 'twice(x,y) => x+y\nplot(twice(close))',
      _header + _definition + 'plot(twice)',
      _header + 'method twice(float this) => this*2\nplot(twice(close))',
    ]) {
      expect(resolve(rejected), isNull, reason: rejected);
    }
    final forward = PineSourceController(
      text: _header + 'plot(twice(close))\n' + _definition,
    );
    forward.selection = TextSelection.collapsed(
        offset: forward.text.indexOf('twice(close)') + 1);
    expect(forward.localFunctionAtSelection(), isNull);
    forward.dispose();
  });

  test('newly supported average and ranks are offered as source completions', () {
    for (final (prefix, completion) in [
      ('math.av', 'math.avg'),
      ('ta.rc', 'ta.rci'),
      ('ta.percentr', 'ta.percentrank'),
    ]) {
      final code = 'value = $prefix';
      final c = PineSourceController(text: code);
      c.selection = TextSelection.collapsed(offset: code.length);
      expect(c.suggestions, contains(completion));
      expect(c.applySuggestion(completion), isTrue);
      expect(c.text, 'value = $completion');
      c.dispose();
    }
  });

  test('call sites are exact, bounded and exclude ambiguous source scopes', () {
    final code = _header + _definition +
        '// twice(close)\n'
        'tag = "twice(close)"\n'
        'first = twice(close)\n'
        'member = obj.twice(close)\n'
        'twiceMore = 1\n'
        'second = twice(open) + twice(low)\n'
        'if true\n'
        '    local = twice(close)\n'
        'helper(z) => twice(z)\n'
        'multi = plot(\n'
        'twice(close)\n'
        ')\n';
    final controller = PineSourceController(text: code);
    addTearDown(controller.dispose);
    final definition = code.indexOf('twice');
    controller.selection = TextSelection.collapsed(offset: definition + 1);
    final def = controller.localFunctionForCallSites()!;
    final list = controller.localCallSites(def);
    expect(list.truncated, isFalse);
    expect(list.sites.map((x) => x.line), [6, 9, 9]);
    expect(
      list.sites.map((x) => x.range.start),
      [code.indexOf('twice(close)', code.indexOf('first = ')),
        code.indexOf('twice(open)'), code.indexOf('twice(low)')],
    );
    controller.selection = TextSelection.collapsed(
        offset: code.indexOf('twice(low)') + 1);
    expect(controller.localFunctionForCallSites(), def);
    controller.text = _header + _definition + 'twice(x,y) => x+y\n' +
        'late = twice(close)\n';
    controller.selection = TextSelection.collapsed(offset: definition + 1);
    expect(controller.localFunctionForCallSites(), isNull);
    controller.text = _header + _definition +
        List.generate(30, (i) => 'line$i = twice(close)\n').join();
    controller.selection = TextSelection.collapsed(offset: definition + 1);
    final capped = controller.localCallSites(controller.localFunctionForCallSites()!);
    expect(capped.sites.length, 24);
    expect(capped.truncated, isTrue);
  });

  test('the worker executes the same documented local function source',
      () async {
    final service = await PineRuntimeService.start(
      directJsonWire: true,
      bridgePath: env['TRADELAB_PINE_BRIDGE']!,
      pythonHome: env['TRADELAB_PY_HOME']!,
      modulesPath: env['TRADELAB_PINE_MODULES']!,
    );
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final source = PineWorkspaceScript(
        id: 'definition-fixture',
        title: 'Definition fixture',
        kind: PineLaneKind.indicator,
        source: _script);
    final lanes = await manager.evaluate(
      workspace: PineWorkspaceSnapshot([source]),
      symbol: 'TEST:PAIR',
      timeframe: '1',
      candles: [
        for (var i = 0; i < 4; i++)
          PineChartCandle(
              TradeCandle(9 + i.toDouble(), 13 + i.toDouble(), 8 + i.toDouble(),
                  10 + i.toDouble(),
                  sourceVolume: 1),
              1700000000000 + i * 60000,
              1700000000000 + (i + 1) * 60000)
      ],
      mode: PineMode.historical,
    );
    expect(lanes.single.error, isNull);
    final last = lanes.single.run!.result.events.last['tick'] as Map;
    final value = (last['plots'] as List).single[1];
    expect(double.parse(value.toString()), 26);
  }, skip: !hasNative);

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale 240dp actual editor follows definition and restores exact selection',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(240, 700);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final script = PineWorkspaceScript(
          id: 'definition-fixture',
          title: 'Definition fixture',
          kind: PineLaneKind.indicator,
          source: _script);
      await t.pumpWidget(RepaintBoundary(
          key: _frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('ar'), Locale('en')],
            theme: preview34Theme(
                locale == 'ar' ? Brightness.dark : Brightness.light,
                fontFamily: folder == null
                    ? null
                    : locale == 'ar'
                        ? 'DefArabic'
                        : 'DefLatin',
                fontFamilyFallback:
                    folder == null ? null : const ['DefLatin', 'DefArabic']),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.25)),
                child: child!),
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                          key: const ValueKey('definition-launch'),
                          onPressed: () => showPineStrategyEditor(context,
                              workspace: PineWorkspaceSnapshot([script]),
                              script: script),
                          child: const Text('Editor'),
                        ))),
          )));
      Future<void> tap(String name) async {
        final control = key(name);
        if (control.hitTestable().evaluate().isEmpty) {
          await t.ensureVisible(control);
          await t.pumpAndSettle();
        }
        expect(control.hitTestable(), findsOneWidget, reason: name);
        await t.tap(control);
        await t.pumpAndSettle();
      }

      await tap('definition-launch');
      final editor = t.widget<TextField>(key('pine-code-field'));
      final source = editor.controller! as PineSourceController;
      final sourceVertical = editor.scrollController!;
      final sourceHorizontal = t
          .widget<SingleChildScrollView>(key('pine-code-horizontal'))
          .controller!;
      final call = _script.lastIndexOf('twice');
      final original = TextSelection(
          baseOffset: call + 5,
          extentOffset: call,
          affinity: TextAffinity.upstream,
          isDirectional: true);
      final definition = _script.indexOf('twice');
      await t.tapAt(t.getRect(key('pine-code-horizontal')).center);
      await t.pumpAndSettle();
      source.selection = original;
      await t.pumpAndSettle();
      sourceVertical.jumpTo(sourceVertical.position.maxScrollExtent);
      sourceHorizontal.jumpTo(sourceHorizontal.position.maxScrollExtent / 2);
      await t.pumpAndSettle();
      final y = sourceVertical.offset, x = sourceHorizontal.offset;
      expect(y, greaterThan(0));
      expect(x, greaterThan(0));
      final revision = source.sourceRevision;

      await tap('pine-line-commands');
      await tap('pine-go-to-definition');
      expect(source.selection.start, definition);
      expect(source.selection.textInside(source.text), 'twice');
      expect(sourceVertical.offset, lessThan(y));
      expect(source.text, _script);
      expect(source.sourceRevision, revision);
      if (folder != null) {
        await t.runAsync(() async {
          final picture = await t
              .renderObject<RenderRepaintBoundary>(find.byKey(_frame))
              .toImage();
          try {
            final png =
                (await picture.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/TradeLab-Pine-Definition-$locale-Linux.png')
                .writeAsBytesSync(png.buffer
                    .asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            picture.dispose();
          }
        });
      }
      await tap('pine-line-commands');
      await tap('pine-return-to-call');
      expect(source.selection, original);
      expect(sourceVertical.offset, closeTo(y, 1));
      expect(sourceHorizontal.offset, closeTo(x, 1));

      await t.sendKeyEvent(LogicalKeyboardKey.f12);
      await t.pumpAndSettle();
      expect(source.selection.start, definition);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.f12);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(source.selection, original);

      final atDefinition = TextSelection.collapsed(offset: definition + 1);
      source.selection = atDefinition;
      await t.pumpAndSettle();
      await tap('pine-line-commands');
      await tap('pine-local-call-sites');
      await tap('pine-call-site-$call');
      expect(source.selection.start, call);
      expect(source.selection.textInside(source.text), 'twice');
      expect(source.sourceRevision, revision);
      await tap('pine-line-commands');
      await tap('pine-return-to-call');
      expect(source.selection, atDefinition);
      await tap('pine-line-commands');
      await tap('pine-local-call-sites');
      source.text = '$_script// temporary edit';
      source.text = _script;
      source.selection = atDefinition;
      await t.pumpAndSettle();
      await tap('pine-call-site-$call');
      expect(source.selection, atDefinition, reason: 'Old picker must not navigate after source revision changed');
      source.selection = original;
      await t.pumpAndSettle();

      await t.sendKeyEvent(LogicalKeyboardKey.f12);
      await t.pumpAndSettle();
      expect(source.selection.start, definition);
      source.text = '$_script// an edit';
      source.text = _script;
      source.selection = TextSelection.collapsed(offset: definition);
      await t.pumpAndSettle();
      expect(source.sourceRevision, greaterThan(revision));
      await tap('pine-line-commands');
      expect(key('pine-return-to-call'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
