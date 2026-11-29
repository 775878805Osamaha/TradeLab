import 'pine_v6_frontend.dart';
import 'pine_execution_context.dart';
import 'pine_runtime_core.dart';

/// Generic metadata from the original parsed script; no strategy-specific
/// lists, labels or inferred default values. Same validator as execution.
final class PineInputSpec {
  PineInputSpec(this.variable,this.call,Map<String,Object?> args,Map<String,Object?> constants)
    :args=Map.unmodifiable(args),constants=Map.unmodifiable(constants);
  final String variable;
  final PineCallExpression call;
  final Map<String,Object?> args,constants;
  String get kind=>call.name!;
  String get key=>args['title'] as String? ?? '${call.span.line}:${call.span.column}';
  String get group=>args['group'] as String? ?? 'الإعدادات';
  Object get defaultValue=>args['defval']!;
  List<Object> get options=>(args['options'] as List?)?.whereType<Object>().toList()??const [];
  Object validate(Object value)=>PineExecutionContext(overrides:{key:value}).input(call,constants:constants);
  static List<PineInputSpec> read(String source){
    final prepared=const PineV6Frontend().prepare(source);
    if(prepared.hasErrors)throw const PineRuntimeException('input_metadata','Invalid Pine source');
    final constants=<String,Object?>{},out=<PineInputSpec>[],keys=<String>{};
    for(final stmt in prepared.ast.statements.whereType<PineVariableStatement>()){
      final e=stmt.value;
      if(e is PineCallExpression&&PineExecutionContext.inputs.contains(e.name)){
        final args=<String,Object?>{};
        for(var i=0;i<e.arguments.length;i++){
          final a=e.arguments[i],name=a.name??(i==0?'defval':i==1?'title':'');
          if(name.isEmpty||args.containsKey(name))throw const PineRuntimeException('input_metadata','Invalid input argument');
          args[name]=PineExecutionContext.constantValue(a.value,constants);
        }
        final spec=PineInputSpec(stmt.name,e,args,constants);
        spec.validate(spec.defaultValue);
        if(!keys.add(spec.key))throw const PineRuntimeException('input_metadata','Duplicate input title; cannot safely address override');
        out.add(spec);
      }else{
        try{constants[stmt.name]=PineExecutionContext.constantValue(e,constants);}
        on PineRuntimeException{/* nonconstant series is not metadata */}
      }
    }
    return List.unmodifiable(out);
  }
}
