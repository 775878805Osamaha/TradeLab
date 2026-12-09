import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_drawing_workspace.dart';
import 'package:tradelab_flutter/chart/chart_price_rectangle.dart';
import 'package:tradelab_flutter/chart/chart_short_position.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';

void main() {
  testWidgets(
    'object tree hides individual drawings; line visibility survives undo and workspace restore',
    (tester) async {
      final base = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      final times = List.generate(30, (i) => base + i * 60000);
      final key = ChartDrawingWorkspace.storageKey(
        provider: 'binance',
        symbol: 'BTCUSDT',
        timeframe: '1m',
      );
      const position = ChartShortPosition(
        startIndex: 20,
        endIndex: 24,
        entry: 101,
        stop: 105,
        target: 95,
      );
      const rectangle = ChartPriceRectangle(
        startIndex: 22,
        endIndex: 27,
        upper: 104,
        lower: 98,
      );
      FlutterSecureStorage.setMockInitialValues({
        key: ChartDrawingWorkspace.encode(
          (
            const <ChartHorizontalLevel>[
              (price: 96.123456789, hidden: false),
              (price: 107.75, hidden: false),
            ],
            <ChartPattern>[],
            [position],
            [rectangle],
          ),
          times,
          scope: key,
        ),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      var historyRequests = 0;
      final controller = MarketController(
        api: MarketApi(
          client: MockClient((request) async {
            if (request.url.path != '/api/v3/klines')
              return http.Response('[]', 200);
            historyRequests++;
            return http.Response(
              jsonEncode([
                for (final t in times)
                  [t, '100', '110', '90', '101', '1', t + 59999],
              ]),
              200,
            );
          }),
        ),
      );
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(TradeLabApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('symbol-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('chart-symbol-search')),
        'BTC',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
      await tester.pumpAndSettle();
      final requests = historyRequests;
      Future<void> tree() async {
        final toolbar = find.byKey(const Key('chart-reference-toolbar'));
        final action = find.descendant(
          of: toolbar,
          matching: find.byTooltip('شجرة الكائنات'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      dynamic chartPainter() => tester
          .widget<CustomPaint>(
            find
                .descendant(
                  of: find.byKey(const Key('chart-gesture-area')),
                  matching: find.byType(CustomPaint),
                )
                .first,
          )
          .painter;
      ChartPriceRectanglePainter rectPainter() => tester
          .widget<CustomPaint>(
            find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint && w.painter is ChartPriceRectanglePainter,
            ),
          )
          .painter! as ChartPriceRectanglePainter;

      await tree();
      await tester.tap(find.byKey(const Key('drawing-workspace-restore')));
      await tester.pumpAndSettle();
      // The existing restoration notice temporarily overlays the toolbar.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(
        (chartPainter().shortPositions as List<ChartShortPosition>)
            .single
            .hidden,
        isFalse,
      );
      expect(rectPainter().drawings.single.hidden, isFalse);

      Future<void> showObject(Finder object) async {
        await tester.scrollUntilVisible(
          object.hitTestable(),
          90,
          scrollable: find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
      }

      for (final kind in [2, 3]) {
        final toggle = find.byKey(Key('drawing-object-visibility-$kind-0'));
        final object = find.byKey(Key('drawing-object-$kind-0'));
        await tree();
        await showObject(object);
        expect(tester.widget<ListTile>(object).onTap, isNotNull);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final hidden = kind == 2
            ? (chartPainter().shortPositions as List<ChartShortPosition>)
                .single
                .renderedAt(30)
            : rectPainter().drawings.single.renderedAt(30);
        expect(hidden, isFalse);
        await tree();
        await showObject(object);
        expect(tester.widget<ListTile>(object).onTap, isNull);
        expect(tester.widget<IconButton>(toggle).tooltip, 'إظهار الرسم');
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      const allLevels = [96.123456789, 107.75];
      final firstLine = find.byKey(const Key('drawing-object-0-0'));
      final firstLineToggle = find.byKey(
        const Key('drawing-object-visibility-0-0'),
      );
      final secondLine = find.byKey(const Key('drawing-object-0-1'));
      Future<void> tapToolbar(String tooltip) async {
        final icon = find.descendant(
          of: find.byKey(const Key('chart-reference-toolbar')),
          matching: find.byTooltip(tooltip),
        );
        await tester.ensureVisible(icon);
        await tester.tap(icon);
        await tester.pumpAndSettle();
      }

      expect(chartPainter().levels, allLevels);
      await tree();
      await tester.tap(firstLineToggle);
      await tester.pumpAndSettle();
      expect(chartPainter().levels, [107.75]);

      await tapToolbar('تراجع');
      expect(chartPainter().levels, allLevels);
      await tapToolbar('إعادة الرسم');
      expect(chartPainter().levels, [107.75]);

      await tree();
      expect(tester.widget<ListTile>(firstLine).onTap, isNull);
      expect(
        find.descendant(of: firstLine, matching: find.text('96.123456789')),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(secondLine).onTap, isNotNull);
      await tester
          .tap(find.descendant(of: secondLine, matching: find.text('107.75')));
      await tester.pumpAndSettle();
      expect(chartPainter().selectedLine, 0);

      expect(historyRequests, requests);
      final plot = tester.getRect(find.byKey(const Key('chart-gesture-area')));
      final hiddenY = chartPainter().priceScale.y(allLevels.first) as double;
      final gesture = await tester.startGesture(
        plot.topLeft + Offset(68, hiddenY),
      );
      await gesture.moveBy(const Offset(0, -6));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        chartPainter().levels,
        [107.75],
        reason:
            'Dragging through the hidden price may not grab and move the line.',
      );
      expect(chartPainter().selectedLine, isNull);

      await tree();
      await tester.tap(find.byKey(const Key('drawing-workspace-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tree();
      await tester.tap(firstLineToggle);
      await tester.pumpAndSettle();
      expect(chartPainter().levels, allLevels);
      await tree();
      await tester.tap(find.byKey(const Key('drawing-workspace-restore')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(chartPainter().levels, [107.75]);

      final restored =
          (chartPainter().shortPositions as List<ChartShortPosition>).single;
      expect(restored.renderedAt(30), isTrue);
      expect(restored.entry, position.entry);
      expect(restored.startIndex, position.startIndex);
      expect(rectPainter().drawings.single.renderedAt(30), isTrue);
      expect(rectPainter().drawings.single.endIndex, rectangle.endIndex);
      expect(rectPainter().drawings.single.upper, rectangle.upper);
      expect(tester.takeException(), isNull);
    },
  );
}
