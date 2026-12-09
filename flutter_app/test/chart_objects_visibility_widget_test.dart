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
    'object tree hides position and rectangle without deleting or refetching',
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
          (<double>[], <ChartPattern>[], [position], [rectangle]),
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
      ChartPriceRectanglePainter rectPainter() =>
          tester
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (w) =>
                          w is CustomPaint &&
                          w.painter is ChartPriceRectanglePainter,
                    ),
                  )
                  .painter!
              as ChartPriceRectanglePainter;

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

      for (final kind in [2, 3]) {
        final toggle = find.byKey(Key('drawing-object-visibility-$kind-0'));
        final object = find.byKey(Key('drawing-object-$kind-0'));
        await tree();
        expect(tester.widget<ListTile>(object).onTap, isNotNull);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final hidden = kind == 2
            ? (chartPainter().shortPositions as List<ChartShortPosition>).single
                  .renderedAt(30)
            : rectPainter().drawings.single.renderedAt(30);
        expect(hidden, isFalse);
        await tree();
        expect(tester.widget<ListTile>(object).onTap, isNull);
        expect(tester.widget<IconButton>(toggle).tooltip, 'إظهار الرسم');
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      final restored =
          (chartPainter().shortPositions as List<ChartShortPosition>).single;
      expect(restored.renderedAt(30), isTrue);
      expect(restored.entry, position.entry);
      expect(restored.startIndex, position.startIndex);
      expect(rectPainter().drawings.single.renderedAt(30), isTrue);
      expect(rectPainter().drawings.single.endIndex, rectangle.endIndex);
      expect(rectPainter().drawings.single.upper, rectangle.upper);
      expect(historyRequests, requests);
      expect(tester.takeException(), isNull);
    },
  );
}
