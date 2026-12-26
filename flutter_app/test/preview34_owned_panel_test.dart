import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  testWidgets(
    'owned panel uses a route, honors reduced motion, and returns selection',
    (tester) async {
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              viewInsets: const EdgeInsets.only(bottom: 180),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => PreviewAction(
                label: 'Open panel',
                showLabel: true,
                onPressed: () async {
                  chosen = await showPreviewPanel<String>(
                    context,
                    'Choose',
                    Builder(
                      builder: (panel) => PreviewRow(
                        title: 'English',
                        onTap: () => Navigator.pop(panel, 'en'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open panel'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.byKey(const ValueKey('preview34-panel-frame')),
        findsOneWidget,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('preview34-panel-frame')))
            .bottom,
        lessThanOrEqualTo(420),
      );
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(chosen, 'en');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'owned row supports focus and activation independently of trailing action',
    (tester) async {
      final invoked = <String>[];
      final body = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              key: body,
              children: [
                const PreviewRow(title: 'Static description'),
                PreviewRow(
                  title: 'Show candles',
                  onTap: () => invoked.add('candles'),
                  trailing: PreviewAction(
                    label: 'Pin',
                    showLabel: true,
                    onPressed: () => invoked.add('pin'),
                  ),
                ),
                PreviewRow(
                  title: 'Show line',
                  onTap: () => invoked.add('line'),
                ),
              ],
            ),
          ),
        ),
      );
      final scope = FocusScope.of(body.currentContext!);
      scope.requestFocus();
      await tester.pump();
      for (final expected in ['candles', 'pin', 'line']) {
        expect(scope.nextFocus(), isTrue);
        await tester.pump();
        Actions.invoke(
          FocusManager.instance.primaryFocus!.context!,
          const ActivateIntent(),
        );
        expect(invoked.last, expected);
      }
      expect(invoked, ['candles', 'pin', 'line']);
      await tester.tap(find.text('Show candles'));
      await tester.pump();
      expect(invoked, ['candles', 'pin', 'line', 'candles']);
    },
  );

  testWidgets('short panels open compact but can still expand', (tester) async {
    final frame = find.byKey(const ValueKey('preview34-panel-frame'));
    Future<double> show(bool compact) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => PreviewAction(
                label: 'Open',
                showLabel: true,
                onPressed: () => showPreviewPanel<void>(
                  context,
                  'Chart type',
                  const Column(
                    children: [
                      PreviewRow(title: 'Candles'),
                      PreviewRow(title: 'Close line'),
                    ],
                  ),
                  compact: compact,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      return tester.getSize(frame).height;
    }

    final standard = await show(false);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    final compact = await show(true);
    expect(compact, lessThan(standard));
    print('Panel height before: $standard; compact: $compact logical px');
    expect(
      tester.getRect(frame).contains(tester.getCenter(find.text('Close line'))),
      isTrue,
    );
    await tester.dragFrom(
      tester.getTopLeft(frame) + const Offset(40, 24),
      const Offset(0, -172),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(frame).height, greaterThan(compact));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fit panel keeps close available while long content scrolls', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPreviewPanel<void>(
                context,
                'Long menu',
                Column(
                  children: List.generate(
                    30,
                    (index) => PreviewRow(title: 'Option $index'),
                  ),
                ),
                fitContent: true,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final close = find.byTooltip('Close');
    final initial = tester.getCenter(close);
    final content = find.byKey(const ValueKey('preview-panel-content'));
    await tester.drag(content, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getCenter(close), initial);
    final scrollable = find.descendant(
      of: content,
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(content, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clear button removes the query and reports the empty value', (
    tester,
  ) async {
    final changes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PreviewSearch(label: 'Search', onChanged: changes.add),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'BTC');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(changes, ['BTC', '']);
    expect(find.byTooltip('Clear search'), findsNothing);

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'ETH');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(changes, ['BTC', '', 'ETH', '']);
    expect(editable.focusNode.hasFocus, isTrue);
    expect(find.byTooltip('Clear search'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(changes, ['BTC', '', 'ETH', ''],
        reason: 'empty Escape must not emit another search change');
  });
}
