import 'package:flutter/material.dart';
import 'chart_annotations.dart';

class ChartFibSettingsDialog extends StatefulWidget {
  const ChartFibSettingsDialog({required this.pattern,super.key});
  final ChartPattern pattern;
  @override
  State<ChartFibSettingsDialog> createState()=>_ChartFibSettingsDialogState();
}
class _ChartFibSettingsDialogState extends State<ChartFibSettingsDialog>{
  late String _text=widget.pattern.ratios.join(', ');
  late bool _reverse=widget.pattern.fibSettings.reverse;
  late bool _left=widget.pattern.fibSettings.extendLeft;
  late bool _right=widget.pattern.fibSettings.extendRight;
  ChartFibSettings? get _draft=>ChartFibSettings.parse(_text,reverse:_reverse,
    extendLeft:_left,extendRight:_right);
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('مستويات فيبوناتشي'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('أدخل حتى 24 مستوى مفصولة بفاصلة، مثل 0, 0.382, 0.618, 1, 1.618.'),
      TextFormField(key:const Key('fib-custom-levels'),initialValue:_text,
        minLines:2,maxLines:4,textDirection:TextDirection.ltr,
        decoration:InputDecoration(labelText:'المستويات',errorText:_draft==null?'مستويات غير صالحة أو مكررة':null),
        onChanged:(v)=>setState(()=>_text=v)),
      SwitchListTile(contentPadding:EdgeInsets.zero,key:const Key('fib-reverse'),
        title:const Text('عكس الاتجاه'),value:_reverse,onChanged:(v)=>setState(()=>_reverse=v)),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('امتداد يسارًا'),
        value:_left,onChanged:(v)=>setState(()=>_left=v)),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('امتداد يمينًا'),
        value:_right,onChanged:(v)=>setState(()=>_right=v)),
    ])),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context,const ChartFibSettings()),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('fib-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),
        child:const Text('تطبيق')),
    ]);
}
