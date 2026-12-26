import 'chart_revealed_anchor.dart';

/// Drawing objects use candle positions and real market prices, not pixel
/// coordinates. Historical pagination shifts indices but never prices.
enum ChartDrawingTool {
  horizontal, trendLine, fibonacci,
  ray, extendedLine, horizontalRay, verticalLine, parallelChannel,
  crossLine, infoLine, fibonacciExtension,
  ellipse, fibonacciTimeZone, fibonacciChannel, flatTopBottom, disjointChannel, pitchfork, trendAngle, modifiedSchiffPitchfork, schiffPitchfork, trendFibTime, fibResistanceFan, fibResistanceArcs, fibCircles;

  bool get oneAnchor =>
      this == horizontalRay || this == verticalLine || this == crossLine;
  bool get threeAnchors => this == parallelChannel || this == fibonacciExtension ||
      this == fibonacciChannel || this == flatTopBottom || this == disjointChannel || this == pitchfork || this == modifiedSchiffPitchfork || this == schiffPitchfork || this == trendFibTime;
  bool get resistanceTool=>this==fibResistanceFan||this==fibResistanceArcs||this==fibCircles;
  bool get timeProjectionTool=>this==fibonacciTimeZone||this==trendFibTime;
  bool get configurableChannel=>this==parallelChannel||this==fibonacciChannel;
  bool get pitchforkTool=>this==pitchfork||this==modifiedSchiffPitchfork||this==schiffPitchfork;
  bool get fibonacciTool => this == fibonacci || this == fibonacciExtension;
  bool get hasMeasurementLabels => this == infoLine || this == trendAngle;
  bool get hasRatioLabels => fibonacciTool || timeProjectionTool || this == fibonacciChannel || resistanceTool;
}
enum ChartAnchorEndpoint { start, end, offset }
enum ChartStrokeStyle { solid, dashed, dotted }

/// Match TradingView's optional OHLC magnet while retaining free placement.
enum ChartMagnetMode { off, weak, strong }

/// Price-axis snapping is based on the *displayed* real candle, not a made-up
/// price grid. Weak magnet only engages within [weakPriceTolerance].
double snapDrawingPrice({
  required double requestedPrice,
  required List<double> ohlc,
  required ChartMagnetMode mode,
  required double weakPriceTolerance,
}) {
  if (mode == ChartMagnetMode.off || ohlc.isEmpty) return requestedPrice;
  var nearest = ohlc.first;
  for (final value in ohlc.skip(1)) {
    if ((value - requestedPrice).abs() <
        (nearest - requestedPrice).abs()) nearest = value;
  }
  if (mode == ChartMagnetMode.weak &&
      (nearest - requestedPrice).abs() > weakPriceTolerance) {
    return requestedPrice;
  }
  return nearest;
}

/// Magnet tolerance is measured in display pixels, not a linear price
/// delta. This preserves the same touch behavior on log/inverted axes.
double snapDrawingPriceByProjection({
  required double requestedPrice,
  required List<double> ohlc,
  required ChartMagnetMode mode,
  required double Function(double) projectY,
  required double weakPixelTolerance,
}) {
  if (mode == ChartMagnetMode.off || !requestedPrice.isFinite) return requestedPrice;
  final y = projectY(requestedPrice);
  if (!y.isFinite) return requestedPrice;
  double? nearest;
  var distance = double.infinity;
  for (final price in ohlc) {
    if (!price.isFinite) continue;
    final d = (projectY(price) - y).abs();
    if (d.isFinite && d < distance) { distance = d; nearest = price; }
  }
  if (nearest == null || mode == ChartMagnetMode.weak &&
      (!weakPixelTolerance.isFinite || distance > weakPixelTolerance)) return requestedPrice;
  return nearest;
}

class ChartAnchor {
  const ChartAnchor(this.index, this.price);

  final int index;
  final double price;

  ChartAnchor shifted(int olderCount) =>
      ChartAnchor(index + olderCount, price);

  ChartAnchor moved(int bars, double priceDelta) =>
      ChartAnchor(index + bars, price + priceDelta);
}

