import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

TextEditingValue value(String text, int caret) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret),
);

void main() {
  test('accepts bounded completions for qualified volume and smoothing builtins', () {
    for (final (prefix, expected) in [
      ('ta.ob', 'ta.obv'),
      ('ta.pv', 'ta.pvt'),
      ('ta.al', 'ta.alma'),
      ('ta.sw', 'ta.swma'),
      ('ta.hm', 'ta.hma'),
      ('ta.ts', 'ta.tsi'),
      ('ta.cm', 'ta.cmo'),
    ]) {
      final source = PineSourceController(text: 'plot($prefix)');
      try {
        source.selection = TextSelection.collapsed(offset: 5 + prefix.length);
        expect(source.suggestions, contains(expected));
        expect(source.applySuggestion(expected), isTrue);
        expect(source.text, 'plot($expected)');
        expect(source.selection.extentOffset, 5 + expected.length);
      } finally {
        source.dispose();
      }
    }
  });

  test('line comments preserve original Unicode selection, CRLF and protected Pine directives', () {
    const original='//@version=6\r\n    a="😀"\r\n    b=1\r\nplot(b)';
    final c=PineSourceController(text:original);
    addTearDown(c.dispose);
    c.selection=TextSelection(baseOffset:original.indexOf('plot'),extentOffset:0,isDirectional:true);
    expect(c.toggleLineComments(),isTrue);
    expect(c.text,'//@version=6\r\n    // a="😀"\r\n    // b=1\r\nplot(b)');
    expect(c.selection.baseOffset,c.text.indexOf('plot'));
    expect(c.selection.extentOffset,0);
    expect(c.selection.isDirectional,isTrue);
    expect(c.toggleLineComments(),isTrue);
    expect(c.text,original);
    expect(c.selection.baseOffset,original.indexOf('plot'));
    c.selection=const TextSelection.collapsed(offset:0);
    expect(c.toggleLineComments(),isFalse);
    expect(c.duplicateSelectedLines(),isFalse);
    c.value=c.value.copyWith(selection:TextSelection.collapsed(offset:original.indexOf('b=1')),
      composing:TextRange(start:original.indexOf('b=1'),end:original.indexOf('b=1')+1));
    expect(c.toggleLineComments(),isFalse);
    expect(c.duplicateSelectedLines(),isFalse);
    expect(c.text,original);
  });

  test('duplicates complete lines without corrupting the last line or source length cap', () {
    const original='//@version=6\r\nplot(close)\r\nplot(open)';
    final c=PineSourceController(text:original);
    addTearDown(c.dispose);
    c.selection=TextSelection.collapsed(offset:original.length);
    expect(c.duplicateSelectedLines(),true);
    expect(c.text,'$original\r\nplot(open)');
    expect(c.selection.extentOffset,c.text.length);
    c.value=value('a'*PineSourceController.maxSourceLength,0);
    expect(c.duplicateSelectedLines(),false);
    expect(c.toggleLineComments(),false);
  });

  testWidgets('line commands and Ctrl shortcuts edit the Pine source with an isolated undo history',(tester) async {
    final source=PineSourceController(text:'//@version=6\nindicator("Public fixture")\nplot(close)\nplot(open)');
    addTearDown(source.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(360,620);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final evidence=Platform.environment['TRADELAB_EDITOR_LINES_EVIDENCE'];
    if(evidence!=null){
      for (final (name,file) in const [('EditorLinesEvidence','DejaVuSans.ttf'),('monospace','DejaVuSansMono.ttf')]) {
        final font=FontLoader(name)..addFont(Future.value(ByteData.sublistView(
          File('/usr/share/fonts/truetype/dejavu/$file').readAsBytesSync())));
        await font.load();
      }
    }
    const frame=ValueKey('pine-line-menu-evidence');
    await tester.pumpWidget(RepaintBoundary(key:frame,child:MaterialApp(
      debugShowCheckedModeBanner:false,
      theme: evidence==null ? null : ThemeData(fontFamily:'EditorLinesEvidence'),
      supportedLocales:const [Locale('en'),Locale('ar')],
      localizationsDelegates:GlobalMaterialLocalizations.delegates,
      home:Scaffold(body:PineCodeEditor(controller:source,localizePreviewTools:true)),
    )));
    final field=find.byKey(const ValueKey('pine-code-field'));
    await tester.tap(field);
    await tester.pump();
    source.selection=TextSelection.collapsed(offset:source.text.indexOf('plot(close)')+5);
    await tester.pumpAndSettle();
    final menu=find.byKey(const ValueKey('pine-line-commands'));
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    if(evidence!=null){
      final boundary=tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final bytes=await tester.runAsync(() async{
        final pic=await boundary.toImage(pixelRatio:1);
        try{return await pic.toByteData(format:ui.ImageByteFormat.png);}finally{pic.dispose();}
      });
      File(evidence).writeAsBytesSync(bytes!.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes));
    }
    await tester.tap(find.byKey(const ValueKey('pine-edit-comment')));
    await tester.pump(const Duration(milliseconds:600));
    expect(source.text,contains('// plot(close)'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds:600));
    expect(source.text,contains('\nplot(close)'));
    expect(source.text,isNot(contains('// plot(close)')));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds:600));
    expect(source.text,contains('plot(close)\nplot(close)'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(RegExp(r'plot\(close\)').allMatches(source.text).length,1);
    source.selection=TextSelection(baseOffset:source.text.indexOf('plot(close)'),
      extentOffset:source.text.length);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final indent=find.byKey(const Key('pine-edit-indent'));
    await tester.ensureVisible(indent);
    await tester.tap(indent);
    await tester.pumpAndSettle();
    expect(source.text,endsWith('    plot(close)\n    plot(open)'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(source.text,endsWith('\nplot(close)\nplot(open)'));
    expect(tester.takeException(),isNull);
  });

  testWidgets('240dp toolbar keeps full targets and exposes matching bracket in its menu',(tester) async {
    final source = PineSourceController(text:'plot(close)');
    addTearDown(source.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(240,560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home:Scaffold(
      body:PineCodeEditor(controller:source,localizePreviewTools:true),
    )));
    source.selection=const TextSelection.collapsed(offset:4);
    await tester.pumpAndSettle();
    final menu=find.byKey(const ValueKey('pine-line-commands'));
    expect(tester.getSize(menu).width,greaterThanOrEqualTo(44));
    expect(find.byKey(const ValueKey('pine-matching-bracket')),findsNothing);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final matching=find.byKey(const ValueKey('pine-edit-bracket-menu'));
    expect(matching.hitTestable(),findsOneWidget);
    await tester.tap(matching);
    await tester.pumpAndSettle();
    expect(source.selection.start,10);
    expect(source.selection.end,11);
    expect(tester.takeException(),isNull);
  });

  test('requested indentation is reversible and preserves CRLF, UTF-16, directives and literal bytes', () {
    const source = '//@version=6\r\n//#region Notes\r\n'
        'string note = """\r\n    literal 😀\r\n"""\r\n'
        'if close > open\r\n\tplot(close)\r\n'
        '//#endregion\r\nplot(open)';
    final editor = PineSourceController(text: source);
    addTearDown(editor.dispose);
    editor.selection = TextSelection(
      baseOffset: source.indexOf('plot(open)'), extentOffset: 0, isDirectional:true);
    expect(editor.reindentSelectedLines(outdent:false), isTrue);
    expect(editor.text,source.replaceFirst('if close','    if close')
       .replaceFirst('\tplot(close)','\t\tplot(close)'));
    expect(editor.selection.isDirectional,isTrue);
    expect(editor.selection.baseOffset, editor.text.indexOf('plot(open)'));
    expect(editor.selection.extentOffset, 0);
    expect(editor.reindentSelectedLines(outdent:true), isTrue);
    expect(editor.text,source);
    final composing = source.indexOf('literal');
    editor.value = editor.value.copyWith(composing:TextRange(start:composing,end:composing+1));
    expect(editor.reindentSelectedLines(outdent:false), isFalse);
  });

  test('Enter indents complete Pine block headers without rewriting open literals or wrapped code', () {
    const format = PineTypingFormatter();
    for (final (original, expected) in [
      ('if close > open // legitimate', 'if close > open // legitimate\n    '),
      ('    else if high > low', '    else if high > low\n        '),
      ('type Zone', 'type Zone\n    '),
      ('floatSlope(a,b) =>', 'floatSlope(a,b) =>\n    '),
      ('//@version=6\r\n\twhile active', '//@version=6\r\n\twhile active\r\n\t\t'),
      ('// if high > low', '// if high > low\n'),
      ('text = "if high > low"', 'text = "if high > low"\n'),
      ('    if (high > low', '    if (high > low\n    '),
      ('    if high > low and', '    if high > low and\n    '),
      ('string text = """\n    if flag', 'string text = """\n    if flag\n'),
    ]) {
      expect(format.formatEditUpdate(value(original,original.length),
          value('$original\n',original.length+1)),
          value(expected,expected.length), reason:original);
    }
  });

  test('search is literal, case-sensitive, non-overlapping and UTF-16', () {
    expect(pineLiteralMatches('😀...x.x.X.', 'x.'), [
      const TextRange(start: 5, end: 7),
      const TextRange(start: 7, end: 9),
    ]);
    expect(pineLiteralMatches('aaaa', 'aa'), [
      const TextRange(start: 0, end: 2),
      const TextRange(start: 2, end: 4),
    ]);
    expect(pineLiteralMatches('source', ''), isEmpty);
  });

  test('Pine word boundaries and optional ASCII case preserve source indices', () {
    const input = '😀 CLOSE close[1] preclose close_2 close2 ta.close İX';
    final matches = pineLiteralMatches(
      input, 'close', matchCase: false, wholeWord: true,
    );
    expect(matches.map((m) => input.substring(m.start, m.end)),
      ['CLOSE', 'close', 'close']);
    expect(matches.first, const TextRange(start: 3, end: 8));
    expect(pineLiteralMatches('İX ıx', 'ix', matchCase: false), isEmpty);
    expect(pineLiteralMatches('x.x.x', 'x.x', wholeWord: true),
      [const TextRange(start: 0, end: 3)]);
  });

  test('typing carries indentation and pairs code brackets only', () {
    const format = PineTypingFormatter();
    expect(
      format.formatEditUpdate(value('    x', 5), value('    x\n', 6)),
      value('    x\n    ', 10),
    );
    expect(
      format.formatEditUpdate(value('plot', 4), value('plot(', 5)),
      value('plot()', 5),
    );
    expect(
      format.formatEditUpdate(value('close', 5), value('close[', 6)),
      value('close[]', 6),
    );
    expect(
      format.formatEditUpdate(value('// close', 8), value('// close[', 9)),
      value('// close[', 9),
    );
    expect(
      format.formatEditUpdate(value('"hi', 3), value('"hi(', 4)),
      value('"hi(', 4),
    );
    expect(
      format.formatEditUpdate(value('plot', 4), value('plot(abc', 8)),
      value('plot(abc', 8),
    );
    final composing = value(
      'plot(',
      5,
    ).copyWith(composing: const TextRange(start: 4, end: 5));
    expect(format.formatEditUpdate(value('plot', 4), composing), composing);
  });

  test('bracket matching ignores non-code and crosses lines in UTF-16', () {
    const source = 'plot("😀[)]",\n    close[1]) // [)]';
    final c = PineSourceController(text: source);
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 4);
    expect(c.matchingBracket()?.start, source.indexOf(') //'));
    c.selection = TextSelection.collapsed(offset: source.indexOf('[)]'));
    expect(c.matchingBracket(), isNull);
    final inner = source.indexOf('[1]');
    c.selection = TextSelection(baseOffset: inner, extentOffset: inner + 1);
    expect(c.matchingBracket(), TextRange(start: inner + 2, end: inner + 3));
    c.text = '([)]\nplot(close)';
    c.selection = const TextSelection.collapsed(offset: 0);
    expect(c.matchingBracket(), isNull);
    c.selection = const TextSelection.collapsed(offset: 9);
    expect(c.matchingBracket()?.start, c.text.length - 1);
    c.value = c.value.copyWith(composing: const TextRange(start: 8, end: 10));
    expect(c.matchingBracket(), isNull);
  });

  testWidgets('diagnostic details exposes the whole message without editing', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close)');
    const message = 'Cannot compile the current draft. Review the full error.';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PineCodeEditor(
            controller: source,
            diagnostic: const PineDiagnostic('compile', message),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-diagnostic-details')));
    await tester.pumpAndSettle();
    final details = find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == message,
    );
    expect(details, findsOneWidget);
    expect(source.text, 'plot(close)');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('touch details action selects the exact diagnostic location', (
    tester,
  ) async {
    const draft = '// 😀\nplot(close)';
    final source = PineSourceController(text: draft);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PineCodeEditor(
            controller: source,
            diagnostic: const PineDiagnostic(
              'compile', 'Invalid input', line: 2, column: 6,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-diagnostic-details')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pine-diagnostic-details-jump')));
    await tester.pumpAndSettle();
    expect(source.selection, TextSelection.collapsed(offset: draft.indexOf('close')));
    expect(source.text, draft);
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('matching bracket navigates without editing the draft', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close[1])');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineCodeEditor(controller: source)),
      ),
    );
    source.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    final control = find.byKey(const ValueKey('pine-matching-bracket'));
    await tester.tap(control);
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 13, extentOffset: 14),
    );
    await tester.tap(control);
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 4, extentOffset: 5),
    );
    expect(source.text, 'plot(close[1])');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('find, replace all, undo and redo use same editing buffer', (
    tester,
  ) async {
    final source = PineSourceController(text: 'plot(close)\nplot(close)');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineCodeEditor(controller: source)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pine-code-field')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byTooltip('بحث واستبدال'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('pine-find')), 'close');
    await tester.pump();
    await tester.tap(find.byTooltip('التالي'));
    await tester.pump();
    expect(
      source.selection,
      const TextSelection(baseOffset: 5, extentOffset: 10),
    );
    await tester.enterText(
      find.byKey(const ValueKey('pine-replacement')),
      'open',
    );
    await tester.tap(find.byKey(const ValueKey('pine-replace-all')));
    await tester.pumpAndSettle();
    final apply = find.byKey(const ValueKey('pine-replace-review-apply'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pump(const Duration(milliseconds: 600));
    expect(source.text, 'plot(open)\nplot(open)');
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(source.text, 'plot(close)\nplot(close)');
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pump();
    expect(source.text, 'plot(open)\nplot(open)');
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });
  testWidgets('compact search options govern navigation and one undoable replace', (
    tester,
  ) async {
    final source = PineSourceController(text: 'CLOSE close close_2 disclose');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: 320, height: 500,
          child: PineCodeEditor(controller: source)),
      )),
    ));
    await tester.tap(find.byKey(const ValueKey('pine-code-field')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byTooltip('بحث واستبدال'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('pine-find')), 'close');
    final opts = find.byKey(const ValueKey('pine-search-options'));
    for (final key in ['pine-match-ascii-case', 'pine-whole-word']) {
      await tester.tap(opts);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('التالي'));
    await tester.pump();
    expect(source.selection, const TextSelection(baseOffset: 0, extentOffset: 5));
    await tester.enterText(find.byKey(const ValueKey('pine-replacement')), 'high');
    await tester.tap(find.byKey(const ValueKey('pine-replace-all')));
    await tester.pumpAndSettle();
    final apply = find.byKey(const ValueKey('pine-replace-review-apply'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pump(const Duration(milliseconds: 600));
    expect(source.text, 'high high close_2 disclose');
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(source.text, 'CLOSE close close_2 disclose');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

}
