import 'chart_study_engine.dart';
import 'chart_study_visual_style.dart';

/// Display-only plot overrides; native values remain immutable.
class StudyPlotStyle {
  const StudyPlotStyle({this.visible=true,this.color,this.width});
  final bool visible;
  final int? color;
  final double? width;
  bool get isDefault=>visible&&color==null&&width==null;
  Map<String,Object?> toJson()=>{'visible':visible,'color':color,'width':width};
  static StudyPlotStyle? decode(Object? raw){
    if(raw is! Map||raw.length!=3||raw['visible'] is! bool)return null;
    final c=raw['color'],w=raw['width'];
    if(c!=null&&(c is! int||!StudyAppearance.palette.contains(c)))return null;
    if(w!=null&&(w is! num||!StudyAppearance.widths.contains(w.toDouble())))return null;
    return StudyPlotStyle(visible:raw['visible'] as bool,color:c as int?,
      width:w is num?w.toDouble():null);
  }
  @override
  bool operator ==(Object other)=>other is StudyPlotStyle&&
    visible==other.visible&&color==other.color&&width==other.width;
  @override
  int get hashCode=>Object.hash(visible,color,width);
}

/// Render-only overrides. A null color retains native histogram palettes.
/// The old four-field format remains identical when no plot overrides exist.
class StudyAppearance {
  const StudyAppearance({this.color, this.width = 1.25,
    this.guides = true, this.values = true,this.legendValues=true,
    this.plots=const {},this.collapsed=false});
  final int? color;
  final double width;
  final bool guides, values,legendValues,collapsed;
  final Map<String,StudyPlotStyle> plots;
  static const standard = StudyAppearance();
  static const palette = [0xFF2962FF,0xFF7E57C2,0xFF26A69A,
    0xFFEF5350,0xFFFF9800,0xFF607D8B,0xFF00BCD4];
  static const widths = [1.25,2.0,3.0];

  static List<String> plotNames(ChartStudy study)=>switch(study){
    ChartStudy.rsi=>const ['RSI'],ChartStudy.atr=>const ['ATR'],
    ChartStudy.macd=>const ['MACD','Signal','Histogram'],
    ChartStudy.dmi=>const ['+DI','-DI','ADX'],
    ChartStudy.stochastic=>const ['%K','%D'],
    ChartStudy.roc=>const ['ROC'],ChartStudy.cci=>const ['CCI'],
    ChartStudy.williamsR=>const ['%R'],ChartStudy.momentum=>const ['MOM'],
    ChartStudy.awesomeOscillator=>const ['AO'],ChartStudy.choppiness=>const ['CHOP'],
  };
  StudyPlotStyle plot(String name)=>plots[name]??const StudyPlotStyle();
  bool visible(String name)=>plot(name).visible;
  double widthFor(String name)=>plot(name).width??width;
  StudyAppearance withPlot(String name,StudyPlotStyle style){
    final next=Map<String,StudyPlotStyle>.of(plots);
    if(style.isDefault){next.remove(name);}else{next[name]=style;}
    return StudyAppearance(color:color,width:width,guides:guides,values:values,
      legendValues:legendValues,plots:Map.unmodifiable(next),collapsed:collapsed);
  }
  StudyAppearance copyWith({int? color,bool resetColor=false,double? width,
      bool? guides,bool? values,bool? legendValues,bool? collapsed})=>StudyAppearance(
    color:resetColor?null:color??this.color,width:width??this.width,
    guides:guides??this.guides,values:values??this.values,
    legendValues:legendValues??this.legendValues,plots:plots,collapsed:collapsed??this.collapsed);
  bool get isDefault => color == null && width == 1.25 && guides && values &&
    legendValues&&plots.isEmpty&&!collapsed;
  int colorFor(ChartStudy study, ChartStudyLine line, int index,
      {required bool primary}) {
    final override=plot(line.name).color;
    if(override!=null)return override;
    if (primary && color != null) return color!;
    return ChartStudyVisualStyle.lineColor(study,line,index);
  }
  Map<String,Object?> toJson()=>{'color':color,'width':width,'guides':guides,'values':values,
    if(!legendValues)'legendValues':false,
    if(collapsed)'collapsed':true,
    if(plots.isNotEmpty)'plots':{for(final e in plots.entries)e.key:e.value.toJson()}};
  static StudyAppearance? decode(Object? raw,{ChartStudy? study}) {
    if(raw is! Map||raw.keys.any((k)=>!const ['color','width','guides','values','legendValues','plots','collapsed'].contains(k)))return null;
    final color=raw['color'], width=raw['width'];
    final guides=raw['guides'],values=raw['values'];
    final legend=raw['legendValues']??true;
    final collapsed=raw['collapsed']??false;
    if((color!=null && (color is! int || !palette.contains(color))) ||
        width is! num || !widths.contains(width.toDouble()) ||
        guides is! bool || values is! bool||legend is! bool||collapsed is! bool) return null;
    final styles=<String,StudyPlotStyle>{};
    if(raw.containsKey('plots')){
      final entries=raw['plots'];
      if(entries is! Map||entries.length>3)return null;
      final allowed=study==null?ChartStudy.values.expand(plotNames).toSet():plotNames(study).toSet();
      for(final e in entries.entries){
        if(e.key is! String||!allowed.contains(e.key))return null;
        final style=StudyPlotStyle.decode(e.value);
        if(style==null||style.isDefault)return null;
        styles[e.key as String]=style;
      }
    }
    return StudyAppearance(color:color as int?,width:width.toDouble(),guides:guides,values:values,
      legendValues:legend,plots:Map.unmodifiable(styles),collapsed:collapsed);
  }
  @override
  bool operator ==(Object other)=>other is StudyAppearance &&
    other.color==color && other.width==width && other.guides==guides && other.values==values &&
    other.legendValues==legendValues&&other.collapsed==collapsed&&other.plots.length==plots.length&&
    plots.entries.every((e)=>other.plots[e.key]==e.value);
  @override
  int get hashCode=>Object.hash(color,width,guides,values,legendValues,collapsed,
    Object.hashAllUnordered(plots.entries.map((e)=>Object.hash(e.key,e.value))));
}
