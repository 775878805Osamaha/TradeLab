import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_structure.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_structure_view.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const epoch=1735689600000;
PineChartCandle _bar(int i,{bool confirmed=true,double? p,double? v}) {
  final x=p??(100+(i%16-8).abs()*2+i~/20).toDouble();
  return PineChartCandle(TradeCandle(x,x+2,x-2,x+i%3-1,
    sourceVolume:v??(50+i%7).toDouble()),epoch+i*180000,epoch+(i+1)*180000,
    confirmed:confirmed);
}

void main(){
  final bars=List.generate(160,(i)=>_bar(i));
  test('closed frames match the independent Python and Node reference packet',(){
    // quant_lab/ep40_structure_reference.py, fixed synthetic sawtooth and gaps.
    final s=Ep40Structure.at(bars,159);
    expect(s.base!.atr,closeTo(4.292686738963227,1e-10));
    expect(s.base!.ema,closeTo(115.13161621016827,1e-10));
    expect(s.base!.rsi,closeTo(61.37505737516581,1e-10));
    expect(s.slow!.atr,closeTo(11.120749768730665,1e-10));
    expect(s.slow!.ema,closeTo(114.15415296680035,1e-10));
    expect(s.slow!.rsi,closeTo(54.39160281090805,1e-10));
    expect(s.rvol,closeTo(1.0396975425330812,1e-10));
    expect(s.events.where((e)=>e.kind==Ep40EventType.imbalance).length,5);
    expect(s.events.where((e)=>e.kind==Ep40EventType.change).length,29);
    expect(s.events.where((e)=>e.kind==Ep40EventType.sweep).length,4);
    expect(s.events.where((e)=>e.kind==Ep40EventType.block),isEmpty);
    expect(s.pivot,(top:false,price:105.0,index:152,merged:152,known:153));
    expect(s.swing!.start.price,lessThan(s.swing!.end.price));
    expect(s.swing!.confirmed,lessThanOrEqualTo(159));
    expect(s.levels.map((v)=>v.edge),[123,105]);
    for(final level in s.levels){
      final sign=level.up?1:-1;
      expect(level.trigger-level.stop,closeTo(sign*s.base!.atr,1e-10));
      expect(level.target2-level.trigger,closeTo(sign*2.5*s.base!.atr,1e-10));
    }
  });
  test('every revealed prefix is stable against data appended after the cursor',(){
    final more=[...bars,_bar(160,confirmed:false),_bar(161,p:99999)];
    for(var n=2;n<160;n++) {
      final a=Ep40Structure.at(bars.take(n+1).toList(),n);
      final b=Ep40Structure.at(more,n);
      expect((a.pivot,a.swing,a.base,a.slow,a.rvol,a.anchor,a.vwap),
          (b.pivot,b.swing,b.base,b.slow,b.rvol,b.anchor,b.vwap));
      expect(a.events,b.events);
      expect(a.levels,b.levels);
      expect(a.events.every((e)=>e.at<=n && e.origin<=e.at),isTrue);
      if (a.slow!=null) {
        expect(a.slow!.at,epoch+((n+1)~/5)*900000);
      }
    }
    expect(()=>Ep40Structure.at(more,160),throwsFormatException);
    expect(()=>Ep40Structure.at([...bars]..removeAt(14),158),throwsFormatException);
    expect(Ep40Structure.at(bars,143).slow,isNull);
    expect(Ep40Structure.at(bars,144).slow,isNotNull);
  });
  test('breakout AVWAP resets at a zero-volume bar and does not project backwards',(){
    final data=[...bars,_bar(160,p:151,v:4),_bar(161,p:150,v:5),_bar(162,p:150,v:0)];
    final a=Ep40Structure.at(data,160);
    expect(a.anchor,160);
    expect(a.vwap,closeTo(151,1e-10));
    expect(a.levels.any((v)=>v.up),isFalse);
    final b=Ep40Structure.at(data,161);
    expect(b.vwap,closeTo((4*151+5*(150+1/3))/9,1e-10));
    final c=Ep40Structure.at(data,162);
    expect(c.vwap,isNull);
    expect(c.rvol,isNull);
    expect(c.anchor,isNull);
  });

  for(final ar in [true,false]) {
    testWidgets('small-screen confirmed horizon and rewind ${ar?"ar":"en"}',(tester) async {
      tester.view.physicalSize=const Size(320,680);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        supportedLocales:const [Locale('ar'),Locale('en')],
        locale:Locale(ar?'ar':'en'),
        localizationsDelegates:GlobalMaterialLocalizations.delegates,
        home:Scaffold(body:SingleChildScrollView(
            child:Ep40StructureView(bars:bars)))));
      await tester.tap(find.byKey(const Key('ep40-structure')));
      await tester.pumpAndSettle();
      expect(find.textContaining('08:00 UTC'),findsOneWidget);
      expect(find.byKey(const Key('ep40-structure-agreement')),findsOneWidget);
      await tester.tap(find.byKey(const Key('ep40-structure-back')));
      await tester.pumpAndSettle();
      expect(find.textContaining('07:57 UTC'),findsOneWidget);
      expect(find.textContaining('08:00 UTC'),findsNothing);
      expect(tester.takeException(),isNull);
    });
  }
}
