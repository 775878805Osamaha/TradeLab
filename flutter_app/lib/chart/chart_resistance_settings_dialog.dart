import 'package:flutter/material.dart';
import 'chart_annotations.dart';

class ChartResistanceSettingsDialog extends StatefulWidget{
  const ChartResistanceSettingsDialog({super.key,required this.pattern});
  final ChartPattern pattern;
  @override
  State<ChartResistanceSettingsDialog> createState()=>_ChartResistanceSettingsDialogState();
}
class _ChartResistanceSettingsDialogState extends State<ChartResistanceSettingsDialog>{
  late String _levels=widget.pattern.resistanceSettings.levels.join(', ');
  late String _time=widget.pattern.resistanceSettings.timeLevels.join(', ');
  late bool _trend=widget.pattern.resistanceSettings.showTrendLine,
    _reverse=widget.pattern.resistanceSettings.reverse,_circle=widget.pattern.resistanceSettings.fullCircle;
  bool get _fan=>widget.pattern.tool==ChartDrawingTool.fibResistanceFan;
  bool get _circles=>widget.pattern.tool==ChartDrawingTool.fibCircles;
  ChartResistanceSettings? get _draft{
    final levels=ChartResistanceSettings.parse(_levels),time=ChartResistanceSettings.parse(_time);
    if(levels==null||time==null)return null;
    return ChartResistanceSettings(levels:levels,timeLevels:time,showTrendLine:_trend,reverse:_reverse,fullCircle:_circle);
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text(_circles?'مستويات دوائر فيبوناتشي':'مستويات مقاومة فيبوناتشي'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('حتى 11 مستوى لكل مجموعة، مثل 0.382, 0.5, 0.618.'),
      TextFormField(key:const Key('resistance-levels'),initialValue:_levels,textDirection:TextDirection.ltr,
        decoration:InputDecoration(labelText:_fan?'مستويات السعر':_circles?'مستويات الدوائر':'مستويات الأقواس',
          errorText:ChartResistanceSettings.parse(_levels)==null?'مستويات غير صالحة':null),
        onChanged:(v)=>setState(()=>_levels=v)),
      if(_fan)TextFormField(key:const Key('resistance-time-levels'),initialValue:_time,
        textDirection:TextDirection.ltr,decoration:InputDecoration(labelText:'مستويات الزمن',
          errorText:ChartResistanceSettings.parse(_time)==null?'مستويات غير صالحة':null),
        onChanged:(v)=>setState(()=>_time=v)),
      SwitchListTile(key:const Key('resistance-trend'),title:const Text('إظهار خط الاتجاه'),
        value:_trend,onChanged:(v)=>setState(()=>_trend=v)),
      SwitchListTile(key:const Key('resistance-reverse'),title:const Text('عكس الاتجاه'),
        value:_reverse,onChanged:(v)=>setState(()=>_reverse=v)),
      if(!_fan&&!_circles)SwitchListTile(key:const Key('resistance-circle'),title:const Text('دوائر كاملة'),
        value:_circle,onChanged:(v)=>setState(()=>_circle=v)),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,_circles?ChartResistanceSettings.circleDefaults:ChartResistanceSettings.standard),child:const Text('استعادة الافتراضي')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('resistance-apply'),onPressed:_draft==null?null:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
