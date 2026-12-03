import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'pine_security_real_reference_test.dart' as fixture;

void main(){
  test('AHV10 unchanged explicit general route capability probe, not trade parity',(){
    final source=File('test/fixtures/pine/ahv10.pine').readAsStringSync();
    final rows=const LineSplitter().convert(File(fixture.file).readAsStringSync()).skip(1)
      .map((line)=>fixture.Row(line.substring(line.indexOf(',')+1).split('|'))).toList();
    expect(rows.length,5385);
    final byTime={for(final r in rows)r.open:r};
    final context=PineExecutionContext(ticker:'GOLD',tickerId:fixture.source,symbolType:'cfd',
      minTick:0.001,timeframePeriod:'60',isStandard:true,rightVisibleBarTime:rows.last.open,
      sessionCalendar:fixture.calendar(),
      exchangeOffsetsByOpenTime:{for(final r in rows)r.open:fixture.nyOffset(r.open)},
      externalLookup:(symbol,tf,stamp,through){
        final r=byTime[stamp];
        if(symbol!=fixture.external||tf!='60'||r==null||r.close!=through)return null;
        return PineExternalBar(r.ext);
      });
    // Only a capability probe: qty/point value and symbol type are provisional,
    // NOT verified owner Properties. Never publish trade outputs from this probe.
    try {
      final program=PineV6LanguageProgram.compile(source,preferGeneral:true,context:context,
        brokerConfig:const PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:0.001,processOnClose:true,verifiedFractionalExitCrossing:true),
        enableDisplay:true);
      print('AHV10_OPT_IN_COMPILE success');
      // Finite test-only ceiling for this fixed historical fixture. Production defaults stay unchanged.
      final instance=program.newInstance(limits:const PineRuntimeLimits(maxSteps:25000000));
      try{
        for(var i=0;i<rows.length;i++){
          try{instance.advance(rows[i].bar);}
          on PineRuntimeException catch(e){
            print('AHV10_OPT_IN_FIRST_FAIL '+jsonEncode({'row':i,'time':rows[i].open,'completedBeforeFailure':i,'code':e.code,'message':e.message}));
            rethrow;
          }
        }
        expect(instance.completedBars,rows.length,reason:'All reference candles must execute');
        print('AHV10_OPT_IN_RUN '+jsonEncode({'completed':instance.completedBars,'steps':instance.budget.steps,'storedValues':instance.budget.storedValues,'status':'capability_only_unverified_properties'}));
      }finally{instance.close();}
    }on PineRuntimeException catch(e){
      print('AHV10_OPT_IN_BLOCKER '+jsonEncode({'code':e.code,'message':e.message,'properties':'unverified'}));
      rethrow;
    }
  });
}
