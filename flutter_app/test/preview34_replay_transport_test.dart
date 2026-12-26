import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_replay_transport.dart';

void main() {
  const sliderKey = Key('replay-timeline-witness');
  testWidgets('long Replay timelines move one closed candle via accessibility',
      (tester) async {
    final semantics = tester.ensureSemantics();
    var value = 6000.0;
    final committed = <double>[];
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: StatefulBuilder(builder: (context, update) {
          return Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              height: 60,
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: PreviewReplayTimeline(
                  sliderKey: sliderKey,
                  length: 11481,
                  value: value,
                  onChanged: (valueToUse) => update(() => value = valueToUse),
                  onChangeEnd: committed.add,
                ),
              ),
            ),
          );
        }),
      ),
    ));
    final slider = find.byKey(sliderKey);
    expect(tester.widget<Slider>(slider).divisions, 11481);
    expect(Directionality.of(tester.element(slider)), TextDirection.ltr);
    final owner = tester.getSemantics(slider).owner!;
    final nodes = <SemanticsNode>[];
    bool collect(SemanticsNode child) {
      if (child.getSemanticsData().hasAction(SemanticsAction.increase)) {
        nodes.add(child);
      }
      child.visitChildren(collect);
      return true;
    }
    collect(owner.rootSemanticsNode!);
    final node = nodes.single;
    expect(node.getSemanticsData().increasedValue, 'Position 6001 of 11481');
    expect(node.getSemanticsData().decreasedValue, 'Position 5999 of 11481');
    owner.performAction(node.id, SemanticsAction.increase);
    await tester.pumpAndSettle();
    expect(value, closeTo(6001, 1e-8));
    expect(committed.single, closeTo(6001, 1e-8));
    semantics.dispose();
  });

  testWidgets(
      'market Replay cannot seek origin and one closed candle needs no slider',
      (tester) async {
    Future<void> mount(int length, double value) =>
        tester.pumpWidget(MaterialApp(
            home: Material(
                child: PreviewReplayTimeline(
          sliderKey: sliderKey,
          length: length,
          minimumCursor: 1,
          value: value,
          onChanged: (_) {},
        ))));
    await mount(256, 0);
    final finder = find.byKey(sliderKey);
    final bound = tester.widget<Slider>(finder);
    expect(bound.min, 1);
    expect(bound.value, 1);
    expect(bound.divisions, 255);

    await mount(1, double.nan);
    final single = tester.widget<Slider>(finder);
    expect(single.min, 1);
    expect(single.max, 1);
    expect(single.onChanged, isNull);

    await mount(0, 0);
    final empty = tester.widget<Slider>(finder);
    expect(empty.min, 0);
    expect(empty.onChanged, isNull);
  });

  testWidgets('speed menu opens without changing speed and selects explicitly',
      (tester) async {
    var selected = 2;
    await tester.pumpWidget(MaterialApp(home: Material(
      child: Builder(builder: (context) {
        return TextButton(
          onPressed: () async {
            final next = await showPreviewReplaySpeed(context, selected);
            if (next != null) selected = next;
          },
          child: const Text('Speed'),
        );
      }),
    )));
    final control = find.text('Speed');
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(selected, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(selected, 2);

    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview-replay-speed-choice-4')));
    await tester.pumpAndSettle();
    expect(selected, 4);
    expect(find.text('Replay speed'), findsNothing);
  });
}
