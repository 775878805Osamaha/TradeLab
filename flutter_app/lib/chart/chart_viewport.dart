import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'chart_sma.dart';
import 'chart_price_text_formatter.dart';

enum ChartPriceReferenceMode { price, percent, indexed100 }

/// One authoritative transform for candles, overlays, drawing geometry and
/// pointer hit tests. Normalization affects display labels, never OHLC.
class ChartPriceScale {
  const ChartPriceScale(this.minimum, this.maximum, this.height, {
    this.logarithmic = false, this.inverted = false,
    this.referenceMode = ChartPriceReferenceMode.price, this.referencePrice,
  });
  final double minimum, maximum, height;
  final bool logarithmic, inverted;
  final ChartPriceReferenceMode referenceMode;
  final double? referencePrice;

  bool get usesLogarithmic => logarithmic && minimum > 0 &&
      maximum > minimum && minimum.isFinite && maximum.isFinite;
  bool get usesRelativeScale => !usesLogarithmic &&
      referenceMode != ChartPriceReferenceMode.price &&
      referencePrice != null && referencePrice!.isFinite && referencePrice! > 0;

  double axisValue(double marketPrice) {
    if (!usesRelativeScale) return marketPrice;
    final index = marketPrice / referencePrice! * 100;
    return referenceMode == ChartPriceReferenceMode.percent ? index - 100 : index;
  }

  double marketPriceForAxisValue(double value) => !usesRelativeScale ? value :
      referencePrice! * (referenceMode == ChartPriceReferenceMode.percent
        ? 1 + value / 100 : value / 100);

  String axisLabel(double marketPrice, int digits) {
    final value = axisValue(marketPrice);
    if (!value.isFinite) return '—';
    final text = ChartPriceTextFormatter.price(value, digits.clamp(0, 12).toInt());
    return usesRelativeScale && referenceMode == ChartPriceReferenceMode.percent
      ? '$text%' : text;
  }

  factory ChartPriceScale.visible(List<TradeCandle> candles, ChartViewport viewport,
      double width, double height, {
      int topMarginPercent = 8, int bottomMarginPercent = 8,
      bool includeSma = false, List<double?>? smaValues, List<double?>? emaValues,
      List<List<double?>> overlays = const [],
      bool logarithmic = false, bool inverted = false,
      ChartPriceReferenceMode referenceMode = ChartPriceReferenceMode.price}) {
    if (candles.isEmpty || !width.isFinite || width <= 0 ||
        !viewport.barWidth.isFinite || viewport.barWidth <= 0 ||
        !viewport.scrollBars.isFinite || !viewport.rightMarginBars.isFinite) {
      return ChartPriceScale(0, 1, height, inverted: inverted);
    }
    final (start,end)=sourceRange(viewport,width,candles.length);
    var minPrice = double.infinity, maxPrice = double.negativeInfinity;
    final series = <List<double?>>[
      if (smaValues != null && smaValues.length == candles.length) smaValues,
      if (emaValues != null && emaValues.length == candles.length) emaValues,
      for (final line in overlays) if (line.length == candles.length) line,
    ];
    void include(double? value) {
      if (value == null || !value.isFinite) return;
      minPrice = math.min(minPrice, value);
      maxPrice = math.max(maxPrice, value);
    }
    for (var i = start; i < end; i++) {
      include(candles[i].low);
      include(candles[i].high);
      if (includeSma && (smaValues == null || smaValues.length != candles.length)) {
        include(ChartSma.at(candles, i, 12));
      }
      for (final line in series) { include(line[i]); }
    }
    if (!minPrice.isFinite || !maxPrice.isFinite) {
      return ChartPriceScale(0, 1, height, inverted: inverted);
    }
    final visibleFraction = (1 - (topMarginPercent + bottomMarginPercent) / 100)
      .clamp(.2, 1.0);
    final lowerMargin = inverted ? topMarginPercent : bottomMarginPercent;
    final upperMargin = inverted ? bottomMarginPercent : topMarginPercent;
    if (logarithmic && minPrice > 0 && maxPrice > 0) {
      final low = math.log(minPrice), high = math.log(maxPrice);
      final dataSpan = high - low;
      final basisSpan = math.max(dataSpan, 1e-5);
      final halfPadding = (basisSpan - dataSpan) / 2;
      final span = basisSpan / visibleFraction;
      final paddedLower = math.exp(low - halfPadding - span * lowerMargin / 100);
      final paddedUpper = math.exp(high + halfPadding + span * upperMargin / 100);
      // Padding must not turn positive real prices into a broken or linear
      // scale at the limits of double. Keep actual extrema inside the domain.
      final lower = paddedLower == 0
          ? double.minPositive
          : math.min(minPrice, paddedLower);
      final upper = paddedUpper.isInfinite
          ? double.maxFinite
          : math.max(maxPrice, paddedUpper);
      if (lower == upper) {
        // At the smallest subnormal, both exponentials can round to the
        // same representable value even after padding.
        final doubled = upper * 2;
        if (doubled.isFinite && doubled > upper) {
          return ChartPriceScale(lower, doubled, height, logarithmic: true,
            inverted: inverted);
        }
      }
      if (lower > 0 && upper > lower && upper.isFinite) {
        return ChartPriceScale(lower, upper, height, logarithmic: true,
          inverted: inverted);
      }
    }
    final dataSpan = maxPrice - minPrice;
    final basisSpan =
        math.max(dataSpan, math.max(maxPrice.abs() * .00001, 1e-12));
    // A flat window still needs a real, nonzero display domain when the
    // user sets both margins to zero. Do not alter the source candles.
    final halfPadding = (basisSpan - dataSpan) / 2;
    final span = basisSpan / visibleFraction;
    final base = candles[start].close;
    return ChartPriceScale(minPrice - halfPadding - span * lowerMargin / 100,
      maxPrice + halfPadding + span * upperMargin / 100, height, inverted: inverted,
      referenceMode: referenceMode,
      referencePrice: base.isFinite && base > 0 ? base : null);
  }