/// Optional per-object settings. Legacy drawings keep their exact defaults.
class ChartFibSettings {
  const ChartFibSettings({this.levels,this.reverse=false,this.extendLeft=false,this.extendRight=true});
  final List<double>? levels;
  final bool reverse,extendLeft,extendRight;
  static bool validLevels(List<double> values)=>values.isNotEmpty&&values.length<=24&&
    values.every((v)=>v.isFinite&&v>=-20&&v<=20)&&values.toSet().length==values.length;
  bool get isDefault=>levels==null&&!reverse&&!extendLeft&&extendRight;
  Map<String,Object?> encode()=>{if(levels!=null)'levels':levels,'reverse':reverse,
    'left':extendLeft,'right':extendRight};
  static ChartFibSettings decode(Object? raw){
    if(raw is! Map||raw['reverse'] is! bool||raw['left'] is! bool||raw['right'] is! bool){
      throw const FormatException('Invalid Fibonacci settings');
    }
    final source=raw['levels'];
    List<double>? values;
    if(source!=null){
      if(source is! List||source.any((v)=>v is! num))throw const FormatException('Invalid levels');
      values=source.map((v)=>(v as num).toDouble()).toList();
      if(!validLevels(values))throw const FormatException('Invalid levels');
      values=List.unmodifiable(values);
    }
    return ChartFibSettings(levels:values,reverse:raw['reverse'] as bool,
      extendLeft:raw['left'] as bool,extendRight:raw['right'] as bool);
  }
  static ChartFibSettings? parse(String input,{required bool reverse,
      required bool extendLeft,required bool extendRight}){
    final parts=input.trim().split(RegExp(r'[,;\s،]+'));
    final values=<double>[];
    for(final part in parts){
      final number=double.tryParse(part);
      if(number==null)return null;
      values.add(number);
    }
    if(!validLevels(values))return null;
    return ChartFibSettings(levels:List.unmodifiable(values),reverse:reverse,
      extendLeft:extendLeft,extendRight:extendRight);
  }
  (double,double) bounds(double a,double b,double width){
    final left=a<b?a:b,right=a>b?a:b;
    return (extendLeft?0.0:left,extendRight?width:right);
  }
}

/// Signed parallel offsets from the median; default preserves three strokes.
class ChartPitchforkSettings {
  const ChartPitchforkSettings({this.levels=const [0,1,-1],
    this.extendLeft=false,this.extendRight=true});
  final List<double> levels;
  final bool extendLeft,extendRight;
  bool get isDefault=>levels.length==3&&levels[0]==0&&levels[1]==1&&levels[2]==-1&&
    !extendLeft&&extendRight;
  static bool valid(List<double> values)=>values.isNotEmpty&&values.length<=19&&
    values.every((v)=>v.isFinite&&v.abs()<=20)&&values.toSet().length==values.length;
  Map<String,Object?> encode()=>{'levels':levels,'left':extendLeft,'right':extendRight};
  static ChartPitchforkSettings decode(Object? raw){
    if(raw is! Map||raw.length!=3||raw['levels'] is! List||raw['left'] is! bool||
        raw['right'] is! bool)throw const FormatException('Invalid pitchfork settings');
    final entries=raw['levels'] as List;
    if(entries.any((v)=>v is! num))throw const FormatException('Invalid pitchfork levels');
    final values=entries.map((v)=>(v as num).toDouble()).toList();
    if(!valid(values))throw const FormatException('Invalid pitchfork levels');
    return ChartPitchforkSettings(levels:List.unmodifiable(values),
      extendLeft:raw['left'] as bool,extendRight:raw['right'] as bool);
  }
  static ChartPitchforkSettings? parse(String text,{required bool left,required bool right}){
    final values=<double>[];
    for(final part in text.trim().split(RegExp(r'[,;\s،]+'))){
      final value=double.tryParse(part);
      if(value==null)return null;
      values.add(value);
    }
    if(!valid(values))return null;
    return ChartPitchforkSettings(levels:List.unmodifiable(values),extendLeft:left,extendRight:right);
  }
}

