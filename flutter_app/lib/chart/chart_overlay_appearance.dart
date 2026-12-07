import 'chart_study_appearance.dart';

enum ChartOverlayPlot {
  sma, ema, supertrendUp, supertrendDown, bollingerBasis, bollingerUpper, bollingerLower;

  String get label=>switch(this){
    sma=>'SMA',ema=>'EMA',supertrendUp=>'Supertrend Up',supertrendDown=>'Supertrend Down',
    bollingerBasis=>'BB Basis',bollingerUpper=>'BB Upper',bollingerLower=>'BB Lower',
  };
  int get nativeColor=>switch(this){
    sma||bollingerUpper||bollingerLower=>0xFF2962FF,
    ema=>0xFFF59E0B,supertrendUp=>0xFF26A69A,supertrendDown=>0xFFEF5350,
    bollingerBasis=>0xFFFF9800,
  };
  double get nativeWidth=>switch(this){
    bollingerBasis||bollingerUpper||bollingerLower=>1.25,_=>1.6,
  };
}

/// Rendering only. The numeric overlay engine is independent of visibility.
class ChartOverlayAppearance {
  const ChartOverlayAppearance({this.plots=const {},this.bandFill=false});
  static const standard=ChartOverlayAppearance();
  final Map<ChartOverlayPlot,StudyPlotStyle> plots;
  final bool bandFill;
  bool get isDefault=>plots.isEmpty&&!bandFill;
  StudyPlotStyle style(ChartOverlayPlot plot)=>plots[plot]??const StudyPlotStyle();
  bool visible(ChartOverlayPlot plot)=>style(plot).visible;
  int color(ChartOverlayPlot plot)=>style(plot).color??plot.nativeColor;
  double width(ChartOverlayPlot plot)=>style(plot).width??plot.nativeWidth;
  bool get showBandFill=>bandFill&&visible(ChartOverlayPlot.bollingerUpper)&&
      visible(ChartOverlayPlot.bollingerLower);
  List<double?>? visibleValues(ChartOverlayPlot plot,List<double?>? values)=>
    visible(plot)?values:null;
  ChartOverlayAppearance withPlot(ChartOverlayPlot plot,StudyPlotStyle style){
    final next=Map<ChartOverlayPlot,StudyPlotStyle>.of(plots);
    if(style.isDefault){next.remove(plot);}else{next[plot]=style;}
    return ChartOverlayAppearance(plots:Map.unmodifiable(next),bandFill:bandFill);
  }
  ChartOverlayAppearance withFill(bool value)=>ChartOverlayAppearance(plots:plots,bandFill:value);
  Map<String,Object?> toJson()=>{'plots':{for(final e in plots.entries)e.key.name:e.value.toJson()},
    'bandFill':bandFill};
  static ChartOverlayAppearance? decode(Object? raw){
    if(raw is! Map||raw.length!=2||raw['plots'] is! Map||raw['bandFill'] is! bool)return null;
    final styles=<ChartOverlayPlot,StudyPlotStyle>{};
    final entries=raw['plots'] as Map;
    if(entries.length>ChartOverlayPlot.values.length)return null;
    for(final e in entries.entries){
      final plot=ChartOverlayPlot.values.where((p)=>p.name==e.key).firstOrNull;
      final style=StudyPlotStyle.decode(e.value);
      if(plot==null||style==null||style.isDefault)return null;
      styles[plot]=style;
    }
    return ChartOverlayAppearance(plots:Map.unmodifiable(styles),bandFill:raw['bandFill'] as bool);
  }
  @override
  bool operator ==(Object other)=>other is ChartOverlayAppearance&&
    other.bandFill==bandFill&&other.plots.length==plots.length&&
    plots.entries.every((e)=>other.plots[e.key]==e.value);
  @override
  int get hashCode=>Object.hash(bandFill,Object.hashAllUnordered(
    plots.entries.map((e)=>Object.hash(e.key,e.value))));
}

/// Return contiguous finite upper/lower segments only. Missing values
/// break fill geometry rather than drawing across unrevealed intervals.
List<List<int>> overlayBandRuns(List<double?> upper,List<double?> lower,
    int start,int end){
  final runs=<List<int>>[];
  var current=<int>[];
  for(var i=start<0?0:start;i<end&&i<upper.length&&i<lower.length;i++){
    final u=upper[i],l=lower[i];
    if(u==null||l==null||!u.isFinite||!l.isFinite||u<l){
      if(current.length>1)runs.add(current);
      current=<int>[];
    }else{current.add(i);}
  }
  if(current.length>1)runs.add(current);
  return runs;
}

typedef ChartOverlaySeries = ({ChartOverlayPlot plot,String label,List<double?> values});
typedef ChartOverlayLegendEntry = ({ChartOverlayPlot plot,String label,double? value,int color});

/// A missing or unrevealed candle never falls back to the final value.
List<ChartOverlayLegendEntry> overlayLegendEntries(Iterable<ChartOverlaySeries> series,
    ChartOverlayAppearance appearance,{required int? index,required int revealedCount}){
  return [
    for(final item in series)
      if(appearance.visible(item.plot))
        (plot:item.plot,label:item.label,
          value:_inspectedOverlayValue(item.values,index,revealedCount),
          color:appearance.color(item.plot)),
  ];
}
double? _inspectedOverlayValue(List<double?> values,int? index,int count){
  if(index==null||index<0||index>=count||index>=values.length)return null;
  final value=values[index];
  return value!=null&&value.isFinite?value:null;
}
