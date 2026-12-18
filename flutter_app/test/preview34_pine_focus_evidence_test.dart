import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

Future<void> _capture(WidgetTester tester, String file) async {
  final output = Platform.environment['TRADELAB_STAGE47_EDITOR_RENDER'];
  if (output == null) return;
  final render = tester.renderObject<RenderRepaintBoundary>(keyed('evidence'));
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(output).createSync(recursive: true);
  File('$output/$file.png').writeAsBytesSync(bytes!);
}

void main() {
  final baseline =
      Platform.environment['TRADELAB_STAGE47_EXPECT_BASELINE'] == '1';
  final font = Platform.environment['TRADELAB_STAGE47_EDITOR_FONT'];
  if (font != null) {
    setUpAll(() async {
      // The editor uses an explicit monospace family for code and gutter
      // text; bind both evidence families to the verified font so headless
      // recording does not substitute Flutter's box-only test font.
      final bytes = ByteData.sublistView(File(font).readAsBytesSync());
      for (final family in ['Stage47Evidence', 'monospace']) {
        final loader = FontLoader(family)..addFont(Future.value(bytes));
        await loader.load();
      }
    });
  }
  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
        'Pine editor preserves draft while using compact keyboard chrome (${locale.languageCode})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 440);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final inset = ValueNotifier<double>(0);
      addTearDown(inset.dispose);
      final workspace = PineWorkspaceSnapshot([]);
      PineWorkspaceScript? saved;
      final code = keyed('pine-code-field');
      final name = keyed('pine-editor-title');
      final run = keyed('pine-editor-run');
      final save = keyed('pine-editor-apply');
      final more = keyed('pine-editor-more');
      final short = locale.languageCode;
      const source = '//@version=6\nindicator("Draft")\nplot(close)\n';
      EditableTextState editable(Finder parent) =>
          tester.state<EditableTextState>(
              find.descendant(of: parent, matching: find.byType(EditableText)));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('evidence'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          theme: ThemeData(fontFamily: font == null ? null : 'Stage47Evidence'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: inset,
            builder: (context, height, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                viewInsets: EdgeInsets.only(bottom: height),
                textScaler: const TextScaler.linear(1.25),
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                        onPressed: () async {
                          saved = await showPineStrategyEditor(context,
                              workspace: workspace);
                        },
                        child: const Text('Open'),
                      ))),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final status = keyed('pine-editor-draft-status');
      if (!baseline) {
        expect(tester.widget<Text>(status).data,
            short == 'ar' ? 'مسودة جديدة' : 'New draft');
        await tester.enterText(code, source);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(status).data,
            short == 'ar' ? 'تعديلات غير محفوظة' : 'Unsaved changes');
        await tester.enterText(code, '');
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(status).data,
            short == 'ar' ? 'مسودة جديدة' : 'New draft');
      }
      await tester.enterText(name, 'Review');
      await tester.enterText(code, source);
      await tester.pumpAndSettle();
      if (!baseline) {
        expect(tester.widget<Text>(status).data,
            short == 'ar' ? 'تعديلات غير محفوظة' : 'Unsaved changes');
        await _capture(tester, 'editor-$short-workbench');
      }
      final live = editable(code);
      inset.value = 160;
      await tester.pumpAndSettle();
      final box = tester.getRect(code);
      debugPrint(
          'stage47 $short: source height ${box.height} dp; top ${box.top}');
      await _capture(tester, 'editor-$short-ime');
      expect(editable(code).widget.controller.text, source);
      expect(editable(code), same(live));
      expect(tester.getRect(save).bottom, lessThan(280));
      expect(run, findsOneWidget);

      if (baseline) {
        expect(name, findsOneWidget);
        expect(more, findsNothing);
        expect(box.height, lessThan(115));
      } else {
        expect(name, findsNothing);
        expect(more, findsOneWidget);
        expect(box.height, greaterThan(150));
        expect(tester.getRect(run).bottom, lessThan(85));
        expect(
            find.byTooltip(short == 'ar' ? 'بحث واستبدال' : 'Find and replace'),
            findsOneWidget);
        await tester.tap(more);
        await tester.pumpAndSettle();
        await tester.tap(keyed('pine-editor-tool-name'));
        await tester.pumpAndSettle();
        expect(editable(name).widget.focusNode.hasFocus, isTrue);
        await tester.enterText(name, 'Updated');
        await tester.tap(code);
        await tester.pumpAndSettle();
        expect(name, findsNothing);
        expect(editable(code), same(live));
        expect(editable(code).widget.controller.text, source);
      }
      await tester.tap(short == 'ar' ? run : save);
      await tester.pumpAndSettle();
      expect(saved?.title, baseline ? 'Review' : 'Updated');
      expect(saved?.source, source);
      expect(saved?.enabled, short == 'ar');
      expect(workspace.scripts, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