/// Null levels/extension retain each tool's legacy appearance.
class ChartChannelSettings {
  const ChartChannelSettings({this.levels,this.extendLeft=false,this.extendRight,
    this.fill=false,this.fillColor,this.fillOpacity=.12});
  final List<double>? levels;
  final bool extendLeft,fill;
  final bool? extendRight;
  final int? fillColor;
  final double fillOpacity;
  static const fibonacciLevels=<double>[0,.236,.382,.5,.618,.786,1,1.618,2.618];
  List<double> ratiosFor(ChartDrawingTool tool)=>levels??
    (tool==ChartDrawingTool.fibonacciChannel?fibonacciLevels:const [0,1]);
  bool rightFor(ChartDrawingTool tool)=>extendRight??tool==ChartDrawingTool.fibonacciChannel;
  bool get isDefault=>levels==null&&!extendLeft&&extendRight==null&&!fill&&fillColor==null&&fillOpacity==.12;
  Map<String,Object?> encode()=>{'levels':levels,'left':extendLeft,'right':extendRight,'fill':fill,
    if(fillColor!=null)'fillColor':fillColor,if(fillOpacity!=.12)'fillOpacity':fillOpacity};
  static ChartChannelSettings decode(Object? raw){
    if(raw is! Map||raw.keys.any((k)=>!const ['levels','left','right','fill','fillColor','fillOpacity'].contains(k))||
      !raw.containsKey('levels')||!raw.containsKey('right')||
      raw['left'] is! bool||raw['fill'] is! bool||(raw['right']!=null&&raw['right'] is! bool)){
      throw const FormatException('Invalid channel settings');
    }
    final entries=raw['levels'];
    List<double>? values;
    if(entries!=null){
      if(entries is! List||entries.any((v)=>v is! num))throw const FormatException('Invalid channel levels');
      values=entries.map((v)=>(v as num).toDouble()).toList();
      if(!ChartFibSettings.validLevels(values))throw const FormatException('Invalid channel levels');
      values=List.unmodifiable(values);
    }
    final color=raw['fillColor'],opacity=raw['fillOpacity']??.12;
    if(color!=null&&(color is! int||color<0||color>0xffffffff)||
      opacity is! num||!opacity.isFinite||opacity<0||opacity>1)throw const FormatException('Invalid channel fill');
    return ChartChannelSettings(levels:values,extendLeft:raw['left'] as bool,
      extendRight:raw['right'] as bool?,fill:raw['fill'] as bool,fillColor:color as int?,fillOpacity:opacity.toDouble());
  }
  static ChartChannelSettings? parse(String text,{required bool left,required bool right,required bool fill,
    int? fillColor,double fillOpacity=.12}){
    final parsed=ChartFibSettings.parse(text,reverse:false,extendLeft:left,extendRight:right);
    if(parsed==null||!fillOpacity.isFinite||fillOpacity<0||fillOpacity>1||
      (fillColor!=null&&(fillColor<0||fillColor>0xffffffff)))return null;
    return ChartChannelSettings(levels:parsed.levels,extendLeft:left,extendRight:right,fill:fill,
      fillColor:fillColor,fillOpacity:fillOpacity);
  }
}

/// Custom time offsets are measured in the selected two-anchor bar interval,
/// not wall-clock hours or synthetic market events.
class ChartTimeZoneSettings {
  const ChartTimeZoneSettings({this.levels,this.fill=false,this.opacity=.12,this.showTrendLine=true});
  static const trendDefaults=<double>[0,.382,.618,1,1.382,1.618,2,2.618,3.618,4.236];
  static const defaults=<double>[0,1,2,3,5,8,13,21,34,55,89,144,233];
  final List<double>? levels;
  final bool fill;
  final double opacity;
  final bool showTrendLine;
  List<double> get ratios=>levels??defaults;
  List<double> ratiosFor(ChartDrawingTool tool)=>levels??(tool==ChartDrawingTool.trendFibTime?trendDefaults:defaults);
  bool get isDefault=>levels==null&&!fill&&opacity==.12&&showTrendLine;
  static bool valid(List<double> values)=>values.isNotEmpty&&values.length<=32&&
    values.every((v)=>v.isFinite&&v.abs()<=10000)&&values.toSet().length==values.length;
  Map<String,Object?> encode()=>{'levels':levels,'fill':fill,'opacity':opacity,
    if(!showTrendLine)'showTrendLine':false};
  static ChartTimeZoneSettings decode(Object? raw){
    if(raw is! Map||raw.keys.any((k)=>!const ['levels','fill','opacity','showTrendLine'].contains(k))||
      !raw.containsKey('levels')||raw['fill'] is! bool||raw['opacity'] is! num||
      (raw.containsKey('showTrendLine')&&raw['showTrendLine'] is! bool))throw const FormatException('Invalid time zone settings');
    final alpha=(raw['opacity'] as num).toDouble();
    if(!alpha.isFinite||alpha<0||alpha>1)throw const FormatException('Invalid time zone opacity');
    final data=raw['levels'];
    List<double>? values;
    if(data!=null){
      if(data is! List||data.any((v)=>v is! num))throw const FormatException('Invalid time zone levels');
      values=data.map((v)=>(v as num).toDouble()).toList();
      if(!valid(values))throw const FormatException('Invalid time zone levels');
      values=List.unmodifiable(values);
    }
    return ChartTimeZoneSettings(levels:values,fill:raw['fill'] as bool,opacity:alpha,
      showTrendLine:(raw['showTrendLine'] as bool?)??true);
  }
  static ChartTimeZoneSettings? parse(String text,{required bool fill,required double opacity,bool showTrendLine=true}){
    final values=<double>[];
    for(final part in text.trim().split(RegExp(r'[,;\s،]+'))){
      final v=double.tryParse(part);
      if(v==null)return null;
      values.add(v);
    }
    if(!valid(values)||!opacity.isFinite||opacity<0||opacity>1)return null;
    return ChartTimeZoneSettings(levels:List.unmodifiable(values),fill:fill,opacity:opacity,showTrendLine:showTrendLine);
  }
}

