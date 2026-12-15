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
    await tester.tap(find.text('الكل'));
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
}