  /// Effective price-domain window shared by the exact calculator and memo.
  static (int,int) sourceRange(ChartViewport viewport,double width,int count){
    if(count<=0||!width.isFinite||width<=0||!viewport.barWidth.isFinite||
      viewport.barWidth<=0||!viewport.scrollBars.isFinite||!viewport.rightMarginBars.isFinite){
      return (0,0);
    }
    final (start,end)=viewport.visibleIndices(plotWidth:width,candleCount:count,overdraw:0);
    if(start<end)return (start,end);
    // Intentional blank space still uses an authentic loaded price domain.
    final columns=math.min(count,math.max(1,(width/viewport.barWidth).ceil()));
    final latest = viewport._rightMarginFor(width, viewport.barWidth) >= viewport.scrollBars;
    return latest?(count-columns,count):(0,columns);
  }

  double Function(double) prepareYForFrame() {
    if (!usesLogarithmic) return y;
    final high = math.log(maximum), span = high - math.log(minimum);
    return (double p) {
      if (p <= 0) return inverted ? -height * 2 : height * 3;
      final v = (high - math.log(p)) / span * height;
      return inverted ? height - v : v;
    };
  }

  double y(double price) {
    if (usesLogarithmic && price <= 0) return inverted ? -height * 2 : height * 3;
    final v = usesLogarithmic
      ? (math.log(maximum) - math.log(price)) /
        (math.log(maximum) - math.log(minimum)) * height
      : (maximum - price) / (maximum - minimum) * height;
    return inverted ? height - v : v;
  }

  double price(double y) {
    final f = (inverted ? height - y : y) / height;
    return usesLogarithmic ? math.exp(math.log(maximum) -
      f * (math.log(maximum) - math.log(minimum))) :
      maximum - f * (maximum - minimum);
  }

  /// A chart-relative level is measured from the low-price end of this
  /// axis, not the bottom edge of the screen. Inverting the axis mirrors
  /// its position without changing the price represented by the level.
  double yForPriceFraction(double fraction) {
    final level = fraction.isFinite ? fraction.clamp(0.0, 1.0) : .5;
    return height * (inverted ? level : 1 - level);
  }

  double? translatedPrice(double marketPrice, double deltaY) {
    if (!marketPrice.isFinite || !deltaY.isFinite || height <= 0 ||
        !height.isFinite || maximum <= minimum ||
        (usesLogarithmic && marketPrice <= 0)) return null;
    if (deltaY == 0) return marketPrice;
    final next = price(y(marketPrice) + deltaY);
    return next.isFinite && (!usesLogarithmic || next > 0) ? next : null;
  }

  ChartPriceScale withHeight(double value) => ChartPriceScale(minimum, maximum,
    value, logarithmic: logarithmic, inverted: inverted,
    referenceMode: referenceMode, referencePrice: referencePrice);

  /// Dragging the right axis zooms vertically about the touched source price.
  ChartPriceScale dragPriceAxis({required double deltaY, required double focalY}) {
    if (!deltaY.isFinite || !focalY.isFinite || !height.isFinite ||
        height <= 0 || deltaY == 0) return this;
    final log = usesLogarithmic;
    final low = log ? math.log(minimum) : minimum;
    final high = log ? math.log(maximum) : maximum;
    final span = high - low;
    if (!span.isFinite || span <= 0) return this;
    final nextSpan = (span * math.exp(deltaY.clamp(-120.0, 120.0) / 240))
      .clamp(log ? 1e-8 : math.max(1e-12, maximum.abs() * 1e-11),
        log ? 100.0 : 1e15).toDouble();
    final anchor = focalY.clamp(0.0, height).toDouble();
    final p = price(anchor);
    final coordinate = log ? math.log(p) : p;
    final fraction = inverted ? 1 - anchor / height : anchor / height;
    final a = coordinate - (1 - fraction) * nextSpan;
    final b = coordinate + fraction * nextSpan;
    final min = log ? math.exp(a) : a, max = log ? math.exp(b) : b;
    if (!min.isFinite || !max.isFinite || max <= min || (log && min <= 0)) return this;
    return ChartPriceScale(min, max, height, logarithmic: log,
      inverted: inverted, referenceMode: referenceMode, referencePrice: referencePrice);
  }
}