/// Geometry-only Fibonacci resistance settings. Ratios never access future candles.
class ChartResistanceSettings {
  const ChartResistanceSettings({this.levels=const [.382,.5,.618,.786,1],
    this.timeLevels=const [.382,.5,.618,.786,1],this.showTrendLine=true,
    this.reverse=false,this.fullCircle=false});
  final List<double> levels,timeLevels;
  final bool showTrendLine,reverse,fullCircle;
  static const standard=ChartResistanceSettings();
  static const circleDefaults=ChartResistanceSettings(levels:[.236,.382,.5,.618,.786,1,1.618,2.618,3.618,4.236,4.618]);
  static bool valid(List<double> values)=>values.isNotEmpty&&values.length<=11&&
    values.every((v)=>v.isFinite&&v>=0&&v<=20)&&values.toSet().length==values.length;
  static bool _same(List<double> a,List<double> b)=>a.length==b.length&&
    List.generate(a.length,(i)=>a[i]==b[i]).every((v)=>v);
  bool get isDefault=>_same(levels,standard.levels)&&_same(timeLevels,standard.timeLevels)&&
    showTrendLine&&!reverse&&!fullCircle;
  Map<String,Object?> encode()=>{'levels':levels,'timeLevels':timeLevels,
    'trend':showTrendLine,'reverse':reverse,'circle':fullCircle};
  static ChartResistanceSettings decode(Object? raw){
    if(raw is! Map||raw.length!=5||raw['trend'] is! bool||raw['reverse'] is! bool||
      raw['circle'] is! bool)throw const FormatException('Invalid resistance settings');
    List<double> read(Object? data){
      if(data is! List||data.any((v)=>v is! num))throw const FormatException('Invalid resistance levels');
      final values=data.map((v)=>(v as num).toDouble()).toList();
      if(!valid(values))throw const FormatException('Invalid resistance levels');
      return List.unmodifiable(values);
    }
    return ChartResistanceSettings(levels:read(raw['levels']),timeLevels:read(raw['timeLevels']),
      showTrendLine:raw['trend'] as bool,reverse:raw['reverse'] as bool,fullCircle:raw['circle'] as bool);
  }
  static List<double>? parse(String text){
    final result=<double>[];
    for(final part in text.trim().split(RegExp(r'[,;\s،]+'))){
      final v=double.tryParse(part);if(v==null)return null;result.add(v);
    }
    return valid(result)?List.unmodifiable(result):null;
  }
}

class ChartPattern {
  const ChartPattern({
    required this.tool,
    required this.start,
    required this.end,
    this.offsetAnchor,
    this.colorValue = 0xFF3467E9,
    this.strokeWidth = 1.5,
    this.strokeStyle=ChartStrokeStyle.solid,
    this.strokeOpacity=1,
    this.hidden=false,
    this.showLabels = true,
    this.fibSettings=const ChartFibSettings(),
    this.pitchforkSettings=const ChartPitchforkSettings(),
    this.channelSettings=const ChartChannelSettings(),
    this.timeZoneSettings=const ChartTimeZoneSettings(),
    this.resistanceSettings=ChartResistanceSettings.standard,
  });

