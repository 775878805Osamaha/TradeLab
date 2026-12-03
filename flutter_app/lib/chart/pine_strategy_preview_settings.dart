import 'pine_broker_emulator.dart';
import 'pine_runtime_core.dart';
import 'pine_v6_frontend.dart';

/// User-supplied historical-only simulation values. Never advertise these as
/// broker metadata or infer exchange identity, sessions or external coverage.
final class PineStrategyPreviewSettings {
  const PineStrategyPreviewSettings({required this.capital,required this.qty,
    required this.pointValue,required this.minTick,required this.pointSize,
    required this.processOnClose});
  final double capital,qty,pointValue,minTick,pointSize;
  final bool processOnClose;
  PineBrokerConfig get brokerConfig=>PineBrokerConfig(initialCapital:capital,defaultQty:qty,
    pointValue:pointValue,minTick:minTick,processOnClose:processOnClose);
  void validate(){
    brokerConfig.validate();
    if(!pointSize.isFinite||pointSize<=0)throw const PineRuntimeException('preview_point_size','Explicit positive point size required');
  }
  static bool isStrategy(String source){
    final result=const PineV6Frontend().prepare(source);
    return !result.hasErrors&&result.ast.statements.whereType<PineExpressionStatement>()
      .any((s)=>s.expression is PineCallExpression&&(s.expression as PineCallExpression).name=='strategy');
  }
}
