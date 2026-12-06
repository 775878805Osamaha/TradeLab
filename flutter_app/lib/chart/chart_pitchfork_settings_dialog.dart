import 'package:flutter/material.dart';
import 'chart_annotations.dart';

class ChartPitchforkSettingsDialog extends StatefulWidget{
  const ChartPitchforkSettingsDialog({super.key,required this.initial});
  final ChartPitchforkSettings initial;
  @override
  State<ChartPitchforkSettingsDialog> createState()=>_ChartPitchforkSettingsDialogState();
}
class _ChartPitchforkSettingsDialogState extends State<ChartPitchforkSettingsDialog>{
  late String _text=widget.initial.levels.join(', ');
  late bool _left=widget.initial.extendLeft,_right=widget.initial.extendRight;
  ChartPitchforkSettings? get _draft=>ChartPitchforkSettings.parse(_text,left:_left,right:_right);
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('مستويات الشوكة والامتداد'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('0 للخط الأوسط، و1 و-1 للحدين الخارجيين. أدخل حتى 19 مستوى غير مكرر.'),
      TextFormField(key:const Key('pitchfork-levels'),initialValue:_text,
        textDirection:TextDirection.ltr,minLines:2,maxLines:4,
        decoration:InputDecoration(labelText:'المستويات',errorText:_draft==null?'مستويات غير صالحة':null),
        onChanged:(v)=>setState(()=>_text=v)),
      SwitchListTile(key:const Key('pitchfork-left'),title:const Text('امتداد يسارًا'),
        value:_left,onChanged:(v)=>setState(()=>_left=v)),
      SwitchListTile(key:const Key('pitchfork-right'),title:const Text('امتداد يمينًا'),
        value:_right,onChanged:(v)=>setState(()=>_right=v)),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,const ChartPitchforkSettings()),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('pitchfork-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