  final ChartDrawingTool tool;
  final ChartAnchor start;
  final ChartAnchor end;
  /// Third source-price/bar anchor, only for a parallel channel.
  final ChartAnchor? offsetAnchor;
  final int colorValue;
  final double strokeWidth;
  final ChartStrokeStyle strokeStyle;
  final double strokeOpacity;
  final bool hidden;
  final bool showLabels;
  final ChartFibSettings fibSettings;
  final ChartPitchforkSettings pitchforkSettings;
  final ChartChannelSettings channelSettings;
  final ChartTimeZoneSettings timeZoneSettings;
  final ChartResistanceSettings resistanceSettings;

  /// Fibonacci prices are based on the two selected historical prices only.
  /// No future bars are examined to compute these levels.
  static const fibonacciRatios = <double>[
    0, .236, .382, .5, .618, .786, 1,
  ];

  static const extensionRatios = <double>[0, .382, .618, 1, 1.272, 1.618, 2, 2.618, 3.618, 4.236];
  List<double> get ratios => fibSettings.levels ?? (tool == ChartDrawingTool.fibonacciExtension
      ? extensionRatios : fibonacciRatios);

  double fibonacciPrice(double ratio) =>
      (tool == ChartDrawingTool.fibonacciExtension ? (offsetAnchor?.price ?? start.price) : start.price) +
      (end.price - start.price) * (fibSettings.reverse?1-ratio:ratio);

  double get priceChange => end.price - start.price;
  double? get percentChange => start.price == 0 ? null : priceChange / start.price * 100;
  int get barsBetween => (end.index - start.index).abs();

  ChartPattern shifted(int olderCount) => ChartPattern(
      tool: tool,
      start: start.shifted(olderCount),
      end: end.shifted(olderCount),
      offsetAnchor: offsetAnchor?.shifted(olderCount),
      colorValue: colorValue,
      strokeWidth: strokeWidth,
      strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,
      showLabels: showLabels, fibSettings:fibSettings,pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings);

  ChartPattern reanchored(int startIndex, int endIndex,
      {int? offsetIndex}) => ChartPattern(
      tool: tool,
      start: ChartAnchor(startIndex, start.price),
      end: ChartAnchor(endIndex, end.price),
      offsetAnchor: offsetAnchor == null ? null
          : ChartAnchor(offsetIndex ?? offsetAnchor!.index, offsetAnchor!.price),
      colorValue: colorValue,
      strokeWidth: strokeWidth,
      strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,
      showLabels: showLabels, fibSettings:fibSettings,pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings);

  ChartPattern moved(int bars, double priceDelta) => ChartPattern(
      tool: tool,
      start: start.moved(bars, priceDelta),
      end: end.moved(bars, priceDelta),
      offsetAnchor: offsetAnchor?.moved(bars, priceDelta),
      colorValue: colorValue,
      strokeWidth: strokeWidth,
      strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,
      showLabels: showLabels, fibSettings:fibSettings,pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings);

  /// Edit one real price/bar anchor without shifting the other endpoint.
  /// This also preserves the drawing style and Fibonacci level direction.
  ChartPattern withEndpoint(ChartAnchorEndpoint endpoint, ChartAnchor anchor) =>
      ChartPattern(
        tool: tool,
        start: endpoint == ChartAnchorEndpoint.start ||
                (tool.oneAnchor && endpoint == ChartAnchorEndpoint.end) ? anchor : start,
        end: endpoint == ChartAnchorEndpoint.end ||
                (tool.oneAnchor && endpoint == ChartAnchorEndpoint.start)
            ? anchor : end,
        offsetAnchor: endpoint == ChartAnchorEndpoint.offset
            ? anchor : offsetAnchor,
        colorValue: colorValue,
        strokeWidth: strokeWidth,
      strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,
        showLabels: showLabels,
        fibSettings:fibSettings,pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings,
      );

