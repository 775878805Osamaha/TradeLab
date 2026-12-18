import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';

Finder key(String name) => find.byKey(ValueKey(name));
const original = '// @version=6\n';
final String sourceText = original +
    List.generate(120, (i) => 'price_$i = close + $i').join('\n');

Future<void> capture(WidgetTester tester, String file) async {
  final folder = Platform.environment['TRADELAB_PINE_NAV_RENDER'];
  if (folder == null) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(key('pine-nav-capture'));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('$folder/$file.png').writeAsBytesSync(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    } finally {
      image.dispose();
    }
  });
}

void main() {
  final fonts = Platform.environment['TRADELAB_PINE_NAV_FONT_DIR'];
  if (fonts != null) {
    setUpAll(() async {
      for (final (family, name) in [
        ('NotoSans-Regular', 'NotoSans-Regular'),
        ('NotoSansArabic-Regular', 'NotoSansArabic-Regular'),
        ('monospace', 'NotoSansMono-Regular'),
      ]) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(
            File('$fonts/$name.ttf').readAsBytesSync(),
          )));
        await loader.load();
      }
    });
  }

  Future<PineSourceController> mount(WidgetTester tester, String locale,
      Brightness brightness, {double width = 320}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 252);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final source = PineSourceController(text: sourceText);
    addTearDown(source.dispose);
    final theme = preview34Theme(brightness);
    await tester.pumpWidget(RepaintBoundary(
      key: const Key('pine-nav-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: fonts == null ? theme : theme.copyWith(
          textTheme: theme.textTheme.apply(
            fontFamily: 'NotoSans-Regular',
            fontFamilyFallback: const ['NotoSansArabic-Regular'],
          ),
        ),
        home: Scaffold(
          body: PineCodeEditor(
            controller: source,
            compactForKeyboard: true,
            localizePreviewTools: true,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return source;
  }

  for (final (locale, brightness) in [
    ('en', Brightness.light), ('ar', Brightness.dark),
  ]) {
    final id = '$locale-${brightness.name}';
    testWidgets('compact search leaves buffer visible until Replace: $id',
        (tester) async {
      final source = await mount(tester, locale, brightness);
      await tester.tap(find.byTooltip(
          locale == 'ar' ? 'بحث واستبدال' : 'Find and replace'));
      await tester.pumpAndSettle();
      await tester.enterText(key('pine-find'), 'close');
      await tester.pumpAndSettle();
      final viewport = key('pine-code-horizontal');
      final height = tester.getSize(viewport).height;
      debugPrint('$id compact Find code viewport: $height dp');
      await capture(tester, '$id-find');
      expect(key('pine-replacement'), findsNothing);
      await tester.tap(key('pine-replace-disclosure'));
      await tester.pumpAndSettle();
      expect(key('pine-replacement'), findsOneWidget);
      expect(tester.getSize(viewport).height, lessThan(height - 35));
      await tester.enterText(key('pine-replacement'), 'open');
      await tester.tap(find.text(locale == 'ar' ? 'استبدال' : 'Replace'));
      await tester.pumpAndSettle();
      expect(source.text, contains('price_0 = open + 0'));
      await tester.tap(key('pine-replace-disclosure'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(key('pine-find')).controller!.text, 'close');
      expect(tester.getSize(viewport).height, height);
      expect(tester.takeException(), isNull);
    });

    testWidgets('compact bulk replace reviews, cancels, and rejects stale edits: $id',
        (tester) async {
      final ar = locale == 'ar';
      final source = await mount(tester, locale, brightness, width: ar ? 300 : 320);
      await tester.tap(find.byTooltip(ar ? 'بحث واستبدال' : 'Find and replace'));
      await tester.pumpAndSettle();
      await tester.enterText(key('pine-find'), 'close');
      await tester.pumpAndSettle();
      await tester.tap(key('pine-replace-disclosure'));
      await tester.pumpAndSettle();
      await tester.enterText(key('pine-replacement'), 'open');
      await tester.pumpAndSettle();
      Future<void> action(String name) async {
        final target = key(name);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget, reason: name);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      Future<void> review() => action('pine-replace-all');
      await review();
      expect(source.text, sourceText);
      expect(tester.widget<Text>(key('pine-replace-review-count')).data,
          ar ? 'عدد التطابقات: 120' : 'Matches: 120');
      expect(tester.widget<Text>(key('pine-replace-review-value')).data, '"open"');
      await capture(tester, '$id-replace-review');
      await action('pine-replace-review-cancel');
      expect(source.text, sourceText);
      expect(key('pine-replace-review-count'), findsNothing);

      await review();
      source.text = '// external draft edit\n$sourceText';
      await tester.pumpAndSettle();
      expect(key('pine-replace-review-stale'), findsOneWidget);
      expect(tester.widget<PreviewAction>(key('pine-replace-review-apply')).onPressed, isNull);
      source.text = sourceText; // Neither reverting nor undo revives the plan.
      await tester.pumpAndSettle();
      expect(key('pine-replace-review-stale'), findsOneWidget);
      await action('pine-replace-review-cancel');
      expect(source.text, sourceText);

      await review();
      final apply = key('pine-replace-review-apply');
      await tester.ensureVisible(apply);
      expect(tester.getSize(apply).height, greaterThanOrEqualTo(44));
      await action('pine-replace-review-apply');
      expect(source.text, sourceText.replaceAll('close', 'open'));
      expect(source.selection.extentOffset, sourceText.indexOf('close') + 4);
      expect(tester.takeException(), isNull);
    });

    testWidgets('go to line validates range and scrolls code without edits: $id',
        (tester) async {
      final source = await mount(tester, locale, brightness);
      final before = source.selection;
      final vertical = tester.widget<TextField>(key('pine-code-field'))
          .scrollController!;
      final horizontal = tester.widget<SingleChildScrollView>(
          key('pine-code-horizontal')).controller!;
      final originalVerticalPosition = vertical.position;
      final originalHorizontalPosition = horizontal.position;
      expect(key('pine-go-to-line'), findsOneWidget);
      await tester.tap(key('pine-go-to-line'));
      await tester.pumpAndSettle();
      await tester.enterText(key('pine-line-number'), '1234');
      await tester.tap(key('pine-confirm-line'));
      await tester.pumpAndSettle();
      expect(find.text(locale == 'ar'
          ? 'رقم سطر خارج النطاق' : 'Line number out of range'), findsOneWidget);
      expect(source.selection, before);
      await tester.enterText(key('pine-line-number'), locale == 'ar' ? '٨٨' : '88');
      await tester.pumpAndSettle();
      await capture(tester, '$id-go-to-line');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(source.selection.extentOffset, source.offsetForLocation(88, 1));
      expect(key('pine-line-number'), findsNothing);
      final field = tester.widget<TextField>(key('pine-code-field'));
      expect(field.scrollController!.offset, greaterThan(1000));
      expect(field.focusNode!.hasFocus, isTrue);
      await tester.tap(key('pine-go-to-line'));
      await tester.pumpAndSettle();
      final prior = source.selection;
      await tester.enterText(key('pine-line-number'), '88:9999');
      await tester.tap(key('pine-confirm-line'));
      await tester.pumpAndSettle();
      expect(source.selection, prior);
      expect(find.text(locale == 'ar'
          ? 'موضع خارج نطاق النص' : 'Location out of range'), findsOneWidget);
      await tester.enterText(key('pine-line-number'), locale == 'ar' ? '۸۸:٣' : '88:3');
      await tester.pumpAndSettle();
      await capture(tester, '$id-go-to-coordinate');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(source.selection.extentOffset,
          source.offsetForLocation(88, 3, strict: true));
      expect(source.text, sourceText);
      expect(vertical.positions.single, same(originalVerticalPosition));
      expect(horizontal.positions.single, same(originalHorizontalPosition));
      expect(tester.takeException(), isNull);
    });
  }
}
