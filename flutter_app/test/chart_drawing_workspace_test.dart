import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_drawing_workspace.dart';
import 'package:tradelab_flutter/chart/chart_price_rectangle.dart';
import 'package:tradelab_flutter/chart/chart_short_position.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';

void main() {
  final times = List.generate(50, (i) => 1700000000000 + i * 60000);
  final scope = ChartDrawingWorkspace.storageKey(provider: 'ctrader',
    symbol: 'XAUUSD', timeframe: '1m', account: 'test-account');
  final snapshot = (
    <ChartHorizontalLevel>[(price: 1932.123456789, hidden: false), (price: 1940.2, hidden: false)],
    <ChartPattern>[
      const ChartPattern(tool: ChartDrawingTool.pitchfork,
        start: ChartAnchor(1, 1932.123456789), end: ChartAnchor(8, 1940.123456789),
        offsetAnchor: ChartAnchor(9, 1935), colorValue: 0xFF123456,
        strokeWidth: 2.5, showLabels: false),
      const ChartPattern(tool: ChartDrawingTool.crossLine,
        start: ChartAnchor(10, 1950), end: ChartAnchor(10, 1950)),
    ],
    <ChartShortPosition>[
      const ChartShortPosition(startIndex: 5, endIndex: 20,
        entry: 1933.123456789, stop: 1930.123456789,
        target: 1940.123456789, isLong: true),
      const ChartShortPosition(startIndex: 5, endIndex: 20,
        entry: 1933, stop: 1940, target: 1930),
    ],
    <ChartPriceRectangle>[
      const ChartPriceRectangle(startIndex: 4, endIndex: 12,
        upper: 1950.123456789, lower: 1930, borderColorValue: 0xFF123456,
        fillColorValue: 0xFF654321, strokeWidth: 2.5),
    ],
  );

  test('numeric v1 levels remain readable and identical prices hide independently', () {
    const price = 1932.123456789;
    final levels = <ChartHorizontalLevel>[
      (price: price, hidden: false),
      (price: price, hidden: true),
    ];
    final source = (levels, <ChartPattern>[], <ChartShortPosition>[],
        <ChartPriceRectangle>[]);
    final raw = ChartDrawingWorkspace.encode(source, times, scope: scope);
    final encoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(encoded['levels'], [price, price]);
    expect(encoded['hiddenLevels'], [1]);
    expect(ChartDrawingWorkspace.decode(raw, times, scope: scope).$1, levels);
    expect(ChartDrawingWorkspace.shifted(source, 15).$1, levels);
    expect(ChartDrawingWorkspace.remap(source, (_) => null)!.$1, levels);

    final original = Map<String, dynamic>.of(encoded)..remove('hiddenLevels');
    expect(ChartDrawingWorkspace.decode(jsonEncode(original), times, scope: scope).$1,
        [(price: price, hidden: false), (price: price, hidden: false)]);
    for (final bad in [null, [2], [-1], [1.5], [true], [1, 1]]) {
      final invalid = {...encoded, 'hiddenLevels': bad};
      expect(() => ChartDrawingWorkspace.decode(jsonEncode(invalid), times, scope: scope),
          throwsFormatException);
    }
  });

  test('hidden position and rectangle preserve anchor identity and compatibility', () {
    final position = snapshot.$3.first.edited(hidden: true)!;
    final rectangle = snapshot.$4.single.edited(hidden: true)!;
    final source = (<ChartHorizontalLevel>[], <ChartPattern>[], [position], [rectangle]);
    final raw = ChartDrawingWorkspace.encode(source, times, scope: scope);
    final opened = ChartDrawingWorkspace.decode(raw, times, scope: scope);
    expect(opened.$3.single.visibleAt(50), isTrue);
    expect(opened.$4.single.visibleAt(50), isTrue);
    expect(opened.$3.single.renderedAt(50), isFalse);
    expect(opened.$4.single.renderedAt(50), isFalse);
    expect(opened.$3.single.shifted(3).hidden, isTrue);
    expect(opened.$4.single.shifted(3).hidden, isTrue);
    expect(opened.$3.single.edited(hidden: false)!.renderedAt(50), isTrue);
    final rectangleVisible = opened.$4.single.edited(hidden: false)!;
    expect(rectangleVisible.renderedAt(50), isTrue);
    expect(rectangleVisible.upper, rectangle.upper);
    expect(rectangleVisible.startIndex, rectangle.startIndex);

    final old = jsonDecode(raw) as Map<String, dynamic>;
    for (final section in ['positions', 'rectangles']) {
      (old[section][0] as Map).remove('hidden');
      final invalid = jsonDecode(raw) as Map<String, dynamic>;
      invalid[section][0]['hidden'] = 'true';
      expect(() => ChartDrawingWorkspace.decode(jsonEncode(invalid), times, scope: scope),
        throwsFormatException);
    }
    final legacy = ChartDrawingWorkspace.decode(jsonEncode(old), times, scope: scope);
    expect(legacy.$3.single.hidden, isFalse);
    expect(legacy.$4.single.hidden, isFalse);
  });

  test('custom Fibonacci settings persist with exact source anchors and reject invalid levels',(){
    final p=ChartPattern(tool:ChartDrawingTool.fibonacci,start:const ChartAnchor(1,100),
      end:const ChartAnchor(5,120),fibSettings:ChartFibSettings.parse('0, .5, 1.618',
        reverse:true,extendLeft:true,extendRight:false)!);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[p],<ChartShortPosition>[],<ChartPriceRectangle>[]),
      times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    expect(next.ratios,[0,.5,1.618]);
    expect(next.fibSettings.reverse,isTrue);
    expect(next.fibSettings.extendLeft,isTrue);
    expect(next.fibSettings.extendRight,isFalse);
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['fib']['levels']=[1,1];
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });

  test('Schiff levels survive persistence, shifting, styling and coordinate edits',(){
    final settings=ChartPitchforkSettings.parse('0, .5, -1.5',left:true,right:false)!;
    final p=ChartPattern(tool:ChartDrawingTool.schiffPitchfork,start:const ChartAnchor(1,100),
      end:const ChartAnchor(5,120),offsetAnchor:const ChartAnchor(8,110),pitchforkSettings:settings);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[p],<ChartShortPosition>[],<ChartPriceRectangle>[]),
      times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    expect(next.pitchforkSettings.encode(),settings.encode());
    for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6,offsetIndex:9),
      next.styled(colorValue:0xFF123456),next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
      next.withAnchors(first:const ChartAnchor(2,105),last:next.end,third:next.offsetAnchor)]){
      expect(edited.pitchforkSettings.encode(),settings.encode());
    }
    expect(ChartPitchforkSettings.parse('1,1',left:false,right:true),isNull);
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['fork']['levels']=[1,1];
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });
  test('channel settings persist and remain unchanged during geometry edits',(){
    final style=ChartChannelSettings.parse('0, .5, 1, 1.618',left:true,right:false,fill:true)!;
    final p=ChartPattern(tool:ChartDrawingTool.parallelChannel,start:const ChartAnchor(1,100),
      end:const ChartAnchor(5,120),offsetAnchor:const ChartAnchor(8,110),channelSettings:style);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[p],<ChartShortPosition>[],<ChartPriceRectangle>[]),
      times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    expect(next.channelSettings.encode(),style.encode());
    for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6,offsetIndex:9),
      next.styled(colorValue:0xFF123456),next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
      next.withAnchors(first:const ChartAnchor(2,105),last:next.end,third:next.offsetAnchor)]){
      expect(edited.channelSettings.encode(),style.encode());
    }
    expect(ChartChannelSettings.parse('1,1',left:false,right:true,fill:false),isNull);
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['channel']['levels']=[1,1];
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });
  test('time zone customization persists through history and drawing edits',(){
    final style=ChartTimeZoneSettings.parse('-1,0,.5,233,377',fill:true,opacity:.3)!;
    final p=ChartPattern(tool:ChartDrawingTool.fibonacciTimeZone,start:const ChartAnchor(1,100),
      end:const ChartAnchor(5,120),timeZoneSettings:style);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[p],<ChartShortPosition>[],<ChartPriceRectangle>[]),
      times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    expect(next.timeZoneSettings.encode(),style.encode());
    for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6),
      next.styled(colorValue:0xFF123456),next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
      next.withAnchors(first:const ChartAnchor(2,105),last:next.end)]){
      expect(edited.timeZoneSettings.encode(),style.encode());
    }
    expect(ChartTimeZoneSettings.parse('1,1',fill:true,opacity:.2),isNull);
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['timeZone']['opacity']=2;
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });
  test('three-anchor fib time preserves projection origin, custom settings and replay cutoff',(){
    const settings=ChartTimeZoneSettings(levels:[0,.5,1,2],fill:true,showTrendLine:false);
    const pattern=ChartPattern(tool:ChartDrawingTool.trendFibTime,start:ChartAnchor(1,100),
      end:ChartAnchor(5,120),offsetAnchor:ChartAnchor(8,110),timeZoneSettings:settings);
    expect(pattern.visibleAt(8),isFalse);expect(pattern.visibleAt(9),isTrue);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[pattern],<ChartShortPosition>[],<ChartPriceRectangle>[]),
      times,scope:scope);
    final restored=ChartDrawingWorkspace.decode(raw,[times.first-60000,...times],scope:scope).$2.single;
    expect(restored.offsetAnchor!.index,9);
    expect(restored.timeZoneSettings.encode(),settings.encode());
    expect(restored.withEndpoint(ChartAnchorEndpoint.offset,const ChartAnchor(10,115))
      .timeZoneSettings.encode(),settings.encode());
    expect(restored.withCoordinates(first:restored.start,last:restored.end,revealedCount:20),isNull);
    final old=ChartTimeZoneSettings.decode({'levels':null,'fill':false,'opacity':.12});
    expect(old.isDefault,isTrue);
  });
  test('resistance settings survive timestamp restoration and coordinate edits',(){
    const style=ChartResistanceSettings(levels:[.25,.5,1],timeLevels:[.33,.66],reverse:true,showTrendLine:false,fullCircle:true);
    for(final tool in [ChartDrawingTool.fibResistanceFan,ChartDrawingTool.fibResistanceArcs,ChartDrawingTool.fibCircles]){
      final pattern=ChartPattern(tool:tool,start:const ChartAnchor(1,100),end:const ChartAnchor(5,120),resistanceSettings:style);
      final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[pattern],<ChartShortPosition>[],<ChartPriceRectangle>[]),times,scope:scope);
      final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
      for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6),
        next.styled(colorValue:0xFF123456),next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
        next.withAnchors(first:const ChartAnchor(2,105),last:next.end)]){
        expect(edited.resistanceSettings.encode(),style.encode());
      }
    }
    expect(ChartResistanceSettings.parse('1,1'),isNull);
    expect(ChartResistanceSettings.parse('-1'),isNull);
    expect(()=>ChartResistanceSettings.decode({...style.encode(),'levels':[1,1]}),throwsFormatException);
  });
  test('drawing stroke styles persist through edits and legacy defaults stay compatible',(){
    const pattern=ChartPattern(tool:ChartDrawingTool.pitchfork,start:ChartAnchor(1,100),
      end:ChartAnchor(5,120),offsetAnchor:ChartAnchor(8,110),
      strokeStyle:ChartStrokeStyle.dashed,strokeOpacity:.45);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[pattern],<ChartShortPosition>[],<ChartPriceRectangle>[]),times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6,offsetIndex:9),
      next.styled(colorValue:0xFF123456),next.withPitchforkTool(ChartDrawingTool.schiffPitchfork)!,
      next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
      next.withAnchors(first:const ChartAnchor(2,105),last:next.end,third:next.offsetAnchor)]){
      expect(edited.strokeStyle,ChartStrokeStyle.dashed);expect(edited.strokeOpacity,.45);
    }
    final defaultPattern=pattern.styled(strokeStyle:ChartStrokeStyle.solid,strokeOpacity:1);
    final legacy=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[defaultPattern],<ChartShortPosition>[],<ChartPriceRectangle>[]),times,scope:scope);
    expect(legacy, isNot(contains('strokeStyle')));expect(legacy,isNot(contains('strokeOpacity')));
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['strokeOpacity']=2;
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
    bad['patterns'][0]['strokeOpacity']=.5;bad['patterns'][0]['strokeStyle']='unknown';
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });
  test('hidden anchored drawings remain stored and obey replay cutoff',(){
    const p=ChartPattern(tool:ChartDrawingTool.pitchfork,start:ChartAnchor(1,100),
      end:ChartAnchor(5,120),offsetAnchor:ChartAnchor(8,110),
      strokeStyle:ChartStrokeStyle.dashed,hidden:true);
    expect(p.visibleAt(9),isTrue);expect(p.renderedAt(9),isFalse);
    expect(p.styled(hidden:false).renderedAt(8),isFalse);
    expect(p.styled(hidden:false).renderedAt(9),isTrue);
    final raw=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[p],<ChartShortPosition>[],<ChartPriceRectangle>[]),times,scope:scope);
    final next=ChartDrawingWorkspace.decode(raw,times,scope:scope).$2.single;
    for(final edited in [next.shifted(2),next.moved(2,3),next.reanchored(2,6,offsetIndex:9),
      next.styled(colorValue:0xFF123456),next.withPitchforkTool(ChartDrawingTool.schiffPitchfork)!,
      next.withEndpoint(ChartAnchorEndpoint.start,const ChartAnchor(2,105)),
      next.withAnchors(first:const ChartAnchor(2,105),last:next.end,third:next.offsetAnchor)]){
      expect(edited.hidden,isTrue);expect(edited.strokeStyle,ChartStrokeStyle.dashed);
    }
    final visible=next.styled(hidden:false);
    final legacy=ChartDrawingWorkspace.encode((<ChartHorizontalLevel>[],[visible],<ChartShortPosition>[],<ChartPriceRectangle>[]),times,scope:scope);
    expect(legacy,isNot(contains('"hidden"')));
    final bad=jsonDecode(raw) as Map<String,dynamic>;
    bad['patterns'][0]['hidden']='true';
    expect(()=>ChartDrawingWorkspace.decode(jsonEncode(bad),times,scope:scope),throwsFormatException);
  });
  test('roundtrip all drawing families exactly, even after prepending old history', () {
    final raw = ChartDrawingWorkspace.encode(snapshot, times, scope: scope);
    final newTimes = [times.first - 120000, times.first - 60000, ...times,
      times.last + 60000];
    final restored = ChartDrawingWorkspace.decode(raw, newTimes, scope: scope);
    expect(ChartDrawingWorkspace.count(restored), 7);
    expect(restored.$1, snapshot.$1);
    expect(restored.$2.first.start.index, 3);
    expect(restored.$2.first.offsetAnchor!.index, 11);
    expect(restored.$2.first.colorValue, 0xFF123456);
    expect(restored.$2.first.showLabels, isFalse);
    expect(restored.$3.first.startIndex, 7);
    expect(restored.$3.first.entry, 1933.123456789);
    expect(restored.$3.first.isLong, isTrue);
    expect(restored.$3.last.isLong, isFalse);
    expect(restored.$4.first.endIndex, 14);
    expect(restored.$4.first.strokeWidth, 2.5);
    expect(ChartDrawingWorkspace.encode(restored, newTimes, scope: scope), raw);
  });

  test('a missing timestamp prevents partial restore instead of nearest-bar guesses', () {
    final raw = ChartDrawingWorkspace.encode(snapshot, times, scope: scope);
    final gap = [...times]..removeAt(8);
    expect(() => ChartDrawingWorkspace.decode(raw, gap, scope: scope),
      throwsA(isA<MissingDrawingTimestamp>().having((e) => e.timestamp, 'timestamp', times[8])));
    expect(() => ChartDrawingWorkspace.decode(raw, times.take(5).toList(), scope: scope),
      throwsA(isA<MissingDrawingTimestamp>()));
    expect(() => ChartDrawingWorkspace.decode(raw, [times[0], ...times], scope: scope),
      throwsFormatException);
    expect(() => ChartDrawingWorkspace.decode(raw, times.reversed.toList(), scope: scope),
      throwsFormatException);
  });

  test('scope distinguishes account, timeframe, symbol and provider', () {
    final raw = ChartDrawingWorkspace.encode(snapshot, times, scope: scope);
    for (final other in [
      ChartDrawingWorkspace.storageKey(provider: 'ctrader', symbol: 'XAUUSD',
        timeframe: '1m', account: 'other'),
      ChartDrawingWorkspace.storageKey(provider: 'ctrader', symbol: 'XAUUSD',
        timeframe: '3m', account: 'test-account'),
      ChartDrawingWorkspace.storageKey(provider: 'ctrader', symbol: 'EURUSD',
        timeframe: '1m', account: 'test-account'),
      ChartDrawingWorkspace.storageKey(provider: 'binance', symbol: 'XAUUSD',
        timeframe: '1m'),
    ]) {
      expect(other, isNot(scope));
      expect(() => ChartDrawingWorkspace.decode(raw, times, scope: other),
        throwsFormatException);
    }
    expect(ChartDrawingWorkspace.storageKey(provider: 'binance', symbol: 'BTCUSDT',
      timeframe: '1m', account: 'other'),
      ChartDrawingWorkspace.storageKey(provider: 'binance', symbol: 'BTCUSDT', timeframe: '1m'));
    expect(() => ChartDrawingWorkspace.storageKey(provider: 'ctrader',
      symbol: 'XAUUSD', timeframe: '1m'), throwsArgumentError);
  });

  test('invalid serialized tools, direction, styles and bounds cannot mutate drawings', () {
    final raw = ChartDrawingWorkspace.encode(snapshot, times, scope: scope);
    void corrupt(void Function(Map<String, dynamic>) change) {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      change(decoded);
      expect(() => ChartDrawingWorkspace.decode(jsonEncode(decoded), times, scope: scope),
        throwsFormatException);
    }
    corrupt((d) => d['version'] = 9);
    corrupt((d) => d['patterns'][0]['tool'] = 'unknown');
    corrupt((d) => d['patterns'][0].remove('offset'));
    corrupt((d) => d['patterns'][0]['width'] = -1);
    corrupt((d) => d['patterns'][1]['end'][1] = 123);
    corrupt((d) => d['positions'][0]['long'] = false);
    corrupt((d) => d['rectangles'][0]['lower'] = 9999);
    corrupt((d) => d['levels'] = List.filled(501, 100));
    expect(() => ChartDrawingWorkspace.decode('{invalid', times, scope: scope),
      throwsFormatException);
  });

  test('undo/redo snapshot shift preserves all prices and original identity', () {
    final shifted = ChartDrawingWorkspace.shifted(snapshot, 123);
    expect(shifted.$1, snapshot.$1);
    expect(shifted.$2.first.start.index, 124);
    expect(shifted.$2.first.offsetAnchor!.index, 132);
    expect(shifted.$3.first.startIndex, 128);
    expect(shifted.$3.first.entry, snapshot.$3.first.entry);
    expect(shifted.$4.first.startIndex, 127);
    expect(snapshot.$2.first.start.index, 1);
    expect(snapshot.$3.first.startIndex, 5);
  });

  test('nonuniform Range mapping preserves complete snapshots and stops at ambiguous edits', () {
    int? resolve(ChartAnchor a) => a.index == 8 ? null : a.index * 2 + 1;
    final empty = (<ChartHorizontalLevel>[], <ChartPattern>[], <ChartShortPosition>[], <ChartPriceRectangle>[]);
    final levelsOnly = (<ChartHorizontalLevel>[(price: 100, hidden: true)], <ChartPattern>[], <ChartShortPosition>[], <ChartPriceRectangle>[]);
    expect(ChartDrawingWorkspace.remap(snapshot, resolve), isNull);
    final remapped = ChartDrawingWorkspace.remap(snapshot, (a) => a.index * 2 + 1)!;
    expect(remapped.$2.first.start.index, 3);
    expect(remapped.$2.first.end.index, 17);
    expect(remapped.$2.first.offsetAnchor!.index, 19);
    expect(remapped.$2.first.offsetAnchor!.price, 1935);
    expect(remapped.$3.first.entry, snapshot.$3.first.entry);
    expect(remapped.$3.first.isLong, isTrue);
    expect(remapped.$4.first.endIndex, 25);
    final tail = ChartDrawingWorkspace.remapStack([empty, snapshot, levelsOnly], resolve);
    expect(tail.length, 1);
    expect(tail.single.$1, [(price: 100.0, hidden: true)]);
    expect(ChartDrawingWorkspace.remapStack([empty, snapshot], resolve), isEmpty);
    expect(ChartDrawingWorkspace.remap(snapshot, (_) => 2), isNull,
      reason: 'A rectangle cannot collapse onto a single bar.');
  });

  test('focus source index keeps zoom and centers real historical candle', () {
    const v = ChartViewport(barWidth: 10, rightMarginBars: 4);
    final next = v.focusBar(index: 100, candleCount: 500, plotWidth: 300);
    expect(next.barWidth, v.barWidth);
    expect(next.rightMarginBars, 4);
    expect(next.chartX(index: 100, candleCount: 500, plotWidth: 300), 150);
    expect(v.focusBar(index: 500, candleCount: 500, plotWidth: 300), same(v));
  });

  test('magnet uses real 12 pixel tolerance at linear/log/inverted scales', () {
    for (final scale in [
      const ChartPriceScale(10, 1000, 400),
      const ChartPriceScale(10, 1000, 400, logarithmic: true),
      const ChartPriceScale(10, 1000, 400, logarithmic: true, inverted: true),
    ]) {
      final y = scale.y(100);
      final near = scale.price(y + 11), far = scale.price(y + 13);
      double snap(double price, ChartMagnetMode mode) =>
        snapDrawingPriceByProjection(requestedPrice: price,
          ohlc: [100, double.nan], mode: mode, projectY: scale.y,
          weakPixelTolerance: 12);
      expect(snap(near, ChartMagnetMode.weak), 100);
      expect(snap(far, ChartMagnetMode.weak), far);
      expect(snap(far, ChartMagnetMode.strong), 100);
      expect(snap(near, ChartMagnetMode.off), near);
    }
  });
}
