import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_indicator_library.dart';
String comment(int length)=>'// '+List<String>.filled(length-3,'x').join();
void main(){
  test('original 443-line AHV10 source saves and round-trips without enabling unsupported strategy',(){
    final original=File('test/fixtures/pine/ahv10.pine').readAsStringSync();
    expect(original.length,30435);
    expect(original.length,greaterThan(15000));
    final script=ChartSavedIndicatorScript(id:'script-original',name:'Original reference',source:original);
    const empty=ChartIndicatorLibraryState();
    final saved=empty.saveScript(script);
    expect(saved.scripts.single.source,original);
    expect(saved.active,isEmpty);
    final restored=ChartIndicatorLibraryState.decode(saved.encode());
    expect(restored.scripts.single.source,original);
    expect(restored.active,isEmpty);
    expect(restored.toggleActive(script.id).active,isEmpty);
    expect(File('test/fixtures/pine/ahv10.pine').readAsStringSync(),original);
  });
  test('oversize or aggregate save/update rejected without destroying previously saved source',(){
    const empty=ChartIndicatorLibraryState();
    final oversize=ChartSavedIndicatorScript(id:'script-oversize',name:'Oversize',source:comment(60001));
    expect(identical(empty.saveScript(oversize),empty),isTrue);
    var state=empty;
    for(var i=0;i<7;i++){
      final next=state.saveScript(ChartSavedIndicatorScript(id:'script-$i',name:'Draft $i',source:comment(60000)));
      expect(identical(next,state),isFalse);state=next;
    }
    state=state.saveScript(ChartSavedIndicatorScript(id:'script-7',name:'Draft 7',source:comment(59000)));
    expect(state.scripts.length,8);
    final before=state.encode();
    expect(before.length,lessThan(ChartIndicatorLibraryState.maxEncodedLength));
    expect(identical(state.updateScript(id:'script-7',name:'Draft 7',source:comment(60000)),state),isTrue);
    expect(identical(state.saveScript(ChartSavedIndicatorScript(id:'script-overflow',name:'Overflow',source:comment(2000))),state),isTrue);
    expect(state.encode(),before);
    final restored=ChartIndicatorLibraryState.decode(before);
    expect(restored.scripts.map((s)=>s.source.length).toList(),[for(var i=0;i<7;i++)60000,59000]);
  });
}
