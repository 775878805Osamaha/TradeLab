import 'package:flutter/material.dart';
import 'chart_annotations.dart';

class ChartTimeZoneSettingsDialog extends StatefulWidget{
  const ChartTimeZoneSettingsDialog({super.key,required this.initial});
  final ChartTimeZoneSettings initial;
  @override
  State<ChartTimeZoneSettingsDialog> createState()=>_ChartTimeZoneSettingsDialogState();
}
class _ChartTimeZoneSettingsDialogState extends State<ChartTimeZoneSettingsDialog>{
  late String _text=widget.initial.ratios.join(', ');
  late bool _fill=widget.initial.fill;
  late double _opacity=widget.initial.opacity;
  ChartTimeZoneSettings? get _draft=>ChartTimeZoneSettings.parse(_text,fill:_fill,opacity:_opacity);
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('المستويات الزمنية'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('أدخل حتى 32 مستوى بوحدات المسافة بين النقطتين. لا تضيف الأداة شموعًا مستقبلية.'),
      TextFormField(key:const Key('timezone-levels'),initialValue:_text,
        textDirection:TextDirection.ltr,minLines:2,maxLines:4,
        decoration:InputDecoration(labelText:'المستويات',errorText:_draft==null?'مستويات غير صالحة':null),
        onChanged:(v)=>setState(()=>_text=v)),
      SwitchListTile(key:const Key('timezone-fill'),title:const Text('تظليل الفترات'),
        value:_fill,onChanged:(v)=>setState(()=>_fill=v)),
      if(_fill)...[
        Text('عتامة التظليل: ${(_opacity*100).round()}%'),
        Slider(key:const Key('timezone-opacity'),value:_opacity,divisions:100,
          onChanged:(v)=>setState(()=>_opacity=v)),
      ],
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,const ChartTimeZoneSettings()),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('timezone-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
