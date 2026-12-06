import 'package:flutter/material.dart';
import 'chart_overlay_appearance.dart';
import 'chart_study_appearance.dart';

class ChartOverlayStyleDialog extends StatefulWidget{
  const ChartOverlayStyleDialog({super.key,required this.initial});
  final ChartOverlayAppearance initial;
  @override
  State<ChartOverlayStyleDialog> createState()=>_ChartOverlayStyleDialogState();
}
class _ChartOverlayStyleDialogState extends State<ChartOverlayStyleDialog>{
  late ChartOverlayAppearance _draft=widget.initial;
  void _change(ChartOverlayPlot plot,StudyPlotStyle style)=>
    setState(()=>_draft=_draft.withPlot(plot,style));
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('مظهر مؤشرات السعر'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      for(final plot in ChartOverlayPlot.values)
        ExpansionTile(key:Key('overlay-style-${plot.name}'),
          title:Text(plot.label,textDirection:TextDirection.ltr),
          leading:IconButton(key:Key('overlay-visible-${plot.name}'),
            tooltip:_draft.visible(plot)?'إخفاء الخط':'إظهار الخط',
            icon:Icon(_draft.visible(plot)?Icons.visibility_outlined:Icons.visibility_off_outlined),
            onPressed:()=>_change(plot,StudyPlotStyle(visible:!_draft.visible(plot),
              color:_draft.style(plot).color,width:_draft.style(plot).width))),
          children:[
            Wrap(spacing:6,runSpacing:4,children:[
              ChoiceChip(label:const Text('تلقائي'),selected:_draft.style(plot).color==null,
                onSelected:(_)=>_change(plot,StudyPlotStyle(visible:_draft.visible(plot),
                  width:_draft.style(plot).width))),
              for(final c in StudyAppearance.palette) ChoiceChip(
                key:Key('overlay-color-${plot.name}-$c'),
                label:Container(width:18,height:18,decoration:BoxDecoration(color:Color(c),shape:BoxShape.circle)),
                selected:_draft.style(plot).color==c,onSelected:(_)=>_change(plot,
                  StudyPlotStyle(visible:_draft.visible(plot),color:c,width:_draft.style(plot).width))),
            ]),
            Wrap(spacing:6,children:[
              ChoiceChip(label:const Text('افتراضي'),selected:_draft.style(plot).width==null,
                onSelected:(_)=>_change(plot,StudyPlotStyle(visible:_draft.visible(plot),color:_draft.style(plot).color))),
              for(final w in StudyAppearance.widths) ChoiceChip(
                key:Key('overlay-width-${plot.name}-$w'),label:Text(w.toString()),
                selected:_draft.style(plot).width==w,onSelected:(_)=>_change(plot,
                  StudyPlotStyle(visible:_draft.visible(plot),color:_draft.style(plot).color,width:w))),
            ]),
            TextButton(onPressed:()=>_change(plot,const StudyPlotStyle()),child:const Text('استعادة الخط')),
          ]),
      SwitchListTile(key:const Key('overlay-band-fill'),title:const Text('تظليل نطاق Bollinger'),
        value:_draft.bandFill,onChanged:(v)=>setState(()=>_draft=_draft.withFill(v))),
      TextButton(onPressed:()=>setState(()=>_draft=ChartOverlayAppearance.standard),child:const Text('استعادة الافتراضي')),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('overlay-style-apply'),onPressed:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
