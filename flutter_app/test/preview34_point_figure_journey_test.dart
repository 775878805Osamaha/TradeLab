import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_point_figure_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

PineChartCandle _row(int n, double close) => PineChartCandle(
      TradeCandle(close, close + 1, close - 1, close),
      1700000100000 + n * 60000,
      1700000100000 + (n + 1) * 60000,
    );

void main() {
  testWidgets(
      'real selector opens X/O chart; settings and exact source selection survive ordinary chart isolation',
      (t) async {
    const root = Key('point-figure-evidence');
    final evidence = Platform.environment['TRADELAB_POINT_FIGURE_EVIDENCE'];
    t.view.physicalSize = const Size(360, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['PointFigureEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final source = [
      for (final (i, price) in [
        100.2,
        101.0,
        105.4,
        102.8,
        102.0,
        100.9,
        104.8,
        108.2,
        105.0,
        104.0,
        111.1,
        106.0,
        110.9,
        106.8,
        103.4,
        108.0,
        102.1,
        105.7
      ].indexed)
        _row(i + (i > 10 ? 3 : 0), price),
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: evidence == null ? null : 'PointFigureEvidence'),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadMarket: (symbol, interval) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                source,
                const [],
                null),
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                [],
                const [],
                null),
          )),
        )));
    await t.pumpAndSettle();
    final old = find.byKey(const Key('preview34-canvas-area'));
    final ordinary = t.element(old);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-pointAndFigure'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(old, findsNothing);

    final plot = find.byKey(const Key('preview34-point-figure-plot'));
    final market = find.byKey(const Key('preview34-point-figure-market'));
    final level = find.byKey(const Key('preview34-point-figure-level'));
    final time = find.byKey(const Key('preview34-point-figure-source-time'));
    expect(plot, findsOneWidget);
    final before = t.widget<Text>(market).data;
    final priceBefore = t.widget<Text>(level).data;
    expect(priceBefore, 'Synthetic box level: 103');
    expect(before, 'Original market close: 102.1');

    // Click the first column, six rows down from top=110 at 20dp per cell.
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 130));
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    expect(t.widget<Text>(level).data, 'Synthetic box level: 104');
    expect(
        t.widget<Text>(time).data,
        DateTime.fromMillisecondsSinceEpoch(source[2].closeUtcMs, isUtc: true)
            .toIso8601String());

    if (evidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(evidence).writeAsBytesSync(bytes!);
    }

    final size = find.byKey(const Key('preview34-point-figure-size'));
    final reversal = find.byKey(const Key('preview34-point-figure-reversal'));
    final apply = find.byKey(const Key('preview34-point-figure-apply'));
    await t.enterText(reversal, '1');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-point-figure-invalid')),
        findsOneWidget);
    expect(t.widget<Text>(level).data, 'Synthetic box level: 104');
    await t.enterText(size, '٢٫٥');
    await t.enterText(reversal, '٢');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(
        find.byKey(const Key('preview34-point-figure-invalid')), findsNothing);
    expect(t.widget<Text>(level).data, isNot(priceBefore));
    await t.tap(find.byKey(const Key('preview34-point-figure-exit')));
    await t.pumpAndSettle();
    expect(t.element(old), same(ordinary));
    expect(plot, findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'nine hundred million crossed boxes are renderable as one bounded run',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: Preview34PointFigurePanel(
      symbol: 'BINANCE:BTCUSDT',
      height: 280,
      source: [_row(0, 1), _row(1, 10)],
    )))));
    final plot = find.byKey(const Key('preview34-point-figure-plot'));
    final size = find.byKey(const Key('preview34-point-figure-size'));
    await t.enterText(size, '0.00000001');
    await t.tap(find.byKey(const Key('preview34-point-figure-apply')));
    await t.pumpAndSettle();
    expect(plot, findsOneWidget);
    expect(find.text('Synthetic box level: 10'), findsOneWidget);
    await t.tap(find.byKey(const Key('preview34-point-figure-down')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 130));
    await t.pumpAndSettle();
    expect(find.text('Original market close: 10.0'), findsOneWidget);
    expect(find.text('Synthetic box level: 10'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
