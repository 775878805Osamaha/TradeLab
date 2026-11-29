import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_indicator_library.dart';
import 'package:tradelab_flutter/chart/pine_input_metadata.dart';
void main(){
  test('actual AHV10 Arabic input choices survive serialization without activation or source modification',(){
    final source=File('test/fixtures/pine/ahv10.pine').readAsStringSync();
    final spec=PineInputSpec.read(source).firstWhere((s)=>s.variable=='reqStrong');
    final script=ChartSavedIndicatorScript(id:'script-original',name:'Original',source:source);
    final state=const ChartIndicatorLibraryState().saveScript(script);
    final alternative=spec.options.firstWhere((v)=>v!=spec.defaultValue);
    final updated=state.setPineInputs(script.id,{spec.key:alternative});
    expect(updated.inputsFor(script.id)[spec.key],alternative);
    final restored=ChartIndicatorLibraryState.decode(updated.encode());
    expect(restored.inputsFor(script.id),updated.inputsFor(script.id));
    expect(restored.scripts.single.source,source);expect(restored.active,isEmpty);
    expect(restored.setPineInputs(script.id,{spec.key:999}),same(restored));
    expect(restored.setPineInputs(script.id,{'unknown':1}),same(restored));
    expect(restored.updateScript(id:script.id,name:'Renamed',source:source).inputsFor(script.id),updated.inputsFor(script.id));
    expect(restored.updateScript(id:script.id,name:'Changed',source:source+'\n// changed').inputsFor(script.id),isEmpty);
    expect(restored.deleteScript(script.id).inputsFor(script.id),isEmpty);
    expect(restored.setPineInputs(script.id,{}).inputsFor(script.id),isEmpty);
  });
  test('invalid persisted override is rejected without losing script',(){
    const source='''//@version=6
indicator("Input")
n=input.int(2,"N",minval=1,maxval=5)
plot(close*n)''';
    const script=ChartSavedIndicatorScript(id:'script-one',name:'One',source:source);
    final state=const ChartIndicatorLibraryState().saveScript(script);
    final json=jsonDecode(state.encode()) as Map;
    json['pineInputOverrides']={'script-one':{'N':99},'script-deleted':{'N':2}};
    final restored=ChartIndicatorLibraryState.decode(jsonEncode(json));
    expect(restored.scripts.single.source,source);expect(restored.pineInputOverrides,isEmpty);
    json['pineInputOverrides']={'script-one':{'N':4}};
    expect(ChartIndicatorLibraryState.decode(jsonEncode(json)).inputsFor(script.id),{'N':4.0});
  });
}
