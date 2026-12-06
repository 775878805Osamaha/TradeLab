import 'package:flutter/material.dart';
import 'chart_annotations.dart';

class ChartChannelSettingsDialog extends StatefulWidget{
  const ChartChannelSettingsDialog({super.key,required this.pattern});
  final ChartPattern pattern;
  @override
  State<ChartChannelSettingsDialog> createState()=>_ChartChannelSettingsDialogState();
}
class _ChartChannelSettingsDialogState extends State<ChartChannelSettingsDialog>{
  late String _text=widget.pattern.channelSettings.ratiosFor(widget.pattern.tool).join(', ');
  late bool _left=widget.pattern.channelSettings.extendLeft,
    _right=widget.pattern.channelSettings.rightFor(widget.pattern.tool),
    _fill=widget.pattern.channelSettings.fill;
  ChartChannelSettings? get _draft=>ChartChannelSettings.parse(_text,left:_left,right:_right,fill:_fill);
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('مستويات القناة والامتداد'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('0 و1 للحدين الأساسيين. أضف حتى 24 مستوى، مثل 0, 0.5, 1.'),
      TextFormField(key:const Key('channel-levels'),initialValue:_text,
        textDirection:TextDirection.ltr,minLines:2,maxLines:4,
        decoration:InputDecoration(labelText:'المستويات',errorText:_draft==null?'مستويات غير صالحة':null),
        onChanged:(v)=>setState(()=>_text=v)),
      SwitchListTile(key:const Key('channel-left'),title:const Text('امتداد يسارًا'),
        value:_left,onChanged:(v)=>setState(()=>_left=v)),
      SwitchListTile(key:const Key('channel-right'),title:const Text('امتداد يمينًا'),
        value:_right,onChanged:(v)=>setState(()=>_right=v)),
      SwitchListTile(key:const Key('channel-fill'),title:const Text('تظليل القناة'),
        value:_fill,onChanged:(v)=>setState(()=>_fill=v)),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,const ChartChannelSettings()),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('channel-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
