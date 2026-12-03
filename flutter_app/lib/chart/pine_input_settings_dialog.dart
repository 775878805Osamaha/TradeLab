import 'package:flutter/material.dart';
import 'pine_input_metadata.dart';
import 'pine_runtime_core.dart';

class PineInputSettingsDialog extends StatefulWidget {
  const PineInputSettingsDialog({required this.specs,required this.overrides,super.key});
  final List<PineInputSpec> specs;
  final Map<String,Object> overrides;
  @override State<PineInputSettingsDialog> createState()=>_PineInputSettingsDialogState();
}
class _PineInputSettingsDialogState extends State<PineInputSettingsDialog>{
  late final values=<String,Object>{for(final s in widget.specs)s.key:widget.overrides[s.key]??s.defaultValue};
  late final controllers=<String,TextEditingController>{
    for(final s in widget.specs)if(s.options.isEmpty&&s.kind!='input.bool')s.key:TextEditingController(text:s.kind=='input.int'?(values[s.key] as num).toInt().toString():values[s.key].toString())};
  String? error;
  @override void dispose(){for(final c in controllers.values){c.dispose();}super.dispose();}
  void apply(){
    final result=<String,Object>{};
    try{
      for(final s in widget.specs){
        final text=controllers[s.key]?.text;
        final Object value=text==null?values[s.key]!:s.kind=='input.int'
          ?(int.tryParse(text)??(throw const FormatException('عدد صحيح مطلوب')))
          :s.kind=='input.float'?(double.tryParse(text)??(throw const FormatException('رقم مطلوب'))):text;
        result[s.key]=s.validate(value);
      }
      Navigator.pop(context,result);
    }catch(e){setState(()=>error=e is PineRuntimeException?e.message:e.toString());}
  }
  Widget field(PineInputSpec s){
    if(s.kind=='input.bool')return SwitchListTile(title:Text(s.key),value:values[s.key] as bool,onChanged:(v)=>setState(()=>values[s.key]=v));
    if(s.options.isNotEmpty)return ListTile(title:Text(s.key),subtitle:DropdownButton<Object>(
      isExpanded:true,value:values[s.key],items:[for(final v in s.options)DropdownMenuItem(value:v,child:Text(v.toString()))],
      onChanged:(v){if(v!=null)setState(()=>values[s.key]=v);}));
    return Padding(padding:const EdgeInsets.symmetric(vertical:6),child:TextField(
      controller:controllers[s.key],decoration:InputDecoration(labelText:s.key,border:const OutlineInputBorder()),
      keyboardType:s.kind=='input.int'||s.kind=='input.float'?const TextInputType.numberWithOptions(decimal:true,signed:true):TextInputType.text));
  }
  @override Widget build(BuildContext context){
    final groups=<String,List<PineInputSpec>>{};
    for(final s in widget.specs){groups.putIfAbsent(s.group,()=>[]).add(s);}
    return AlertDialog(title:const Text('إعدادات Pine'),content:SizedBox(width:420,child:SingleChildScrollView(
      child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('القيم تخص المعاينة التاريخية فقط؛ لا تفعّل السكربت تلقائيًا.'),
        if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        for(final g in groups.entries)ExpansionTile(title:Text(g.key),children:[for(final s in g.value)field(s)]),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
        TextButton(onPressed:()=>Navigator.pop(context,<String,Object>{}),child:const Text('استعادة الافتراضي')),
        TextButton(onPressed:apply,child:const Text('تطبيق'))]);
  }
}
