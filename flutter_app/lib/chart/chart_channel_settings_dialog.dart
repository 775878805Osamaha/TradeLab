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
  late int? _fillColor=widget.pattern.channelSettings.fillColor;
  late double _opacity=widget.pattern.channelSettings.fillOpacity;
  ChartChannelSettings? get _draft=>ChartChannelSettings.parse(_text,left:_left,right:_right,fill:_fill,
    fillColor:_fillColor,fillOpacity:_opacity);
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
      if(_fill)...[
        Wrap(spacing:6,runSpacing:4,children:[
          ChoiceChip(label:const Text('لون الرسم'),selected:_fillColor==null,onSelected:(_)=>setState(()=>_fillColor=null)),
          for(final c in const [0xFF2962FF,0xFF26A69A,0xFFEF5350,0xFFFF9800,0xFF7E57C2])
            ChoiceChip(key:Key('channel-fill-color-$c'),selected:_fillColor==c,
              label:Container(width:20,height:20,decoration:BoxDecoration(color:Color(c),shape:BoxShape.circle)),
              onSelected:(_)=>setState(()=>_fillColor=c)),
        ]),
        Text('عتامة التظليل: ${Math.round(0)}%'.replaceFirst('0%', '${(_opacity*100).round()}%')),
        Slider(key:const Key('channel-fill-opacity'),value:_opacity,min:0,max:1,divisions:100,
          onChanged:(v)=>setState(()=>_opacity=v)),
      ],
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,const ChartChannelSettings()),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('channel-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