/// One-entry memo for unchanged candle domains. Crosshair moves and fractional
/// pans that do not cross a candle boundary reuse the same computed bounds.
/// Callers pass immutable source and indicator snapshots.
class ChartPriceScaleMemo {
  Object? _key;
  List<TradeCandle>? _candles;
  List<List<double?>> _series=const [];
  ChartPriceScale? _result;
  int _calculations=0;
  int get calculations=>_calculations;

  ChartPriceScale valuesFor(List<TradeCandle> candles,ChartViewport viewport,
      double width,double height,{int topMarginPercent=8,int bottomMarginPercent=8,
      List<double?>? smaValues,List<double?>? emaValues,
      List<List<double?>> overlays=const [],bool logarithmic=false,bool inverted=false,
      ChartPriceReferenceMode referenceMode=ChartPriceReferenceMode.price}){
    final range=ChartPriceScale.sourceRange(viewport,width,candles.length);
    final series=<List<double?>>[
      if(smaValues!=null)smaValues,if(emaValues!=null)emaValues,...overlays,
    ];
    // Include role-presence as well as identity; empty/mismatched series
    // remain distinguishable and the reference algorithm decides eligibility.
    // Price bounds do not depend on the pane's pixel height. Reuse the
    // domain for readouts and pane resizes, then project it to each height.
    final key=(range,topMarginPercent,bottomMarginPercent,logarithmic,
      inverted,referenceMode,smaValues!=null,emaValues!=null);
    var same=series.length==_series.length;
    if(same){
      for(var i=0;i<series.length;i++){
        if(!identical(series[i],_series[i])){same=false;break;}
      }
    }
    if (identical(candles, _candles) && same && _key == key && _result != null) {
      final cached = _result!;
      // Keep the current projection as well as the domain. A split/rotation
      // followed by cursor motion must not allocate a new scale each frame.
      if (cached.height != height) _result = cached.withHeight(height);
      return _result!;
    }
    final next=ChartPriceScale.visible(candles,viewport,width,height,
      topMarginPercent:topMarginPercent,bottomMarginPercent:bottomMarginPercent,
      smaValues:smaValues,emaValues:emaValues,overlays:overlays,
      logarithmic:logarithmic,inverted:inverted,referenceMode:referenceMode);
    _key=key;_candles=candles;_series=List.unmodifiable(series);_result=next;
    _calculations++;
    return next;
  }
}

/// Price-chart horizontal viewport. Zero means the newest bar is at the right
/// price axis; negative scrolling leaves intentional space after the last bar.
/// Positive scrolling visits historical bars. Independent of Flutter so its
/// gesture mathematics can be unit tested.
class ChartViewport {
  const ChartViewport({this.barWidth = defaultBarWidth, this.scrollBars = 0,
    this.rightMarginBars = 0});

  final double barWidth;
  final double scrollBars;
  /// Permanent right-hand space, measured in actual candle columns. It does
  /// not modify source data, replay count or the historical scroll anchor.
  final double rightMarginBars;

  ChartViewport withRightMarginBars(double bars) => ChartViewport(
    barWidth: barWidth, scrollBars: scrollBars, rightMarginBars: bars);

  /// Apply the configured gap without changing the inspected/historical
  /// window. At the live edge the setting instead moves the latest candle
  /// by the requested padding. Respect the navigation bounds in both cases.
  ChartViewport withAdjustedRightMargin(double bars, {
    required double plotWidth,
    required int candleCount,
    bool preserveInspection = false,
  }) {
    if (!bars.isFinite || bars < 0 || bars == rightMarginBars) return this;
    final next = withRightMarginBars(bars);
    if (!_canNavigate(plotWidth, candleCount)) return next;
    final change = next._rightMarginFor(plotWidth, barWidth) -
        _rightMarginFor(plotWidth, barWidth);
    final proposed = scrollBars + (scrollBars > 0 || preserveInspection ? change : 0);
    return ChartViewport(barWidth: barWidth, rightMarginBars: bars,
      scrollBars: next._boundedScroll(proposed, plotWidth, candleCount, barWidth));
  }

  /// Reset only the time scale. A live chart follows its newest bar;
  /// a historical view keeps its center wherever the bounds allow.
  ChartViewport resetTimeScale({
    required double plotWidth,
    required int candleCount,
    double targetBarWidth = defaultBarWidth,
    bool retainLeadingHistory = false,
  }) {
    if (!_canNavigate(plotWidth, candleCount) || !targetBarWidth.isFinite ||
        targetBarWidth < minBarWidth || targetBarWidth > maxBarWidth ||
        barWidth == targetBarWidth) return this;
    if (scrollBars > 0) {
      return pinch(scale: targetBarWidth / barWidth,
        initialFocalX: plotWidth / 2, currentFocalX: plotWidth / 2,
        plotWidth: plotWidth, candleCount: candleCount,
        retainLeadingHistory: retainLeadingHistory);
    }
    return ChartViewport(barWidth: targetBarWidth,
      rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(scrollBars, plotWidth, candleCount, targetBarWidth,
        retainLeadingHistory: retainLeadingHistory));
  }

