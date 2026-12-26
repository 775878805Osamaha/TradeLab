import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_data_window.dart';
import 'package:tradelab_flutter/chart/chart_data_window_page.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

// Range rows can now contain horizontal scrolling values. Drive only the
// page's vertical scrollable so copying and navigation still test the UI.
Finder _rangeScroll() => find.descendant(
  of: find.byKey(const Key('chart-range-evidence-root')),
  matching: find.byWidgetPredicate((w) =>
    w is Scrollable && w.axisDirection == AxisDirection.down),
);

void main(){
  ChartDataWindow sample()=>ChartDataWindow(
    candles:[TradeCandle(10,13,9,12),TradeCandle(12,15,11,14)],
    timestamps:[1000,2000,3000],series:{'RSI':[null,67,99]},
    symbol:'BTCUSDT',source:'binance',timeframe:'1m',replay:true,selected:1);
  for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
    testWidgets('exact signed value stays on one line at 260dp $direction',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(260, 1700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const exact = -4.123456789012345e-98;
      final data = ChartDataWindow(
        candles: const [TradeCandle(10, 13, 9, 12)],
        timestamps: const [60000], series: const {'Exact': [exact]},
        symbol: 'BTCUSDT', source: 'binance', timeframe: '1m',
        replay: false, selected: 0,
      );
      await tester.pumpWidget(MaterialApp(home: MediaQuery(
        data: const MediaQueryData(size: Size(260, 1700),
          textScaler: TextScaler.linear(1.6)),
        child: Directionality(textDirection: direction,
          child: ChartDataWindowPage(data: data)),
      )));
      final found = find.byKey(const ValueKey('chart-data-Exact'));
      await tester.ensureVisible(found);
      final widget = tester.widget<SelectableText>(found);
      expect(widget.maxLines, 1);
      expect(widget.data, exact.toString());
      expect(find.ancestor(of: found, matching: find.byKey(
        const ValueKey('chart-data-value-scroll-Exact'))), findsOneWidget);
      expect(tester.getTopLeft(found).dy,
        greaterThan(tester.getTopLeft(find.text('Exact')).dy));
      expect(data.copyAt(0), contains('Exact\t${exact.toString()}'));
      expect(data.csv(0, 0), contains(exact.toString()));
      expect(tester.takeException(), isNull);
    });
  }
  for (final rtl in [false, true]) {
    testWidgets('UTC timestamp layout keeps exact date and time, RTL=$rtl',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final data = ChartDataWindow(
        candles: const [TradeCandle(10, 13, 9, 12), TradeCandle(12, 15, 11, 14)],
        timestamps: const [1735732800123, 1735732860456], series: const {},
        symbol: 'BTCUSDT', source: 'binance', timeframe: '1m',
        replay: true, selected: 1,
      );
      const stampA = '2025-01-01T12:00:00.123Z';
      const stampB = '2025-01-01T12:01:00.456Z';
      Future<void> mount(Widget page, double width, double scale) async {
        tester.view.physicalSize = Size(width, 1040);
        await tester.pumpWidget(MaterialApp(home: MediaQuery(
          data: MediaQueryData(size: Size(width, 1040),
            textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: page,
          ),
        )));
        await tester.pumpAndSettle();
      }

      Finder within(String key, Finder matching) =>
          find.descendant(of: find.byKey(Key(key)), matching: matching);

      void expectSplit(String key, String stamp) {
        final parts = stamp.split('T');
        final date = within(key, find.text(parts[0]));
        final time = within(key, find.text(parts[1]));
        expect(date, findsOneWidget);
        expect(time, findsOneWidget);
        expect(within(key, find.text(stamp)), findsNothing);
        expect(within(key, find.bySemanticsLabel(stamp)), findsOneWidget);
        expect(tester.getTopLeft(time).dy, greaterThan(tester.getTopLeft(date).dy));
        expect(tester.widget<Text>(time).textDirection, TextDirection.ltr);
        expect(tester.widget<Text>(time).softWrap, isFalse);
      }

      await mount(ChartDataWindowPage(data: data), 240, 1.7);
      expectSplit('chart-data-time', stampB);
      await mount(ChartDataRangePage(data: data, selected: 1), 240, 1.7);
      expectSplit('chart-range-start-time', stampA);
      expectSplit('chart-range-end-time', stampB);
      await mount(ChartDataComparePage(data: data, initial: 1), 240, 1.7);
      expectSplit('chart-compare-a-time', stampA);
      expectSplit('chart-compare-b-time', stampB);
      await mount(ChartDataComparePage(data: data, initial: 1), 720, 1.0);
      expect(within('chart-compare-a-time', find.text(stampA)), findsOneWidget);
      expect(within('chart-compare-b-time', find.text(stampB)), findsOneWidget);
      expect(data.csv(0, 1), allOf(contains(stampA), contains(stampB)));
      expect(data.copyAt(1), contains(stampB));
      expect(data.indicesAtUtc(stampB), [1]);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('narrow RTL comparison stacks A, B and exact delta', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(260, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(size: Size(260, 1000), textScaler: TextScaler.linear(1.4)),
      child: Directionality(textDirection: TextDirection.rtl,
        child: ChartDataComparePage(data: sample(), initial: 1)),
    )));
    final a = find.byKey(const ValueKey('chart-compare-Open-A'));
    final b = find.byKey(const ValueKey('chart-compare-Open-B'));
    final delta = find.byKey(const ValueKey('chart-compare-Open-Δ'));
    expect(tester.widget<SelectableText>(a).data, '10.0');
    expect(tester.widget<SelectableText>(b).data, '12.0');
    expect(tester.widget<SelectableText>(delta).data, '2.0');
    expect(tester.widget<SelectableText>(delta).maxLines, 1);
    expect(tester.getTopLeft(delta).dy, greaterThan(tester.getTopLeft(b).dy));
    expect(tester.getTopLeft(b).dy, greaterThan(tester.getTopLeft(a).dy));
    expect(tester.takeException(), isNull);
  });

  test('broker tick count is separate from exchange volume and hidden during formation', () {
    ChartDataWindow window(String source, {String kind = 'OHLC'}) => ChartDataWindow(
      candles: const [TradeCandle(10,13,9,12,sourceVolume:0),
        TradeCandle(12,15,11,14), TradeCandle(13,15,12,14,sourceVolume:999)],
      timestamps: const [60000,120000,180000], series: const {},
      symbol:'XAUUSD', source:source, timeframe:'1m', priceKind:kind,
      replay:true, selected:0, closedCount:2);
    final broker = window('ctrader');
    expect(broker.volumeColumn, 'Broker tick count');
    expect(broker.volumeAt(0), 0);
    expect(broker.volumeAt(1), isNull);
    expect(broker.volumeAt(2), isNull);
    expect(broker.csv(0,1), contains('"Broker tick count"'));
    expect(broker.csv(0,1), isNot(contains('999')));
    expect(window('binance').volumeColumn, 'Base asset volume');
    expect(window('ctrader', kind:'BID Range').volumeColumn, isNull);
  });
  test('inspection copies only revealed values and never substitutes missing indicators',(){
    final d=sample();
    expect(d.timestamps,[1000,2000]);
    expect(d.series['RSI'],[null,67]);
    expect(d.valuesAt(0)['RSI'],isNull);
    expect(d.valuesAt(1)['Change'],2);
    expect(d.valuesAt(1)['Change %'],closeTo(100/6,1e-9));
    expect(d.copyAt(1),contains('RSI\t67.0'));
    expect(d.copyAt(1),contains('Previous UTC\t'));
    expect(d.copyAt(1),contains('Previous close\t'));
    expect(d.copyAt(0),isNot(contains('Previous UTC\t')));
    expect(()=>d.valuesAt(2),throwsRangeError);
    expect(()=>d.candles.add(TradeCandle(1,1,1,1)),throwsUnsupportedError);
    expect(d.timestampAt(2),isNull);
  });
  test('gap evidence distinguishes source OHLC, elapsed intervals and calendar bars',(){
    final source=[TradeCandle(10,13,9,12),TradeCandle(15,17,14,16)];
    ChartDataWindow window(String frame,{String kind='OHLC',List<TradeCandle>? originals,
      List<int> times=const [60000,240000]})=>ChartDataWindow(
      candles:source,timestamps:times,series:{},symbol:'XAUUSD',source:'ctrader',
      timeframe:frame,replay:true,selected:1,priceKind:kind,sourceCandles:originals);
    final d=window('1m');
    expect(d.gapAt(0),isNull);
    expect(d.gapAt(2),isNull);
    expect(d.gapAt(1),(previousClose:12.0,currentOpen:15.0,priceGap:3.0,
      elapsedMs:180000,nominalIntervals:3));
    expect(window('1D').gapAt(1)!.nominalIntervals,isNull);
    expect(window('Range',kind:'BID Range').gapAt(1)!.nominalIntervals,isNull);
    expect(window('1m',times:[60000,60000]).gapAt(1)!.elapsedMs,0);
    expect(window('1m',times:[0,240000]).gapAt(1)!.elapsedMs,isNull);
    expect(window('1m',kind:'Heikin-Ashi').gapAt(1),isNull);
    final actual=window('1m',kind:'Heikin-Ashi',originals:[
      TradeCandle(10,15,9,14),TradeCandle(14,17,13,16)]);
    expect(actual.gapAt(1)!.priceGap,0);
  });
  test('range CSV is exact and bounds cannot expose unrevealed candles',(){
    final d=sample();
    final rows=d.csv(0,1).trim().split('\n');
    expect(rows.length,3);
    expect(rows.first,contains('"RSI"'));
    expect(rows[1],endsWith(',""'));
    expect(rows[2],endsWith(',"67.0"'));
    expect(d.statistics(0,1).high,15);
    expect(d.statistics(0,1).low,9);
    expect(d.statistics(0,1).changePercent,closeTo(40,1e-9));
    expect(()=>d.csv(0,2),throwsRangeError);
    expect(()=>d.statistics(-1,1),throwsRangeError);
    final oversized=ChartDataWindow(candles:List.filled(5001,d.candles.first),
      timestamps:[],series:{},symbol:'A',source:'B',timeframe:'1m',replay:false,selected:0);
    expect(()=>oversized.csv(0,5000),throwsRangeError);
  });
  ChartDataWindow withPreview({int closed = 1}) => ChartDataWindow(
    candles: [TradeCandle(10, 13, 9, 12), TradeCandle(12, 15, 11, 14)],
    timestamps: [1000, 2000, 3000], series: {}, symbol: 'BTCUSDT',
    source: 'binance', timeframe: '5m', replay: true, selected: 1,
    closedCount: closed,
  );

  test('in-progress OHLC is inspectable but cannot be passed off in a CSV', () {
    final d = withPreview();
    expect(d.closedCount, 1);
    expect(d.isProvisional(0), isFalse);
    expect(d.isProvisional(1), isTrue);
    expect(d.isProvisional(2), isFalse);
    expect(d.valuesAt(1)['Close'], 14);
    expect(d.copyAt(1), contains('Candle status\tProvisional'));
    expect(d.gapAt(1), isNull);
    expect(d.canExportRange(0, 0), isTrue);
    expect(d.canExportRange(0, 1), isFalse);
    expect(d.csv(0, 0).trim().split('\n'), hasLength(2));
    expect(() => d.csv(0, 1), throwsStateError);
    expect(() => d.csv(1, 1), throwsStateError);
    expect(withPreview(closed: 0).canExportRange(0, 0), isFalse);
  });

  testWidgets('mobile range CSV cannot copy a preview, then allows closed rows', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: ChartDataWindowPage(data: withPreview())));
    expect(find.byKey(const Key('chart-data-provisional')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-data-range')));
    await tester.pumpAndSettle();
    final copy = find.byKey(const Key('chart-range-copy'));
    final chooseClosed = find.byKey(const Key('chart-range-closed-only'));
    await tester.scrollUntilVisible(chooseClosed, 140, scrollable: _rangeScroll());
    expect(find.byKey(const Key('chart-range-provisional')), findsOneWidget);
    await tester.scrollUntilVisible(copy, 140, scrollable: _rangeScroll());
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    await tester.ensureVisible(chooseClosed);
    await tester.tap(chooseClosed);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(copy, 140, scrollable: _rangeScroll());
    expect(find.byKey(const Key('chart-range-provisional')), findsNothing);
    expect(tester.widget<FilledButton>(copy).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
  test('return navigation identifies original candle after prepend, rejects ambiguity',(){
    final d=sample();
    expect(d.locate(1,[TradeCandle(5,6,4,5),...d.candles],[500,1000,2000]),2);
    expect(d.locate(1,[TradeCandle(12,15,11,14),TradeCandle(12,15,11,14)],[2000,2000]),isNull);
    expect(d.locate(1,[TradeCandle(12,15,11,14),TradeCandle(12,15,11,14),d.candles[1]],
      [2000,2000,2000]),2);
    expect(d.locate(1,[d.candles[1],d.candles[1]],[2000,2000]),isNull);
    expect(d.locate(1,[TradeCandle(12,15,11,13)],[2000]),isNull);
    expect(d.locate(2,d.candles,d.timestamps),isNull);
  });
  test('range return validates every candle after prepend and rejects interior corrections',(){
    final rows=[TradeCandle(10,13,9,12),TradeCandle(12,15,11,14),TradeCandle(14,16,13,15)];
    final d=ChartDataWindow(candles:rows,timestamps:[1000,2000,3000],series:{},
      symbol:'X',source:'cTrader',timeframe:'1m',replay:true,selected:1);
    const selection=(first:0,last:2);
    expect(d.locateSelection(selection,[TradeCandle(5,6,4,5),...rows],
      [500,1000,2000,3000]),(first:1,last:3));
    expect(d.locateSelection(selection,[rows[0],TradeCandle(12,16,11,14),rows[2]],
      [1000,2000,3000]),isNull);
    expect(d.locateSelection(selection,rows,[1000,2500,3000]),isNull);
    expect(d.locateSelection(selection,rows,[1000,0,3000]),isNull);
    expect(d.locateSelection((first:0,last:3),rows,[1000,2000,3000]),isNull);
    expect(d.locateSelection((first:1,last:1),rows,[1000,2000,3000]),(first:1,last:1));
    final broken=ChartDataWindow(candles:[rows[0]],timestamps:[8640000000000001],
      series:{},symbol:'X',source:'cTrader',timeframe:'1m',replay:false,selected:0);
    expect(broken.timestampAt(0),isNull);
  });
  testWidgets('empty range and compare pages are safe even with invalid initial selection',(tester)async{
    final empty=ChartDataWindow(candles:[],timestamps:[],series:{},symbol:'X',
      source:'cTrader',timeframe:'1m',replay:false,selected:0);
    await tester.pumpWidget(MaterialApp(home:ChartDataRangePage(data:empty,selected:99)));
    expect(find.text('لا توجد بيانات'),findsOneWidget);
    await tester.pumpWidget(MaterialApp(home:ChartDataComparePage(data:empty,initial:-5)));
    expect(find.text('لا توجد بيانات'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  test('Heikin Ashi separates original prices, limits future data and protects reserved columns',(){
    final d=ChartDataWindow(candles:[TradeCandle(10,14,9,11)],
      sourceCandles:[TradeCandle(12,15,10,14),TradeCandle(99,100,98,99)],
      timestamps:[1000,2000],series:{'Close':[999],'Source Close':[999],'RSI':[30,99]},
      symbol:'BTCUSDT',source:'binance',timeframe:'1m',replay:true,selected:0,
      priceKind:'Heikin-Ashi');
    expect(d.hasSourcePrices,isTrue);
    expect(d.sourceCandles!.length,1);
    expect(d.valuesAt(0)['Close'],11);
    expect(d.valuesAt(0)['Source Close'],14);
    expect(d.statistics(0,0).close,11);
    expect(d.statistics(0,0,source:true).close,14);
    expect(d.csv(0,0),contains('"Source Close"'));
    expect(d.csv(0,0),isNot(contains('999.0')));
    expect(()=>d.statistics(0,1,source:true),throwsRangeError);
    expect(()=>sample().statistics(0,1,source:true),throwsStateError);
  });
  test('exact jumps and comparisons preserve missing values and reject future rows',(){
    final d=sample();
    expect(d.indexFromNumber('2'),1);
    expect(d.indexFromNumber('3'),isNull);
    expect(d.indexFromNumber('0'),isNull);
    expect(d.indicesAtUtc('1970-01-01T00:00:02Z'),[1]);
    expect(d.indicesAtUtc('1970-01-01T00:00:02.000Z'),[1]);
    expect(d.indicesAtUtc('1970-01-01T00:00:02Z extra'),isEmpty);
    final duplicates=ChartDataWindow(candles:d.candles,timestamps:[2000,2000],
      series:{},symbol:'X',source:'cTrader',timeframe:'Range',replay:true,selected:1);
    expect(duplicates.indicesAtUtc('1970-01-01T00:00:02Z'),[0,1]);
    expect(d.indicesAtUtc('1970-01-01T00:00:03Z'),isEmpty);
    expect(d.indicesAtUtc('1969-12-32T00:00:02Z'),isEmpty);
    expect(d.compare(0,1)['Close']!.delta,2);
    expect(d.compare(0,1)['RSI']!.delta,isNull);
    expect(()=>d.compare(0,2),throwsRangeError);
  });
  testWidgets('exact jump dialog rejects unrevealed number and selects valid number',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartDataWindowPage(data:sample())));
    final jump=find.byKey(const Key('chart-data-jump'));
    await tester.scrollUntilVisible(jump,100,scrollable:find.descendant(
      of:find.byKey(const Key('chart-data-scroll')),matching:find.byType(Scrollable)).first);
    await tester.tap(jump);await tester.pumpAndSettle();
    final input=find.byKey(const Key('chart-data-jump-input'));
    final apply=find.byKey(const Key('chart-data-jump-apply'));
    await tester.enterText(input,'3');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(input,'1');await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(find.text('1 / 2'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('range controls calculate selected rows and offer bounded export',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartDataRangePage(data:sample(),selected:1)));
    expect(find.byKey(const Key('chart-range-slider')),findsOneWidget);
    expect(find.text('2 شمعة'),findsOneWidget);
    final copy=find.byKey(const Key('chart-range-copy'));
    await tester.scrollUntilVisible(copy,150, scrollable: _rangeScroll());
    expect(tester.widget<FilledButton>(copy).onPressed,isNotNull);
    expect(tester.takeException(),isNull);
  });
  testWidgets('selected range returns both endpoints from the actual page',(tester)async{
    ChartDataSelection? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(child:const Text('open'),onPressed:()async{
        result=await Navigator.of(context).push(MaterialPageRoute<ChartDataSelection>(
          builder:(_)=>ChartDataRangePage(data:sample(),selected:1)));
      })))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final focus=find.byKey(const Key('chart-range-focus'));
    await tester.scrollUntilVisible(focus,120, scrollable: _rangeScroll());
    await tester.tap(focus);await tester.pumpAndSettle();
    expect(result,(first:0,last:1));
    expect(tester.takeException(),isNull);
  });
  testWidgets('data window steps and cannot advance beyond revealed bars',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartDataWindowPage(data:sample())));
    expect(find.text('2 / 2'),findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chart-data-next'))).onPressed,isNull);
    await tester.tap(find.byKey(const Key('chart-data-prev')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'),findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chart-data-prev'))).onPressed,isNull);
    expect(tester.widget<SelectableText>(find.byKey(const ValueKey('chart-data-RSI'))).data,'—');
    expect(tester.takeException(),isNull);
  });
}
