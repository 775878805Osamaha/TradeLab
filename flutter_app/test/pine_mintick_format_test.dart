import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_scalar_primitives.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
void main(){
  test('mintick ties up, exact decimal tick and trailing zeros',(){
    expect(PineScalarPrimitives.toTickText(1.2345,0.001),'1.235');
    expect(PineScalarPrimitives.toTickText(-1.2345,0.001),'-1.234');
    expect(PineScalarPrimitives.toTickText(1.125,0.25),'1.25');
    expect(PineScalarPrimitives.toTickText(-1.125,0.25),'-1.00');
    expect(PineScalarPrimitives.toTickText(4000,0.001),'4000.000');
    expect(PineScalarPrimitives.toTickText(null,0.001),'NaN');
    expect(PineScalarPrimitives.toTickText(1.00000005,0.0000001),'1.0000001');
  });
  test('actual general script formatting requires explicit symbol tick',(){
    const source='''//@version=6
indicator("Tick")
var table t=table.new(position.top_right,1,1)
table.cell(t,0,0,str.tostring(close,format.mintick))
plot(close)''';
    expect(()=>PineChartExecutionSession(source:source,context:PineExecutionContext()),throwsA(isA<PineRuntimeException>()));
    final s=PineChartExecutionSession(source:source,context:PineExecutionContext(minTick:0.001));
    try{s.replacePrefix([const TradeCandle(1,2,0,1.2345,timestampMs:0)],1);
      expect(s.snapshot().display.tables.single.cells[(0,0)]!.text,'1.235');
    }finally{s.close();}
  });
}