  static const defaultBarWidth = 10.0;
  static const minBarWidth = 5.0;
  static const maxBarWidth = 30.0;
  static const _minDataColumns = 3.0;

  // Keep the stored preference, but do not let padding consume the entire
  // plot when the viewport is narrow or the candle spacing is large.
  double _rightMarginFor(double plotWidth, double spacing) =>
    _rightMarginAtCapacity(plotWidth / spacing, spacing);

  double _rightMarginAtCapacity(double availableColumns, double spacing) {
    final configured = math.max(0.0, rightMarginBars);
    // Preserve the configured bar count at normal spacing. At large
    // spacing the padding may occupy half the pane, or its normal-size
    // pixel width when a larger gap was explicitly requested.
    final visualLimit = math.max(availableColumns * .5,
      configured * math.min(1.0, 10.0 / spacing));
    return math.min(configured,
      math.max(0.0, math.min(visualLimit, availableColumns - _minDataColumns)));
  }

  double chartX({
    required int index,
    required int candleCount,
    required double plotWidth,
  }) => plotWidth -
      (candleCount - scrollBars - index - .5 +
        _rightMarginFor(plotWidth, barWidth)) * barWidth;

  /// Converts an x-coordinate to the nearest candle index without clamping
  /// future whitespace to the last candle (important for Replay correctness).
  int? indexAt({required double x, required double plotWidth,
      required int candleCount}) {
    if (candleCount <= 0 || !x.isFinite || !plotWidth.isFinite ||
        plotWidth <= 0 || !barWidth.isFinite || barWidth <= 0 ||
        !scrollBars.isFinite || !rightMarginBars.isFinite ||
        x < 0 || x > plotWidth) return null;
    final column = (x - plotWidth) / barWidth +
        candleCount - scrollBars - .5 + _rightMarginFor(plotWidth, barWidth);
    if (!column.isFinite) return null;
    final index = column.round();
    return index < 0 || index >= candleCount ? null : index;
  }

  double get futurePaddingBars => rightMarginBars + math.max(0.0, -scrollBars);

  double _boundedScroll(double proposed, double plotWidth, int candleCount,
      double newWidth, {bool retainLeadingHistory = false}) {
    final columns = plotWidth / newWidth;
    final paddingRoom = math.max(0.0,
      columns - _minDataColumns - _rightMarginAtCapacity(columns, newWidth));
    final forwardSpace = math.min(math.max(1.0, columns * .68), paddingRoom);
    // The isolated Preview may stop at the leading edge of its verified
    // history instead of letting the oldest candle cross the entire plot.
    // Use exactly the same padding geometry as chartX, including its cap.
    final lastBarLimit = math.max(0, candleCount - 1).toDouble();
    final oldest = retainLeadingHistory
        ? math.min(lastBarLimit, math.max(0.0, candleCount - columns +
            _rightMarginAtCapacity(columns, newWidth)))
        : lastBarLimit;
    return proposed.clamp(-forwardSpace, oldest).toDouble();
  }

  ChartViewport pan({
    required double deltaX,
    required double plotWidth,
    required int candleCount,
    bool retainLeadingHistory = false,
  }) {
    if (!_canNavigate(plotWidth, candleCount) || !deltaX.isFinite ||
        deltaX == 0) return this;
    return ChartViewport(
      barWidth: barWidth, rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(scrollBars + deltaX / barWidth,
        plotWidth, candleCount, barWidth,
        retainLeadingHistory: retainLeadingHistory));
  }

  bool _canNavigate(double plotWidth, int candleCount) =>
      plotWidth.isFinite && plotWidth > 0 && candleCount > 0 &&
      barWidth.isFinite && barWidth > 0 &&
      scrollBars.isFinite && rightMarginBars.isFinite;

  /// Keeps the sample under the initial pinch focal point anchored while
  /// zooming. Moving both fingers together also pans the chart naturally.
  ChartViewport pinch({
    required double scale,
    required double initialFocalX,
    required double currentFocalX,
    required double plotWidth,
    required int candleCount,
    bool retainLeadingHistory = false,
  }) {
    if (!_canNavigate(plotWidth, candleCount) || !scale.isFinite || scale <= 0 ||
        !initialFocalX.isFinite || !currentFocalX.isFinite) return this;
    final width = (barWidth * scale).clamp(minBarWidth, maxBarWidth).toDouble();
    final anchoredScroll = _pinchScroll(plotWidth, initialFocalX, currentFocalX, width);
    return ChartViewport(
      barWidth: width,
      rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(anchoredScroll, plotWidth, candleCount, width,
          retainLeadingHistory: retainLeadingHistory),
    );
  }

  // The padding cap can change with bar spacing. Compensate for it in
  // the same anchor transform used by real pinches and their limit checks.
  double _pinchScroll(double plotWidth, double initialX, double currentX, double width) =>
    scrollBars + _rightMarginFor(plotWidth, width) - _rightMarginFor(plotWidth, barWidth) +
      (plotWidth - initialX) * (1 / barWidth - 1 / width) +
      (currentX - initialX) / width;

