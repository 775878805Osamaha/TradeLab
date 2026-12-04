import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/reference_parity_lab.dart';

void main(){
  late List<String> files;
  setUpAll(()=>files=[labV2,labSecurity,labSignals,labSource].map((p)=>File(p).readAsStringSync()).toList());
  LabResult run(int cutoff,bool experimental)=>runReferenceLab(LabInput(files[0],files[1],files[2],files[3],cutoff,experimental));
  test('offline reference lab strict mode exposes real blocker without leaking rejected candle',(){
    final r=run(32,false);
    expect(r.completed,31);
    expect(r.blocker,contains('broker_exit_tick'));
    expect(r.bars.length,31);
    expect(r.directions.length,31);
    expect(r.trades,isEmpty);
    expect(r.differences,isEmpty);
    expect(r.expected,0);
  });
  test('experimental reference mode on-close runs beyond strict blocker, no future bars',(){
    final r=run(100,true);
    expect(r.blocker,isNull);
    expect(r.completed,100);
    expect(r.bars.length,100);
    expect(r.directions.length,100);
    expect(r.stops.length,100);
    expect(r.targets.length,100);
    expect(r.directions[31],1);
    expect(r.stops[31],closeTo(4400.282222555164,.001));
    expect(r.targets[31],4471.76);
    expect(r.trades.every((t)=>t.entryBar<100&&t.exitBar<100),isTrue);
  });
  test('asset corruption or invalid cutoff fails rather than inventing market data',(){
    expect(()=>run(0,false),throwsFormatException);
    expect(()=>run(labCount+1,false),throwsFormatException);
    expect(()=>runReferenceLab(LabInput(files[0]+'x',files[1],files[2],files[3],31,false)),throwsFormatException);
  });
}