  ChartPattern styled({int? colorValue, double? strokeWidth, ChartStrokeStyle? strokeStyle,double? strokeOpacity,bool? hidden,bool? showLabels,ChartFibSettings? fibSettings,ChartPitchforkSettings? pitchforkSettings,ChartChannelSettings? channelSettings,ChartTimeZoneSettings? timeZoneSettings,ChartResistanceSettings? resistanceSettings}) =>
      ChartPattern(
        tool: tool,
        start: start,
        end: end,
        offsetAnchor: offsetAnchor,
        colorValue: colorValue ?? this.colorValue,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        strokeStyle:strokeStyle??this.strokeStyle,strokeOpacity:strokeOpacity??this.strokeOpacity,hidden:hidden??this.hidden,
        showLabels: showLabels ?? this.showLabels,
        fibSettings:fibSettings??this.fibSettings,
        pitchforkSettings:pitchforkSettings??this.pitchforkSettings,
        channelSettings:channelSettings??this.channelSettings,
        timeZoneSettings:timeZoneSettings??this.timeZoneSettings,
        resistanceSettings:resistanceSettings??this.resistanceSettings,
      );

  /// Switch among verified pitchfork geometries without moving source anchors
  /// or resetting the selected levels, extension, color and line width.
  ChartPattern? withPitchforkTool(ChartDrawingTool next) {
    if (!tool.pitchforkTool || !next.pitchforkTool || offsetAnchor == null) return null;
    return ChartPattern(tool:next,start:start,end:end,offsetAnchor:offsetAnchor,
      colorValue:colorValue,strokeWidth:strokeWidth,strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,showLabels:showLabels,
      fibSettings:fibSettings,pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings);
  }

  /// Replace the geometry after a validated edit without resetting any
  /// style, level list, reversal flag or extension setting.
  ChartPattern withAnchors({required ChartAnchor first, required ChartAnchor last,
      ChartAnchor? third}) => ChartPattern(
        tool: tool, start: first, end: tool.oneAnchor ? first : last,
        offsetAnchor: third, colorValue: colorValue,
        strokeWidth: strokeWidth, strokeStyle:strokeStyle,strokeOpacity:strokeOpacity,hidden:hidden,showLabels: showLabels, fibSettings: fibSettings,
        pitchforkSettings:pitchforkSettings,channelSettings:channelSettings,timeZoneSettings:timeZoneSettings,resistanceSettings:resistanceSettings);

  /// Apply all coordinate edits atomically. Only revealed source bars are valid.
  ChartPattern? withCoordinates({required ChartAnchor first,required ChartAnchor last,
      ChartAnchor? third,required int revealedCount}) {
    bool valid(ChartAnchor a)=>a.index>=0&&a.index<revealedCount&&a.price.isFinite&&a.price>0;
    if(!valid(first)||!valid(last)||tool.threeAnchors!=(third!=null)||
      (third!=null&&!valid(third)))return null;
    // Reapplying identical normalized coordinates must not consume Undo
    // history or discard Redo in the editor.
    bool same(ChartAnchor a, ChartAnchor b) =>
        a.index == b.index && a.price == b.price;
    final endInput = tool.oneAnchor ? first : last;
    final currentThird = offsetAnchor;
    final sameThird = third == null
        ? currentThird == null
        : currentThird != null && same(currentThird, third);
    final sameFirst = same(start, first);
    final sameLast = same(end, endInput);
    if (sameFirst && sameLast && sameThird) return this;
    // A dialog parses every field, but only changed coordinates become new
    // anchors. Preserve untouched geometry when editing just one point.
    return withAnchors(
      first: sameFirst ? start : first,
      last: sameLast ? end : last,
      third: sameThird ? currentThird : third,
    );
  }

  /// A replayed historical series may show only a prefix. Never display an
  /// annotation whose endpoint refers to an as-yet-unrevealed candle.
  /// Hidden objects remain in the object tree and in saved workspaces.
  bool renderedAt(int revealedCount)=>!hidden&&visibleAt(revealedCount);

  bool visibleAt(int revealedCount) =>
      isRevealedDrawingAnchor(start.index, revealedCount) &&
      isRevealedDrawingAnchor(end.index, revealedCount) &&
      (offsetAnchor == null ||
          isRevealedDrawingAnchor(offsetAnchor!.index, revealedCount));
}