  /// A drag on the bottom ruler adjusts bar spacing independently from
  /// the price scale. The source bar at the initial finger x stays fixed
  /// unless history/whitespace bounds make that position unreachable.
  ChartViewport dragTimeAxis({required double deltaX, required double anchorX,
      required double plotWidth, required int candleCount,
      bool retainLeadingHistory = false}) {
    if (!deltaX.isFinite || !anchorX.isFinite || !plotWidth.isFinite ||
        plotWidth <= 0 || candleCount <= 0 || !barWidth.isFinite ||
        barWidth <= 0 || deltaX == 0) return this;
    final anchor = anchorX.clamp(0.0, plotWidth).toDouble();
    final factor = math.exp(deltaX.clamp(-120.0, 120.0) / 180);
    return pinch(scale: factor, initialFocalX: anchor,
      currentFocalX: anchor, plotWidth: plotWidth, candleCount: candleCount,
      retainLeadingHistory: retainLeadingHistory);
  }

  /// Reapply the scroll bound if the Preview resized or lost historical rows.
  /// This does not change bar spacing, the current right padding or data.
  ChartViewport retainHistoryAfterGeometryChange({
    required double plotWidth, required int candleCount,
  }) {
    if (!_canNavigate(plotWidth, candleCount)) return this;
    final bounded = _boundedScroll(scrollBars, plotWidth, candleCount, barWidth,
        retainLeadingHistory: true);
    return bounded == scrollBars ? this :
        ChartViewport(barWidth: barWidth, rightMarginBars: rightMarginBars,
            scrollBars: bounded);
  }

  /// Deliberate backward browsing can request an older page a few candles
  /// before the verified edge. This method never schedules a request.
  bool isNearLeadingHistory({
    required double plotWidth,
    required int candleCount,
    required double withinBars,
  }) {
    if (!_canNavigate(plotWidth, candleCount) || !withinBars.isFinite ||
        withinBars < 0) return false;
    return chartX(index: 0, candleCount: candleCount, plotWidth: plotWidth) >=
        -withinBars * barWidth;
  }

  /// An admitted older page prepends the given count and may evict only
  /// from the newer suffix. Preserve every surviving candle's x-position
  /// unless the geometry bound must clamp the resulting anchor.
  ChartViewport afterVerifiedHistoryPrepend({
    required double plotWidth,
    required int oldCount,
    required int newCount,
    required int prepended,
  }) {
    final overlap = newCount - prepended;
    if (!_canNavigate(plotWidth, newCount) || prepended < 1 ||
        overlap < 1 || overlap > oldCount) return this;
    return ChartViewport(
      barWidth: barWidth,
      rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(scrollBars - (oldCount - overlap),
          plotWidth, newCount, barWidth, retainLeadingHistory: true),
    );
  }

  /// Keep the same historical candle under the same x-coordinate after
  /// Range bars are regenerated from newly prepended BID ticks. Range bar
  /// counts and indices can both change when the starting price changes.
  /// This is intentionally separate from the regular gesture pan.
  ChartViewport remapHistoricalAnchor({
    required int oldCount,
    required int oldIndex,
    required int newCount,
    required int newIndex,
  }) {
    if (scrollBars <= 0 || oldCount < 1 || newCount < 1 ||
        oldIndex < 0 || oldIndex >= oldCount ||
        newIndex < 0 || newIndex >= newCount) {
      return this;
    }
    // chartX depends on (candleCount - scrollBars - index).
    // Preserve that expression at the same bar width and plot width.
    final remapped = scrollBars +
        (newCount - oldCount) - (newIndex - oldIndex);
    return ChartViewport(
      barWidth: barWidth,
      rightMarginBars: rightMarginBars,
      scrollBars: remapped.clamp(0.0, (newCount - 1).toDouble()).toDouble(),
    );
  }

  /// Center a confirmed candle without changing zoom, source or replay count.
  ChartViewport focusBar({required int index, required double plotWidth,
      required int candleCount}) {
    if (index < 0 || index >= candleCount ||
        !_canNavigate(plotWidth, candleCount)) return this;
    final columns = plotWidth / barWidth;
    if (!columns.isFinite) return this;
    final proposed = candleCount - index - .5 +
        _rightMarginAtCapacity(columns, barWidth) - columns * .5;
    return ChartViewport(barWidth: barWidth, rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(proposed, plotWidth, candleCount, barWidth));
  }

