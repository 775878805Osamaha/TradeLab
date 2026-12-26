import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';

void main() {
  test('moves reversed emoji selection through mixed line endings and EOF', () {
    const source = '//@version=6\r\nhead\r\na = "😀"\nb = 2\r\nlast';
    final code = PineSourceController(text: source);
    addTearDown(code.dispose);
    final start = source.indexOf('a =');
    final end = source.indexOf('last');
    code.selection = TextSelection(
      baseOffset: end,
      extentOffset: start,
      isDirectional: true,
    );

    expect(code.moveSelectedLines(up: false), isTrue);
    expect(code.text, '//@version=6\r\nhead\r\nlast\r\na = "😀"\nb = 2');
    expect(code.selection.baseOffset, code.text.length);
    expect(code.selection.extentOffset, code.text.indexOf('a ='));
    expect(code.selection.isDirectional, isTrue);
    expect(code.moveSelectedLines(up: true), isTrue);
    expect(code.text, source);
    expect(code.selection.textInside(code.text), 'a = "😀"\nb = 2');
  });

  test('refuses protected directives, regions, literals and active composition',
      () {
    const source = '//@version=6\nplain\n//#region group\n'
        's = """text\n sentinel\n"""\nlater';
    final code = PineSourceController(text: source);
    addTearDown(code.dispose);
    for (final (String word, bool up) in [
      ('plain', true),
      ('plain', false),
      ('sentinel', false),
      ('later', true),
      ('later', false),
      ('//@version', true),
    ]) {
      code.selection = TextSelection.collapsed(offset: source.indexOf(word));
      final before = code.value;
      expect(code.moveSelectedLines(up: up), isFalse);
      expect(code.value, before);
    }
    const editable = 'one\ntwo\nthree';
    code.value = const TextEditingValue(
      text: editable,
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 4, end: 7),
    );
    expect(code.moveSelectedLines(up: false), isFalse);
    expect(code.text, editable);
  });

  final evidenceDir = Platform.environment['TRADELAB_MOVE_LINES_EVIDENCE'];

  for (final language in ['ar', 'en']) {
    testWidgets('$language move via menu, keyboard and isolated history',
        (tester) async {
      const original =
          '//@version=6\nindicator("Study")\nplot(close)\nplot(open)';
      final code = PineSourceController(text: original);
      addTearDown(code.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (evidenceDir != null) {
        for (final (family, path) in [
          (
            'MoveLinesLatin',
            Platform.environment['TRADELAB_MOVE_LINES_LATIN_FONT']!
          ),
          (
            'MoveLinesArabic',
            Platform.environment['TRADELAB_MOVE_LINES_ARABIC_FONT']!
          ),
          (
            'monospace',
            Platform.environment['TRADELAB_MOVE_LINES_LATIN_FONT']!
          ),
          (
            'MaterialIcons',
            Platform.environment['TRADELAB_MOVE_LINES_ICON_FONT']!
          ),
        ]) {
          final raw = File(path).readAsBytesSync();
          await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }
      const frame = ValueKey('pine-move-lines-evidence-frame');
      await tester.pumpWidget(RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: evidenceDir == null
                ? null
                : ThemeData(
                    fontFamily:
                        language == 'ar' ? 'MoveLinesArabic' : 'MoveLinesLatin',
                    fontFamilyFallback: const [
                      'MoveLinesLatin',
                      'MoveLinesArabic'
                    ],
                  ),
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body:
                  PineCodeEditor(controller: code, localizePreviewTools: true),
            ),
          )));
      Future<void> capture(String step) async {
        if (evidenceDir == null) return;
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$evidenceDir/$language-$step.png').writeAsBytesSync(
              bytes.buffer
                  .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      Finder tagged(String id) => find.byKey(ValueKey(id));
      await tester.tap(tagged('pine-code-field'));
      await tester.pump();
      code.selection = TextSelection.collapsed(
        offset: code.text.indexOf('close'),
      );
      await tester.pumpAndSettle();
      await tester.tap(tagged('pine-line-commands'));
      await tester.pumpAndSettle();
      expect(
        find.text(language == 'ar'
            ? 'انقل الأسطر لأسفل'
            : 'Move selected lines down'),
        findsOneWidget,
      );
      await tester.ensureVisible(tagged('pine-edit-move-down'));
      await tester.pumpAndSettle();
      await capture('move-lines-menu');
      await tester.tap(tagged('pine-edit-move-down'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      expect(code.text, endsWith('plot(open)\nplot(close)'));
      expect(code.selection.baseOffset, code.text.indexOf('close'));
      await capture('source-after-move');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump(const Duration(milliseconds: 600));
      expect(code.text, original);

      await tester.tap(find.byTooltip(language == 'ar' ? 'تراجع' : 'Undo'));
      await tester.pumpAndSettle();
      expect(code.text, endsWith('plot(open)\nplot(close)'));
      await tester.tap(find.byTooltip(language == 'ar' ? 'إعادة' : 'Redo'));
      await tester.pumpAndSettle();
      expect(code.text, original);
      expect(tester.takeException(), isNull);
    });
  }
}
