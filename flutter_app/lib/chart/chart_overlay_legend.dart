import 'package:flutter/material.dart';
import 'chart_overlay_appearance.dart';

/// Separate legend strip leaves the candle area unobstructed.
class ChartOverlayLegend extends StatelessWidget{
  const ChartOverlayLegend({super.key,required this.entries,
    required this.background,required this.foreground,required this.format,
    this.onSettings});
  final List<ChartOverlayLegendEntry> entries;
  final Color background,foreground;
  final String Function(double) format;
  final VoidCallback? onSettings;
  @override
  Widget build(BuildContext context){
    if(entries.isEmpty)return const SizedBox.shrink();
    return ColoredBox(color:background,child:Directionality(textDirection:TextDirection.ltr,
      child:Row(children:[
        Expanded(child:SingleChildScrollView(
          key:const Key('chart-overlay-legend-scroll'),scrollDirection:Axis.horizontal,
          padding:const EdgeInsets.symmetric(horizontal:8,vertical:5),
          child:Row(children:[
            for(final e in entries)Padding(
              padding:const EdgeInsets.only(right:14),
              child:Row(key:Key('chart-overlay-legend-${e.plot.name}'),mainAxisSize:MainAxisSize.min,children:[
                Container(width:9,height:3,decoration:BoxDecoration(
                  color:Color(e.color),borderRadius:BorderRadius.circular(1))),
                const SizedBox(width:4),
                Text('${e.label}  ${e.value==null?'—':format(e.value!)}',
                  style:TextStyle(fontSize:11,color:foreground,fontWeight:FontWeight.w500)),
              ]),
            ),
          ]),
        )),
        if (onSettings != null)
          SizedBox.square(
            dimension: 44,
            child: IconButton(
              key: const Key('chart-overlay-legend-settings'),
              tooltip: 'إعدادات مؤشرات السعر',
              onPressed: onSettings,
              icon: const Icon(Icons.tune, size: 16),
              color: foreground,
              padding: EdgeInsets.zero,
            ),
          ),
      ])));
  }
}
