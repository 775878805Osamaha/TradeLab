import 'dart:ui';
import 'package:flutter/material.dart' show MaterialApp, FilledButton, Key, TextButton, Text, Builder, Scaffold, showDialog;
import 'package:tradelab_flutter/chart/chart_drawing_coordinates.dart';
import 'package:tradelab_flutter/chart/chart_short_position.dart';
import 'package:tradelab_flutter/chart/chart_line_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';

void main() {
  test('the object tree has Arabic names for drawing tools', () {
    expect(ChartDrawingTool.trendLine.arabicLabel, 'خط اتجاه');
    expect(ChartDrawingTool.fibonacciExtension.arabicLabel, 'امتداد فيبوناتشي');
    expect(ChartDrawingTool.values.every((tool) =>
        tool.arabicLabel.contains(RegExp(r'[؀-ۿ]'))), isTrue);
  });

  test('replacing drawing anchors keeps custom fib style for drag and exact edits', () {
    final custom = ChartFibSettings.parse('0,.382,1,1.618',
      reverse: true, extendLeft: true, extendRight: false)!;
    final original = ChartPattern(tool: ChartDrawingTool.fibonacciExtension,
      start: const ChartAnchor(2,100), end: const ChartAnchor(6,120),
      offsetAnchor: const ChartAnchor(8,110), colorValue: 0xFF123456,
      strokeWidth: 3, showLabels: false, fibSettings: custom);
    final drag = original.withAnchors(first: const ChartAnchor(4,105),
      last: const ChartAnchor(8,125), third: const ChartAnchor(10,115));
    final numeric = drag.withAnchors(first: const ChartAnchor(4,106.125),
      last: const ChartAnchor(8,129.5), third: const ChartAnchor(10,115));
    for (final edited in [drag,numeric]) {
      expect(edited.fibSettings, same(custom));
      expect(edited.ratios, [0,.382,1,1.618]);
      expect(edited.fibSettings.bounds(20,80,300), (0.0,80.0));
      expect(edited.colorValue, original.colorValue);
      expect(edited.strokeWidth, 3);
      expect(edited.showLabels, isFalse);
      expect(edited.fibonacciPrice(1), 115);
      expect(edited.visibleAt(10), isFalse);
      expect(edited.visibleAt(11), isTrue);
    }
    expect(original.start.price, 100);
    const single = ChartPattern(tool: ChartDrawingTool.verticalLine,
      start: ChartAnchor(1,100), end: ChartAnchor(1,100));
    final moved = single.withAnchors(first: const ChartAnchor(3,105),
      last: const ChartAnchor(4,110));
    expect(moved.start, same(moved.end));
  });

  test('custom Fibonacci levels validate and survive all anchor operations',(){
    const p=ChartPattern(tool:ChartDrawingTool.fibonacci,start:ChartAnchor(1,100),end:ChartAnchor(5,120));
    final settings=ChartFibSettings.parse('0, .5, 1, 1.618',reverse:true,extendLeft:true,extendRight:false)!;
    final a=p.styled(fibSettings:settings);
    expect(a.ratios,[0,.5,1,1.618]);
    expect(a.fibonacciPrice(0),120);
    expect(a.fibonacciPrice(1),100);
    expect(a.fibSettings.bounds(20,80,300),(0.0,80.0));
    for(final b in [a.shifted(20),a.moved(1,5),a.reanchored(2,6),
      a.withEndpoint(ChartAnchorEndpoint.end,const ChartAnchor(6,130)),a.styled(strokeWidth:2),
      a.withCoordinates(first:a.start,last:a.end,revealedCount:20)!]){
      expect(b.fibSettings,same(settings));
    }
    for(final bad in ['', '0,0', 'NaN', 'Infinity', '21']){
      expect(ChartFibSettings.parse(bad,reverse:false,extendLeft:false,extendRight:true),isNull);
    }
  });
  testWidgets('coordinate editor rejects future bars and applies exact prices atomically',(tester)async{
    const before=ChartPattern(tool:ChartDrawingTool.modifiedSchiffPitchfork,
      start:ChartAnchor(1,100),end:ChartAnchor(3,110),offsetAnchor:ChartAnchor(4,105),
      colorValue:0xFF123456);
    ChartPattern? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(onPressed:()async{
        result=await showDialog<ChartPattern>(context:context,builder:(_)=>
          const ChartDrawingCoordinates(pattern:before,revealedCount:10));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final index=find.byKey(const Key('drawing-coordinate-index-0'));
    final price=find.byKey(const Key('drawing-coordinate-price-0'));
    final apply=find.byKey(const Key('drawing-coordinate-apply'));
    await tester.enterText(index,'11');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(index,'5');
    await tester.enterText(price,'101.12345');await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(result!.start.index,4);
    expect(result!.start.price,101.12345);
    expect(result!.offsetAnchor!.index,4);
    expect(result!.colorValue,before.colorValue);
    expect(before.start.index,1);
    expect(tester.takeException(),isNull);
  });
  test('coordinate validation rejects hidden source bars and preserves one-anchor semantics',(){
    const a=ChartPattern(tool:ChartDrawingTool.verticalLine,start:ChartAnchor(1,100),end:ChartAnchor(1,100));
    const b=ChartAnchor(4,103);
    expect(a.withCoordinates(first:b,last:b,revealedCount:4),isNull);
    final next=a.withCoordinates(first:b,last:b,revealedCount:5)!;
    expect(next.start,same(next.end));
    expect(next.start.price,103);
  });
  test('long and short drawings share valid risk/reward geometry without orders', () {
    const long = ChartShortPosition(startIndex: 8, endIndex: 20,
      entry: 100, stop: 95, target: 115, isLong: true);
    const short = ChartShortPosition(startIndex: 8, endIndex: 20,
      entry: 100, stop: 105, target: 85);
    for (final item in [long, short]) {
      expect(item.risk, 5);
      expect(item.reward, 15);
      expect(item.rewardRisk, 3);
      expect(item.riskPercent, 5);
      expect(item.rewardPercent, 15);
      expect(item.shifted(100).isLong, item.isLong);
      expect(item.reanchored(6, 30).isLong, item.isLong);
      expect(item.moved(2, 10).isLong, item.isLong);
      expect(item.visibleAt(20), isFalse);
      expect(item.visibleAt(21), isTrue);
    }
    expect(long.edited(stop: 101), isNull);
    expect(long.edited(target: 99), isNull);
    expect(long.edited(stop: 96)!.isLong, isTrue);
    expect(short.edited(stop: 99), isNull);
    expect(short.edited(target: 101), isNull);
  });

  test('cross line projects a single source anchor to both plot edges', () {
    const point = Offset(75, 40);
    final strokes = ChartLineGeometry.strokes(tool: ChartDrawingTool.crossLine,
      start: point, end: point, bounds: const Rect.fromLTWH(0, 0, 200, 100));
    expect(strokes.length, 2);
    expect(strokes[0].start, const Offset(75, 0));
    expect(strokes[0].end, const Offset(75, 100));
    expect(strokes[1].start, const Offset(0, 40));
    expect(strokes[1].end, const Offset(200, 40));
    expect(ChartLineGeometry.distanceToStroke(const Offset(78, 80), strokes[0]), 3);
    const original = ChartPattern(tool: ChartDrawingTool.crossLine,
      start: ChartAnchor(10, 100), end: ChartAnchor(10, 100));
    const anchor = ChartAnchor(15, 110);
    final changed = original.withEndpoint(ChartAnchorEndpoint.start, anchor);
    expect(changed.start, same(anchor));
    expect(changed.end, same(anchor));
  });

  test('three-point Fibonacci extension uses only the projected past anchors', () {
    const up = ChartPattern(tool: ChartDrawingTool.fibonacciExtension,
      start: ChartAnchor(10, 100), end: ChartAnchor(20, 120),
      offsetAnchor: ChartAnchor(30, 110));
    const down = ChartPattern(tool: ChartDrawingTool.fibonacciExtension,
      start: ChartAnchor(10, 120), end: ChartAnchor(20, 100),
      offsetAnchor: ChartAnchor(30, 110));
    expect(up.tool.threeAnchors, isTrue);
    expect(up.visibleAt(30), isFalse);
    expect(up.visibleAt(31), isTrue);
    expect(up.fibonacciPrice(0), 110);
    expect(up.fibonacciPrice(1), 130);
    expect(up.fibonacciPrice(1.618), closeTo(142.36, 1e-9));
    expect(down.fibonacciPrice(1.618), closeTo(77.64, 1e-9));
    expect(up.ratios, contains(4.236));
    final edited = up.withEndpoint(ChartAnchorEndpoint.offset, const ChartAnchor(32, 115));
    expect(edited.fibonacciPrice(1), 135);
    expect(edited.shifted(100).offsetAnchor!.index, 132);
  });

  test('information line measures source prices and exact candle distance', () {
    const line = ChartPattern(tool: ChartDrawingTool.infoLine,
      start: ChartAnchor(4, 100), end: ChartAnchor(14, 85));
    expect(line.priceChange, -15);
    expect(line.percentChange, -15);
    expect(line.barsBetween, 10);
    expect(line.shifted(100).barsBetween, 10);
    expect(line.shifted(100).priceChange, -15);
  });

  test('older pages preserve the same market-price drawing anchors', () {
    const drawing = ChartPattern(
      tool: ChartDrawingTool.trendLine,
      start: ChartAnchor(12, 4050.25),
      end: ChartAnchor(24, 4091.75),
    );
    final shifted = drawing.shifted(1000);
    expect(shifted.start.index, 1012);
    expect(shifted.end.index, 1024);
    expect(shifted.start.price, 4050.25);
    expect(shifted.end.price, 4091.75);
  });

  test('Fibonacci derives levels only from selected past prices', () {
    const drawing = ChartPattern(
      tool: ChartDrawingTool.fibonacci,
      start: ChartAnchor(10, 4000),
      end: ChartAnchor(20, 4100),
    );
    expect(drawing.fibonacciPrice(0), 4000);
    expect(drawing.fibonacciPrice(.5), 4050);
    expect(drawing.fibonacciPrice(1), 4100);
  });

  test('Replay does not reveal a drawing anchored to future bars', () {
    const drawing = ChartPattern(
      tool: ChartDrawingTool.trendLine,
      start: ChartAnchor(16, 4020),
      end: ChartAnchor(40, 4070),
    );
    expect(drawing.visibleAt(20), isFalse);
    expect(drawing.visibleAt(40), isFalse);
    expect(drawing.visibleAt(41), isTrue);
  });

  test('moving and styling drawings preserve the original object', () {
    const first = ChartPattern(
      tool: ChartDrawingTool.trendLine,
      start: ChartAnchor(4, 12.5),
      end: ChartAnchor(8, 14.5),
    );
    final edited = first.moved(2, 1.5).styled(
      colorValue: 0xFFE34A4A, strokeWidth: 3,
    );
    expect(edited.start.index, 6);
    expect(edited.start.price, 14);
    expect(edited.end.index, 10);
    expect(edited.end.price, 16);
    expect(edited.strokeWidth, 3);
    expect(edited.colorValue, 0xFFE34A4A);
    expect(first.start.price, 12.5);
  });

  test('rebasing a drawing preserves historical prices and style', () {
    const original = ChartPattern(
      tool: ChartDrawingTool.fibonacci,
      start: ChartAnchor(5, 4011.25),
      end: ChartAnchor(12, 4045.5),
      colorValue: 0xFFE8A426,
      strokeWidth: 2.5,
      showLabels: false,
    );
    final rebased = original.reanchored(22, 37);
    expect(rebased.start.index, 22);
    expect(rebased.end.index, 37);
    expect(rebased.start.price, 4011.25);
    expect(rebased.end.price, 4045.5);
    expect(rebased.colorValue, 0xFFE8A426);
    expect(rebased.strokeWidth, 2.5);
    expect(rebased.showLabels, false);
  });

  test('weak OHLC magnet only snaps nearby, strong snaps any price', () {
    const prices = [4010.0, 4020.0, 4000.0, 4012.0];
    expect(snapDrawingPrice(requestedPrice: 4011.7, ohlc: prices,
      mode: ChartMagnetMode.off, weakPriceTolerance: 1), 4011.7);
    expect(snapDrawingPrice(requestedPrice: 4011.7, ohlc: prices,
      mode: ChartMagnetMode.weak, weakPriceTolerance: 1), 4012);
    expect(snapDrawingPrice(requestedPrice: 4017, ohlc: prices,
      mode: ChartMagnetMode.weak, weakPriceTolerance: 1), 4017);
    expect(snapDrawingPrice(requestedPrice: 4017, ohlc: prices,
      mode: ChartMagnetMode.strong, weakPriceTolerance: 1), 4020);
  });

  test('dragging one trend/Fibonacci handle preserves its opposite anchor', () {
    const pattern = ChartPattern(
      tool: ChartDrawingTool.fibonacci,
      start: ChartAnchor(12, 4010),
      end: ChartAnchor(24, 4060),
      colorValue: 0xFF26A69A,
      showLabels: false,
    );
    final movedStart = pattern.withEndpoint(
        ChartAnchorEndpoint.start, const ChartAnchor(7, 4035));
    expect(movedStart.start.index, 7);
    expect(movedStart.start.price, 4035);
    expect(movedStart.end.index, 24);
    expect(movedStart.end.price, 4060);
    expect(movedStart.fibonacciPrice(.5), 4047.5);
    expect(movedStart.colorValue, pattern.colorValue);
    expect(movedStart.showLabels, false);

    final movedEnd = movedStart.withEndpoint(
        ChartAnchorEndpoint.end, const ChartAnchor(30, 4050));
    expect(movedEnd.start.index, 7);
    expect(movedEnd.start.price, 4035);
    expect(movedEnd.end.index, 30);
    expect(movedEnd.end.price, 4050);
    expect(pattern.end.index, 24);
  });

  test('parallel channel keeps its third market anchor through history changes', () {
    const channel = ChartPattern(
      tool: ChartDrawingTool.parallelChannel,
      start: ChartAnchor(10, 4050),
      end: ChartAnchor(20, 4060),
      offsetAnchor: ChartAnchor(15, 4070),
    );
    expect(channel.visibleAt(15), isFalse);
    expect(channel.visibleAt(21), isTrue);
    final shifted = channel.shifted(100);
    expect(shifted.offsetAnchor!.index, 115);
    expect(shifted.offsetAnchor!.price, 4070);
    final changed = shifted.withEndpoint(
        ChartAnchorEndpoint.offset, const ChartAnchor(130, 4080));
    expect(changed.start.index, 110);
    expect(changed.end.index, 120);
    expect(changed.offsetAnchor!.index, 130);
    expect(changed.offsetAnchor!.price, 4080);
    final dragged = changed.moved(-5, -10);
    expect(dragged.start.index, 105);
    expect(dragged.end.index, 115);
    expect(dragged.offsetAnchor!.index, 125);
    expect(dragged.offsetAnchor!.price, 4070);
    final rebased = dragged.reanchored(12, 24, offsetIndex: 19);
    expect(rebased.offsetAnchor!.index, 19);
    expect(rebased.offsetAnchor!.price, 4070);
  });

  test('one-anchor vertical lines move their only handle as a unit', () {
    const vertical = ChartPattern(
      tool: ChartDrawingTool.verticalLine,
      start: ChartAnchor(8, 4040),
      end: ChartAnchor(8, 4040),
    );
    final moved = vertical.withEndpoint(
        ChartAnchorEndpoint.start, const ChartAnchor(22, 4080));
    expect(moved.start.index, 22);
    expect(moved.end.index, 22);
    expect(moved.start.price, 4080);
    expect(moved.end.price, 4080);
  });
}
