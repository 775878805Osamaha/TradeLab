import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_glyph.dart';

void main() {
  testWidgets('preview uses owned vector painters and fixed artwork geometry',
      (tester) async {
    final sample = [
      Icons.search,
      Icons.show_chart,
      Icons.bookmark_border,
      Icons.settings_outlined,
      Icons.ssid_chart,
      Icons.delete_outline
    ];
    expect(sample.every(PreviewGlyph.supported.contains), isTrue);
    await tester.pumpWidget(MaterialApp(
        home: Row(children: [
      for (var i = 0; i < sample.length; i++)
        PreviewGlyph(sample[i], key: ValueKey(i), color: Colors.white),
    ])));
    for (var i = 0; i < sample.length; i++) {
      expect(tester.getSize(find.byKey(ValueKey(i))), const Size.square(20));
    }
    expect(find.byType(Icon), findsNothing);
  });
}