  /// Fit an inclusive source interval on screen without altering candle data
  /// or exposing future bars. If the interval exceeds supported zoom limits,
  /// return null rather than claiming it is entirely visible.
  ChartViewport? fitRange({required int first,required int last,
      required double plotWidth,required int candleCount}){
    if(!_canNavigate(plotWidth,candleCount)||first<0||last<first||last>=candleCount)return null;
    final span=last-first+1;
    final width=math.min(maxBarWidth,plotWidth/(span+1));
    if(width<minBarWidth||!width.isFinite)return null;
    final center=(first+last)/2;
    final proposed = candleCount - center - .5 + _rightMarginFor(plotWidth, width) -
        plotWidth / (2 * width);
    final next=ChartViewport(barWidth:width,rightMarginBars:rightMarginBars,
      scrollBars:_boundedScroll(proposed,plotWidth,candleCount,width));
    final left=next.chartX(index:first,candleCount:candleCount,plotWidth:plotWidth)-width/2;
    final right=next.chartX(index:last,candleCount:candleCount,plotWidth:plotWidth)+width/2;
    return left>=-1e-7&&right<=plotWidth+1e-7?next:null;
  }

  /// Preserve the inspected candle at its proportional x, or preserve the
  /// middle of a scrolled view. An uninspected live view stays at the latest
  /// candle. Bar spacing and the stored margin are never rewritten.
  ChartViewport resized({
    required double oldWidth,
    required double newWidth,
    required int candleCount,
    int? inspectedIndex,
  }) {
    if (!_canNavigate(oldWidth, candleCount) || !_canNavigate(newWidth, candleCount) ||
        oldWidth == newWidth) return this;
    final inspectedX = inspectedIndex == null || inspectedIndex < 0 ||
        inspectedIndex >= candleCount ? null : chartX(index: inspectedIndex,
          candleCount: candleCount, plotWidth: oldWidth);
    final anchor = inspectedX != null && inspectedX.isFinite &&
        inspectedX >= 0 && inspectedX <= oldWidth ? inspectedX : null;
    if (anchor == null && scrollBars == 0) return this;
    final oldX = anchor ?? oldWidth / 2;
    final ratio = oldX / oldWidth;
    final desired = scrollBars +
        _rightMarginFor(newWidth, barWidth) - _rightMarginFor(oldWidth, barWidth) +
        (oldWidth - newWidth) * (1 - ratio) / barWidth;
    return ChartViewport(barWidth: barWidth, rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(desired, newWidth, candleCount, barWidth));
  }

  ChartViewport jumpToLatest() => ChartViewport(
    barWidth: barWidth, rightMarginBars: rightMarginBars);

  /// A new broker-closed bar should follow the right edge only when the user
  /// is already at the latest candle. Preserve the visible time anchor both
  /// when inspecting history (positive scroll) and when the user deliberately
  /// leaves whitespace to the right of the final candle (negative scroll).
  /// An active inspection can pin even the current right-edge viewport.
  /// The caller releases that pin through the existing jump-to-latest action.
  ChartViewport afterAppending(int appended,{bool preserveAnchor=false}) {
    if (appended <= 0 || (scrollBars == 0 && !preserveAnchor)) return this;
    return ChartViewport(
      barWidth: barWidth,
      rightMarginBars: rightMarginBars,
      scrollBars: scrollBars + appended,
    );
  }

  /// Replay's revealed history is a prefix, not a new market-data series.
  /// Follow the live edge when it was followed before. Otherwise preserve
  /// the screen x of previously visible history, clamped to the new prefix.
  ChartViewport afterReplaySeek({required int oldCount, required int newCount,
      required double plotWidth}) {
    if (!_canNavigate(plotWidth, newCount) || oldCount <= 0 ||
        oldCount == newCount || scrollBars == 0) return this;
    return ChartViewport(barWidth: barWidth, rightMarginBars: rightMarginBars,
      scrollBars: _boundedScroll(scrollBars + newCount - oldCount,
        plotWidth, newCount, barWidth));
  }

  /// Inclusive first and exclusive last candidate indices, with a small
  /// overdraw margin so thin wicks never pop in at the boundaries.
  (int, int) visibleIndices({
    required double plotWidth,
    required int candleCount,
    int overdraw = 2,
  }) {
    if (overdraw < 0) return (0, 0);
    if (candleCount <= 0 || !plotWidth.isFinite || plotWidth <= 0 ||
        !barWidth.isFinite || barWidth <= 0 ||
        !scrollBars.isFinite || !rightMarginBars.isFinite) return (0, 0);
    final edge = candleCount - scrollBars + _rightMarginFor(plotWidth, barWidth);
    if (!edge.isFinite) return (0, 0);
    // Candle cells intersect [0, plotWidth]; paint may request extra
    // columns for line continuity, but price statistics must not.
    final from = (edge - plotWidth / barWidth - overdraw)
        .clamp(0.0, candleCount.toDouble()).floor();
    final to = (edge + overdraw).clamp(0.0, candleCount.toDouble()).ceil();
    return (from, math.max(from, to));
  }

  @override
  bool operator ==(Object other) => other is ChartViewport &&
      other.barWidth == barWidth && other.scrollBars == scrollBars &&
      other.rightMarginBars == rightMarginBars;

  @override
  int get hashCode => Object.hash(barWidth, scrollBars, rightMarginBars);
}

