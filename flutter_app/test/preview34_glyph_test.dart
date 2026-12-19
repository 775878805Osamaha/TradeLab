import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_glyph.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  testWidgets('preview uses owned vector painters and fixed artwork geometry',
      (tester) async {
    final sample = [
      Icons.search,
      Icons.sort,
      Icons.flag_outlined,
      Icons.compare_arrows,
      Icons.event,
      Icons.show_chart,
      Icons.bookmark_border,
      Icons.content_copy,
      Icons.save_outlined,
      Icons.receipt_long_outlined,
      Icons.folder_open_outlined,
      Icons.settings_outlined,
      Icons.ssid_chart,
      Icons.vertical_align_center,
      Icons.arrow_right_alt,
      Icons.swap_vert,
      Icons.delete_outline,
      Icons.link,
      Icons.archive_outlined,
      Icons.adjust,
    ];
    expect(sample.every(PreviewGlyph.supported.contains), isTrue);
    await tester.pumpWidget(MaterialApp(
        home: Wrap(children: [
      for (var i = 0; i < sample.length; i++)
        PreviewGlyph(sample[i], key: ValueKey(i), color: Colors.white),
    ])));
    for (var i = 0; i < sample.length; i++) {
      expect(tester.getSize(find.byKey(ValueKey(i))), const Size.square(20));
    }
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('tight RTL market header does not overflow at large text',
      (tester) async {
    const key = Key('tight-sort');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
                width: 72,
                child: PreviewAction(
                  key: key,
                  label: 'التغير خلال 24 ساعة · تنازلي',
                  visibleLabel: '24س %',
                  selected: true,
                  horizontalPadding: 5,
                  icon: Icons.arrow_downward,
                  showLabel: true,
                  onPressed: () {},
                )),
          ),
        ),
      ),
    )));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(key)).width, 72);
    expect(find.byWidgetPredicate((w) => w is PreviewGlyph), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });
}
