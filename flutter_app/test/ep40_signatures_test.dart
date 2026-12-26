import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';

void main() {
  test('parameter help respects cursor, punctuation, nesting and IME', () {
    final source = PineSourceController();
    addTearDown(source.dispose);
    String? at(String value, [int? offset]) {
      source.value = TextEditingValue(text: value,
          selection: TextSelection.collapsed(offset: offset ?? value.length));
      return source.activeTaSignature;
    }
    const macd = 'ta.macd(source, fastlen, slowlen, siglen)';
    expect(at('ta.macd('), macd);
    expect(at('ta.macd(ta.sma(close[1], 5), '), macd);
    expect(at('ta.macd(ta.sma('), 'ta.sma(source, length)');
    expect(at('ta.macd(ta.sma(close, 5))', 8), macd);
    expect(at('ta.macd(close, // ()\n  '), macd);
    expect(at('ta.macd("foo, (x)", '), macd);
    expect(at('ta.macd(close, 5, 10, 5)'), isNull);
    expect(at('ta.macd([)'), isNull);
    expect(at('ta.macd("ta.dmi('), isNull);
    expect(at('// ta.dmi('), isNull);
    expect(at('x.ta.macd('), isNull);
    expect(at('ta.unknown('), isNull);
    expect(at('ta.dmi ( '), 'ta.dmi(diLength, adxSmoothing)');
    expect(at('ta.change('), 'ta.change(source, [length])');
    source.value = source.value.copyWith(composing: const TextRange(start: 2, end: 5));
    expect(source.activeTaSignature, isNull);
    source.value = source.value.copyWith(composing: TextRange.empty,
        selection: const TextSelection(baseOffset: 1, extentOffset: 5));
    expect(source.activeTaSignature, isNull);
  });

  for (final language in ['ar','en']) {
    testWidgets('Pine signature is scrollable LTR inside a compact $language editor', (t) async {
      await t.binding.setSurfaceSize(const Size(320, 450));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final c = PineSourceController(text: '//@version=6\nx = ta.percentile_linear_interpolation(');
      addTearDown(c.dispose);
      await t.pumpWidget(MaterialApp(
        locale: Locale(language), supportedLocales: const [Locale('ar'),Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: PineCodeEditor(controller: c, compactForKeyboard: true,
            localizePreviewTools: true)),
      ));
      // The horizontally scrollable field is wider than the phone. Tap
      // inside the visible code column, not the offscreen paragraph center.
      final field = find.byKey(const Key('pine-code-field'));
      final visible = t.getRect(field).intersect(const Rect.fromLTWH(60, 0, 200, 450));
      expect(visible.isEmpty, isFalse);
      await t.tapAt(visible.center);
      await t.showKeyboard(field);
      await t.pump();
      c.selection = TextSelection.collapsed(offset: c.text.length);
      await t.pump();
      final hint = find.byKey(const Key('pine-active-signature'));
      final before = c.value;
      expect(t.widget<Text>(hint).data, contains('ta.percentile_linear_interpolation('));
      expect(Directionality.of(t.element(hint)), TextDirection.ltr);
      final x = t.getTopLeft(hint).dx;
      await t.dragFrom(Offset(160, t.getCenter(hint).dy), const Offset(-112,0));
      await t.pumpAndSettle();
      expect(t.getTopLeft(hint).dx, lessThan(x));
      expect(c.value, before);
      c.value = TextEditingValue(text: '${c.text}close, 12, 80)',
          selection: TextSelection.collapsed(offset: c.text.length + 'close, 12, 80)'.length));
      await t.pump();
      expect(hint, findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