/// Resolves a crosshair position to one source candle and its exact x.
/// The price/time markers must not claim a different candle than the vertical
/// crosshair line when bars become as narrow as 3px on an Android phone.
///
/// Whitespace to the right of the last broker/Replay candle stays whitespace:
/// no synthetic future index or timestamp is returned.
class ChartCrosshairSnap {
  const ChartCrosshairSnap._();

  /// Preserve the selected source candle across a viewport/width change.
  /// A whitespace cursor is not a source candle and must not accidentally
  /// become one after resizing. An off-screen selection is dismissed.
  static double? remap({
    required ChartViewport previous,required ChartViewport next,
    required double touchX,required double oldWidth,required double newWidth,
    required int candleCount,
  }){
    if(!touchX.isFinite||!oldWidth.isFinite||!newWidth.isFinite||
      oldWidth<=0||newWidth<=0||touchX<0||touchX>oldWidth)return null;
    final selected=resolve(viewport:previous,touchX:touchX,
      plotWidth:oldWidth,candleCount:candleCount);
    final index=selected.index;
    if(index==null)return null;
    final x=next.chartX(index:index,candleCount:candleCount,plotWidth:newWidth);
    if(!x.isFinite||x<0||x>newWidth)return null;
    return resolve(viewport:next,touchX:x,plotWidth:newWidth,
      candleCount:candleCount).index==index?x:null;
  }

  static ({double x, int? index}) resolve({
    required ChartViewport viewport,
    required double touchX,
    required double plotWidth,
    required int candleCount,
    bool stickToVisible = false,
  }) {
    if (!touchX.isFinite || !plotWidth.isFinite || plotWidth <= 0) {
      return (x: 0, index: null);
    }
    final x = touchX.clamp(0.0, plotWidth).toDouble();
    if(touchX<0||touchX>plotWidth)return (x:x,index:null);
    if (stickToVisible && candleCount > 0) {
      // Use the renderer's exact positions. Inverting a storage-space
      // offset through floating point can exclude a center on the clip edge.
      double center(int i) => viewport.chartX(
          index: i, candleCount: candleCount, plotWidth: plotWidth);
      if (!viewport.barWidth.isFinite || viewport.barWidth <= 0 ||
          !(plotWidth / viewport.barWidth).isFinite || !center(0).isFinite || !center(candleCount - 1).isFinite) {
        return (x: x, index: null);
      }
      var start = 0;
      var end = candleCount;
      while (start < end) {
        final mid = start + ((end - start) >> 1);
        if (center(mid) < x) {
          start = mid + 1;
        } else {
          end = mid;
        }
      }
      int? best;
      var bestX = x;
      var distance = double.infinity;
      for (final i in [start - 1, start]) {
        if (i < 0 || i >= candleCount) continue;
        final candidate = center(i);
        if (candidate < 0 || candidate > plotWidth) continue;
        final gap = (candidate - x).abs();
        if (gap <= distance) {
          best = i;
          bestX = candidate;
          distance = gap;
        }
      }
      return (x: bestX, index: best);
    }
    final index = viewport.indexAt(
      x: x, plotWidth: plotWidth, candleCount: candleCount);
    if (index == null) return (x: x, index: null);
    final centerX = viewport.chartX(
      index: index, candleCount: candleCount, plotWidth: plotWidth);
    if (!centerX.isFinite || centerX < 0 || centerX > plotWidth) {
      // The closest candle center is beyond the visible clip. Do not pin a
      // label to an off-screen source candle or invent a visible timestamp.
      return (x: x, index: null);
    }
    return (x: centerX, index: index);
  }
}

/// Tracks one continuous touch session independently from the chart's OHLC.
 /// When a second finger joins after a pan, the pinch is rebased on the
 /// *current* viewport (not the original touch-down). The first two-finger
 /// update and the first one-finger update after lifting a finger are ignored:
 /// both are pointer-centroid changes, not deliberate chart movement.
class ChartTouchGesture {
  ChartViewport? _pinchOrigin;
  double _pinchOriginFocalX = 0;
  double _pinchOriginScale = 1;
  bool _pinching = false;
  int _multiPointerCount = 0;
  ChartViewport? _lastPinchResult;
  double? _lastPlotWidth;
  int? _lastCandleCount;

  bool hadMultiTouch = false;
  bool ignoredPointerTransition = false;
  double horizontalTravel = 0;

  ChartViewport update({
    required ChartViewport viewport,
    required int pointerCount,
    required double focalX,
    required double scale,
    required double deltaX,
    required double plotWidth,
    required int candleCount,
    bool retainLeadingHistory = false,
  }) {
    ignoredPointerTransition = false;
    if (pointerCount > 1) {
      hadMultiTouch = true;
      // Flutter may reset its scale and move the centroid abruptly when a
      // third finger joins a two-finger pinch, or when that finger leaves
      // and TWO fingers remain. The old pinch origin belongs to a different
      // pointer group and must never be reused after either transition.
      // On a valid transition the current viewport becomes the new origin
      // immediately, without swallowing an extra touch frame.
      if (_multiPointerCount != pointerCount) {
        _multiPointerCount = pointerCount;
        _pinchOrigin = null;
      }
      // Android can briefly report an invalid focal centroid while the
      // second pointer joins/leaves. Drop that *sample*, not the chart:
      // the first subsequent valid sample rebases pinch at today's viewport.
      if (!focalX.isFinite || !scale.isFinite || scale <= 0) {
        // An invalid sample can arrive *during* a valid Android pinch, not
        // only when the second finger first joins. Flutter's subsequent
        // centroid/scale may be rebased, so abandon the old gesture origin.
        // The next valid two-pointer sample must anchor to the viewport
        // visible now instead of jumping back to the stale origin.
        // Keep the active-pinching flag until the pointer count actually
        // drops. A direct two-to-one transition must still suppress its
        // first synthetic centroid delta, even after an invalid sample.
        _pinchOrigin = null;
        // Even when the *first* two-finger sample is corrupted, remember
        // that a multi-touch session began. Otherwise an immediate lift
        // falls through to one-finger pan and applies its synthetic centroid
        // delta as a real swipe, jumping the chart.
        _pinching = true;
        ignoredPointerTransition = true;
        return viewport;
      }
      // Source appends/prepends, orientation changes and other external
      // viewport updates must not resurrect a stale pre-update origin.
      if (_lastPinchResult != null && (_lastPinchResult != viewport ||
          _lastPlotWidth != plotWidth || _lastCandleCount != candleCount)) {
        _pinchOrigin = null;
      }
      if (!_pinching || _pinchOrigin == null) {
        _pinching = true;
        _pinchOrigin = viewport;
        _pinchOriginFocalX = focalX;
        _pinchOriginScale = scale;
        _lastPinchResult = viewport;
        _lastPlotWidth = plotWidth;
        _lastCandleCount = candleCount;
        ignoredPointerTransition = true;
        return viewport;
      }
      if (!scale.isFinite || scale <= 0 || !focalX.isFinite) {
        return viewport;
      }
      final origin = _pinchOrigin!;
      final ratio = scale / _pinchOriginScale;
      final next = origin.pinch(
        scale: ratio,
        initialFocalX: _pinchOriginFocalX,
        currentFocalX: focalX,
        plotWidth: plotWidth,
        candleCount: candleCount,
        retainLeadingHistory: retainLeadingHistory,
      );
      _lastPinchResult = next;
      _lastPlotWidth = plotWidth;
      _lastCandleCount = candleCount;
      // At a hard zoom/scroll limit, discard only the unreachable excess.
      // Reversing fingers then changes the displayed zoom on the very
      // next valid sample instead of unwinding invisible accumulated motion.
      final requestedWidth = origin.barWidth * ratio;
      final expectedScroll = origin._pinchScroll(
        plotWidth, _pinchOriginFocalX, focalX, next.barWidth);
      if (requestedWidth < ChartViewport.minBarWidth ||
          requestedWidth > ChartViewport.maxBarWidth ||
          (expectedScroll - next.scrollBars).abs() > 1e-9) {
        _pinchOrigin = next;
        _pinchOriginFocalX = focalX;
        _pinchOriginScale = scale;
      }
      return next;
    }
    if (_pinching) {
      _pinching = false;
      _pinchOrigin = null;
      _multiPointerCount = 0;
      _lastPinchResult = null;
      _lastPlotWidth = null;
      _lastCandleCount = null;
      ignoredPointerTransition = true;
      return viewport;
    }
    if (pointerCount != 1 || !deltaX.isFinite) return viewport;
    final next = viewport.pan(
      deltaX: deltaX, plotWidth: plotWidth, candleCount: candleCount,
      retainLeadingHistory: retainLeadingHistory,
    );
    // The finger may keep moving while the chart is clamped at oldest
    // history or the farthest permitted right whitespace. Counting its
    // raw delta as deliberate pan travel could start a pointless fling and
    // schedule animation frames even when NO source candle moved.
    //
    // Measure actual displacement of the viewport in screen pixels.
    // This also counts only the unblocked portion of a drag that hits a
    // historical boundary mid-gesture.
    final movedPixels =
        ((next.scrollBars - viewport.scrollBars) * viewport.barWidth).abs();
    // A clamped floating-point bound can differ from a serialized viewport
    // by only ~3.55e-14 display pixels; this is arithmetic noise, not a
    // gesture or a visible source-candle move. Do not start a fling from it.
    if (movedPixels.isFinite && movedPixels > 1e-9) {
      horizontalTravel += movedPixels;
    }
    return next;
  }
}

/// Only a deliberate one-finger pan can carry momentum into a chart fling.
/// Editing a drawing, pinching, empty history and reduced-motion settings
/// must never trigger a new autonomous scroll.
bool chartShouldFling({
  required double horizontalVelocity,
  required double horizontalTravel,
  required int candleCount,
  required bool multiTouch,
  required bool editingDrawing,
  required bool reducedMotion,
}) => horizontalVelocity.isFinite && horizontalTravel.isFinite &&
    horizontalVelocity.abs() >= 180 && horizontalTravel >= 14 &&
    candleCount > 1 &&
    !multiTouch && !editingDrawing && !reducedMotion;
