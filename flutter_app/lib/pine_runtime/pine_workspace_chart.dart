import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../chart/chart_viewport.dart';
import 'pine_workspace_heikin_ashi.dart';
import '../chart/chart_type_sheet.dart' show ChartKind;
import '../chart/chart_series_renderer.dart';
import '../chart/chart_price_text_formatter.dart';
import '../chart/chart_symbol_settings.dart';
import '../data/tradelab_data.dart';
import 'pine_chart_adapter.dart';
import 'pine_chart_overlay.dart';
import 'pine_confirmed_fill_overlay.dart';
import 'pine_replay_playback.dart';
import 'pine_workspace.dart';
import 'pine_viewport_gesture_pane.dart';
import 'pine_viewport_witness_chrome.dart';

/// Diagnostic chart for the isolated editor. This is not the production chart
/// and does not register a route or provider. Navigation is explicit QA opt-in.
final class PineWorkspaceChart extends StatefulWidget {
  const PineWorkspaceChart({
    super.key,
    required this.lanes,
    this.paperLevels = const [],
    this.historicalCandles = const [],
    this.fillAvailableSpace = false,
    this.navigationWitness = false,
    this.drawingWitness = false,
    this.verifiedTradedVolume = false,
    this.tradedVolumeIntervalMs,
    this.spotPriceDigits,
    this.spotQuantityDigits,
    this.adaptSpotPriceDigits = false,
    this.fullWitnessLabel,
    this.chartKind = ChartKind.candles,
    this.baselineLevel = .5,
    this.priceInput = ChartPriceInput.close,
    this.confirmedBrokerFills = const [],
    this.chartCandleFocus,
    this.confirmedLiveIntervalMs,
    this.onRequestOlderHistory,
    this.onCancelOlderHistory,
    this.drawingShelfScope,
    this.viewportBookmarkStore = const PineViewportBookmarkStore(),
    this.drawingRailStore = const PineDrawingRailStore(),
  })  : hiddenReplayPlotKeys = const {},
        playback = null,
        supplied = const [];
  const PineWorkspaceChart.replay({
    super.key,
    required this.playback,
    required this.supplied,
    this.hiddenReplayPlotKeys = const {},
    this.fillAvailableSpace = false,
    this.navigationWitness = false,
    this.drawingWitness = false,
    this.verifiedTradedVolume = false,
    this.tradedVolumeIntervalMs,
    this.spotPriceDigits,
    this.spotQuantityDigits,
    this.adaptSpotPriceDigits = false,
    this.fullWitnessLabel,
    this.chartKind = ChartKind.candles,
    this.baselineLevel = .5,
    this.priceInput = ChartPriceInput.close,
    this.confirmedBrokerFills = const [],
  })  : paperLevels = const [],
        drawingShelfScope = null,
        viewportBookmarkStore = const PineViewportBookmarkStore(),
        drawingRailStore = const PineDrawingRailStore(),
        chartCandleFocus = null,
        confirmedLiveIntervalMs = null,
        onRequestOlderHistory = null,
        onCancelOlderHistory = null,
        lanes = const [],
        historicalCandles = const [];

  /// Use the parent's bounded height in the integrated isolated experience.
  /// Legacy list/form witnesses retain their fixed height.
  final bool fillAvailableSpace;

  /// Confirmed provider candle snapshot before a script has been applied.
  final List<PineChartCandle> historicalCandles;
  final bool navigationWitness;
  final bool drawingWitness;
  final bool verifiedTradedVolume;
  /// UTC candle interval attested by the same source as traded volume.
  final int? tradedVolumeIntervalMs;
  final int? spotPriceDigits, spotQuantityDigits;
  final bool adaptSpotPriceDigits;
  final PineDrawingShelfScope? drawingShelfScope;
  final PineViewportBookmarkStore viewportBookmarkStore;
  final PineDrawingRailStore drawingRailStore;
  final ChartKind chartKind;
  final double baselineLevel;
  final ChartPriceInput priceInput;
  final List<({String label, double price, Color color})> paperLevels;
  final List<PineConfirmedFill> confirmedBrokerFills;
  final ValueListenable<PineChartCandle?>? chartCandleFocus;
  final int? confirmedLiveIntervalMs;
  final VoidCallback? onRequestOlderHistory;
  final VoidCallback? onCancelOlderHistory;

  /// Explicit preview chrome only. No symbol lookup or source substitution.
  final String? fullWitnessLabel;
  final List<PineWorkspaceLane> lanes;
  final PineReplayPlaybackFrame? playback;
  final List<PineChartCandle> supplied;

  /// Optional isolated studies consume these same authenticated results in
  /// their own units. All pre-existing chart callers leave the set empty.
  final Set<String> hiddenReplayPlotKeys;

  @override
  State<PineWorkspaceChart> createState() => _PineWorkspaceChartState();

  Widget _build(BuildContext context, PineWorkspaceHeikinAshi projection,
      bool showOhlc, VoidCallback toggleOhlc) {
    final runs = [
      for (final lane in lanes)
        if (lane.run != null) lane.run!,
    ];
    final replay = playback;
    final Iterable<PineChartCandle> revealed;
    final List<String> scriptKeys;
    if (replay != null) {
      if (replay.cursor <= 0 || replay.cursor > supplied.length) {
        return const SizedBox.shrink();
      }
      if (supplied[replay.cursor - 1].closeUtcMs !=
              replay.frame['time_close'] ||
          !supplied[replay.cursor - 1].confirmed) {
        return const Text('لا يطابق موضع Replay بيانات الشارت');
      }
      // Each overlay and gesture sees exactly the same validated prefix.
      // Construct a new snapshot when Replay presents a different cursor.
      try {
        revealed = PineChartPrefix.freeze(supplied.take(replay.cursor));
      } on FormatException {
        return const Text('لا يطابق موضع Replay بيانات الشارت');
      }
      scriptKeys = replay.drawings.keys
          .where((key) => !hiddenReplayPlotKeys.contains(key))
          .toList(growable: false);
    } else if (runs.isEmpty) {
      if (historicalCandles.isEmpty) return const SizedBox.shrink();
      try {
        revealed = PineChartPrefix.freeze(historicalCandles);
      } on FormatException {
        return const Text('تعذّر ترتيب بيانات الشارت');
      }
      scriptKeys = const [];
    } else {
      final first = runs.first;
      for (final run in runs.skip(1)) {
        if (run.symbol != first.symbol ||
            run.timeframe != first.timeframe ||
            run.revealed.length != first.revealed.length) {
          return const Text('لا يمكن عرض نتائج من سياقات مختلفة');
        }
        for (var i = 0; i < run.revealed.length; i++) {
          if (!identical(run.revealed[i], first.revealed[i])) {
            return const Text('لا يمكن عرض نتائج من سياقات مختلفة');
          }
        }
      }
      revealed = first.revealed;
      scriptKeys = const [];
    }
    final candles = List<TradeCandle>.unmodifiable(
      revealed.map((row) => row.candle),
    );
    final synthetic = chartKind == ChartKind.heikinAshi;
    // Only the already revealed prefix can enter the transform. Neither
    // strategy overlays, fills nor the raw market legend see these candles.
    if (!synthetic) projection.clear();
    final displayCandles = synthetic ? projection.reveal(candles) : candles;
    final syntheticNotice = Directionality.of(context) == TextDirection.rtl
        ? 'هايكين آشي · محسوبة | OHLC السوق'
        : 'Heikin-Ashi · synthetic | Market OHLC';
    final prefix = revealed is List<PineChartCandle>
        ? revealed
        : revealed.toList(growable: false);
    final brokerFills = confirmedBrokerFills
        .where((point) =>
            point.bar >= 0 &&
            point.bar < prefix.length &&
            identical(prefix[point.bar], point.candle))
        .toList(growable: false);
    final colors = Theme.of(context).colorScheme;
    final enhanced = navigationWitness && fullWitnessLabel != null;
    final fixedHeight = enhanced ? 300.0 : 168.0;
    final volumes = enhanced &&
            candles.every(
              (candle) =>
                  candle.sourceVolume != null &&
                  candle.sourceVolume!.isFinite &&
                  candle.sourceVolume! >= 0,
            )
        ? candles.map((candle) => candle.sourceVolume!).toList(growable: false)
        : null;
    final style = enhanced
        ? PineViewportWitnessStyle(
            calendarGrid: true,
            fling: true,
            editDrawings: drawingWitness,
            reserveCompactLegend: fillAvailableSpace,
            fitPriceLabels: fillAvailableSpace,
            priceWidth: fillAvailableSpace ? 55 : 64,
            timeHeight: fillAvailableSpace ? 23 : 22,
            chrome: PineViewportWitnessChrome(
              title: synthetic
                  ? "$syntheticNotice · $fullWitnessLabel"
                  : fullWitnessLabel!,
              volumeUnit: '',
              revealedVolumes: volumes,
              priceDigits: adaptSpotPriceDigits
                  ? ChartPriceTextFormatter.displayDigits(candles.last.close,
                      verified: spotPriceDigits)
                  : 2,
              volumeDigits: spotQuantityDigits,
              useQuantityFormatting: adaptSpotPriceDigits,
              // The runtime does not claim quote precision for imported matches.
              // Let Android's installed system font perform Latin/Arabic fallback.
              axisFontFamily: 'sans-serif',
            ),
          )
        : null;
    return Semantics(
      label:
          '${synthetic ? '$syntheticNotice. ' : ''}شارت Pine التجريبي، ${candles.length} شمعة و${replay == null ? runs.length : scriptKeys.length} مسار',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = fillAvailableSpace && constraints.hasBoundedHeight
              ? constraints.maxHeight
              : fixedHeight;
          if (!width.isFinite || width < 16 || height < 16 || candles.isEmpty) {
            return const SizedBox.shrink();
          }
          final showPair =
              synthetic && enhanced && height >= 150 && width >= 160;
          final stackPair =
              width < 360 || MediaQuery.textScalerOf(context).scale(11) > 14;
          final canExpand = height >= 208 && width >= 240;
          final expanded = canExpand && showOhlc;
          final summaryHeight = stackPair || canExpand ? 44.0 : 28.0;
          final pairHeight = summaryHeight + (expanded ? 88.0 : 0.0);
          final chartHeight = showPair ? height - pairHeight : height;
          final viewport = ChartViewport(
            barWidth: (width / (candles.length + 1)).clamp(6.0, 18.0),
            rightMarginBars: 0.5,
          );
          final scale = ChartPriceScale.visible(
            displayCandles,
            viewport,
            width,
            chartHeight,
          );
          Widget plot(
            ChartViewport viewport,
            ChartPriceScale scale,
            Size plotSize,
          ) {
            try {
              final paintedCandles = CustomPaint(
                painter: ChartSeriesRenderer.handles(chartKind)
                    ? PineWorkspacePriceStylePainter(candles, viewport, scale,
                        chartKind, colors.primary, baselineLevel, priceInput)
                    : PineWorkspaceCandlePainter(
                        displayCandles,
                        viewport,
                        scale,
                        enhanced
                            ? PineViewportWitnessChrome.up
                            : const Color(0xff00897b),
                        enhanced
                            ? PineViewportWitnessChrome.down
                            : const Color(0xffe53935),
                        nativeRaster: navigationWitness,
                        devicePixelRatio:
                            MediaQuery.devicePixelRatioOf(context),
                      ),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (enhanced)
                    paintedCandles
                  else
                    ColoredBox(
                      color: colors.surfaceContainerLowest,
                      child: paintedCandles,
                    ),
                  for (final run in runs)
                    PineChartOverlay(
                      frame: run.project(viewport, scale, plotSize.width),
                    ),
                  if (paperLevels.isNotEmpty)
                    IgnorePointer(
                      key: const Key('paper-level-overlay'),
                      child: _PaperOverlay(paperLevels, scale, plotSize),
                    ),
                  if (brokerFills.isNotEmpty)
                    IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('pine-confirmed-broker-fills'),
                        painter: PineConfirmedFillOverlay(
                          fills: brokerFills,
                          candleCount: candles.length,
                          viewport: viewport,
                          scale: scale,
                          outline: colors.surface,
                        ),
                      ),
                    ),
                  if (replay != null)
                    for (final key in scriptKeys)
                      PineChartOverlay(
                        showSingleConfirmedSample: fillAvailableSpace,
                        frame: PineChartFrame.projectPlayback(
                          playback: replay,
                          scriptKey: key,
                          revealed: revealed,
                          viewport: viewport,
                          priceScale: scale,
                          plotWidth: plotSize.width,
                        ),
                      ),
                ],
              );
            } on FormatException {
              return const Text('تعذّر عرض نتائج هذا السياق');
            }
          }

          if (navigationWitness) {
            final shelf = drawingShelfScope;
            final allowViewportBookmark = replay == null &&
                shelf != null &&
                fillAvailableSpace &&
                enhanced &&
                revealed.every((row) => row.confirmed);
            final pane = PineViewportGesturePane(
              viewportBookmarkStore: viewportBookmarkStore,
              drawingRailStore: drawingRailStore,
              viewportBookmarkScope: !allowViewportBookmark
                  ? null
                  : (
                      provider: 'BINANCE_SPOT',
                      symbol: shelf.symbol,
                      timeframe: shelf.timeframe,
                    ),
              witnessStyle: style,
              seriesIdentity: enhanced ? fullWitnessLabel : null,
              confirmedLiveIntervalMs: confirmedLiveIntervalMs,
              chartCandleFocus: replay == null && enhanced ? chartCandleFocus : null,
              onRequestOlderHistory: onRequestOlderHistory,
              onCancelOlderHistory: onCancelOlderHistory,
              candles: candles,
              revealedMarketCandles: enhanced ? prefix : const [],
              displayScaleCandles: synthetic ? displayCandles : null,
              drawingWitness: drawingWitness,
              regressionWitness:
                  enhanced && revealed.every((row) => row.confirmed),
              anchoredVwapWitness: enhanced &&
                  verifiedTradedVolume &&
                  (tradedVolumeIntervalMs ?? 0) > 0 &&
                  revealed.every((row) => row.confirmed),
              anchoredVwapIntervalMs: tradedVolumeIntervalMs,
              drawingShelfScope: replay == null ? drawingShelfScope : null,
              revealedOpenUtcMs: List<int>.unmodifiable(
                revealed.map((row) => row.openUtcMs),
              ),
              inspectionHeader: !showPair
                  ? null
                  : (_, inspected) {
                      final index = inspected ?? prefix.length - 1;
                      final source = prefix[index];
                      return SizedBox(
                        height: pairHeight,
                        child: _HaClosePair(
                          market: source.candle,
                          derived: displayCandles[index],
                          confirmed: source.confirmed,
                          inspected: inspected != null,
                          stacked: stackPair,
                          summaryHeight: summaryHeight,
                          expanded: expanded,
                          toggle: canExpand ? toggleOhlc : null,
                          utcMs: source.confirmed ? source.closeUtcMs : source.openUtcMs,
                        ),
                      );
                    },
              plot: plot,
            );
            final chart = enhanced
                ? ColoredBox(color: colors.surfaceContainerLowest, child: pane)
                : pane;
            return SizedBox(height: height, child: chart);
          }
          return SizedBox(
            height: height,
            child: plot(viewport, scale, Size(width, chartHeight)),
          );
        },
      ),
    );
  }
}

class _PineWorkspaceChartState extends State<PineWorkspaceChart> {
  final _heikinAshi = PineWorkspaceHeikinAshi();
  bool _showOhlc = false;

  @override
  void didUpdateWidget(covariant PineWorkspaceChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chartKind != widget.chartKind ||
        oldWidget.fullWitnessLabel != widget.fullWitnessLabel ||
        (oldWidget.playback == null) != (widget.playback == null)) {
      _showOhlc = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget._build(
      context, _heikinAshi, _showOhlc,
      () => setState(() => _showOhlc = !_showOhlc));
}

/// Presentation readout for the selected or latest revealed candle; it never feeds
/// scale, market quotes, order fills, Pine execution or drawing coordinates.
class _HaClosePair extends StatelessWidget {
  const _HaClosePair({
    required this.market,
    required this.derived,
    required this.confirmed,
    required this.inspected,
    required this.stacked,
    required this.summaryHeight,
    required this.expanded,
    required this.toggle,
    required this.utcMs,
  });

  final TradeCandle market, derived;
  final bool confirmed, inspected, stacked;
  final int utcMs;
  final double summaryHeight;
  final bool expanded;
  final VoidCallback? toggle;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final theme = Theme.of(context);
    final marketLabel = confirmed
        ? (rtl ? 'إغلاق السوق' : 'Market close')
        : (rtl ? 'السوق الآن' : 'Market last');
    final displayLabel = rtl ? 'HA محسوب' : 'HA synthetic';
    final scope = inspected
        ? (rtl ? 'الشمعة المحددة' : 'Inspected candle')
        : (rtl ? 'أحدث شمعة ظاهرة' : 'Latest revealed candle');
    final closeTime = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true)
        .toIso8601String();
    final status = confirmed
        ? closeTime
        : (rtl
            ? 'شمعة غير مؤكدة · افتتاح $closeTime'
            : 'Unconfirmed candle · opened $closeTime');
    // Preview does not carry verified exchange tick digits alongside these
    // raw candles. Do not infer tick precision from chart-ruler formatting.
    String format(double value, bool synthetic) => synthetic
        ? ChartPriceTextFormatter.syntheticPrice(value)
        : value.isFinite ? value.toString() : '—';
    String ohlc(TradeCandle bar, bool synthetic) =>
        'O ${format(bar.open, synthetic)} · H ${format(bar.high, synthetic)} · '
        'L ${format(bar.low, synthetic)} · C ${format(bar.close, synthetic)}';
    Widget readout(String label, TradeCandle bar, String key, Color ink,
        {required bool synthetic}) {
      final caption = Text(label,
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(color: ink));
      final value = Text(format(bar.close, synthetic),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        key: ValueKey(key),
        style: theme.textTheme.labelSmall
            ?.copyWith(color: ink, fontWeight: FontWeight.w700));
      return Expanded(
        child: Semantics(
          label: '$scope · $status. $label: ${ohlc(bar, synthetic)}.',
          excludeSemantics: true,
          child: Tooltip(
            message: '$scope · $status\n$label · ${ohlc(bar, synthetic)}',
            excludeFromSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: stacked
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: caption)),
                        Expanded(child: FittedBox(
                          alignment: AlignmentDirectional.centerStart,
                          fit: BoxFit.scaleDown, child: value)),
                      ],
                    )
                  : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      Flexible(child: caption),
                      const SizedBox(width: 5),
                      Flexible(child: FittedBox(
                        alignment: AlignmentDirectional.centerStart,
                        fit: BoxFit.scaleDown, child: value)),
                    ]),
            ),
          ),
        ),
      );
    }
    Widget candleRow(String key, TradeCandle bar, bool synthetic) {
      final values = [bar.open, bar.high, bar.low, bar.close];
      return Row(
        key: ValueKey(key),
        textDirection: TextDirection.ltr,
        children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${const ['O', 'H', 'L', 'C'][i]} ${format(values[i], synthetic)}',
                    textDirection: TextDirection.ltr,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: synthetic
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
            bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Column(
        children: [
          SizedBox(
            height: summaryHeight,
            child: Row(
              key: const ValueKey('pine-workspace-ha-close-pair'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                readout(marketLabel, market, 'pine-workspace-ha-market-price',
                    theme.colorScheme.onSurface, synthetic: false),
                VerticalDivider(
                    width: 1,
                    thickness: 1,
                    indent: 4,
                    endIndent: 4,
                    color: theme.colorScheme.outlineVariant),
                readout(displayLabel, derived, 'pine-workspace-ha-derived-price',
                    theme.colorScheme.primary, synthetic: true),
                if (toggle != null)
                  SizedBox(
                    width: 44,
                    child: IconButton(
                      key: const ValueKey('pine-workspace-ha-toggle-ohlc'),
                      constraints: const BoxConstraints.tightFor(
                          width: 44, height: 44),
                      tooltip: expanded
                          ? (rtl ? 'طي مقارنة الشمعة' : 'Collapse OHLC comparison')
                          : (rtl ? 'عرض مقارنة الشمعة' : 'Show OHLC comparison'),
                      icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
                      onPressed: toggle,
                    ),
                  ),
              ],
            ),
          ),
          if (expanded)
            Expanded(
              child: Semantics(
                label: '$scope · $status. $marketLabel: ${ohlc(market, false)}. '
                    '$displayLabel: ${ohlc(derived, true)}.',
                excludeSemantics: true,
                child: Column(
                  children: [
                    Flexible(child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('$scope · $status'),
                    )),
                    Flexible(child: Text(rtl ? 'شمعة السوق الأصلية' : 'Raw market candle',
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Flexible(child: candleRow('pine-workspace-ha-market-ohlc', market, false)),
                    Flexible(child: Text(rtl ? 'شمعة HA المحسوبة' : 'Calculated HA candle',
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Flexible(child: candleRow('pine-workspace-ha-derived-ohlc', derived, true)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Draws an alternate representation of the revealed raw OHLC prefix.
final class PineWorkspacePriceStylePainter extends CustomPainter {
  const PineWorkspacePriceStylePainter(this.bars, this.viewport, this.scale,
      this.kind, this.ink, this.baselineLevel, this.priceInput);
  final List<TradeCandle> bars;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final ChartKind kind;
  final Color ink;
  final double baselineLevel;
  final ChartPriceInput priceInput;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || bars.isEmpty) return;
    final (first, end) = viewport.visibleIndices(
        plotWidth: size.width, candleCount: bars.length, overdraw: 1);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    ChartSeriesRenderer.paint(canvas, kind, bars, viewport, scale,
        const ChartSymbolSettings(), size.width, first, end,
        lineColor: ink, baselineLevel: baselineLevel, priceInput: priceInput);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PineWorkspacePriceStylePainter oldDelegate) =>
      oldDelegate.bars != bars ||
      oldDelegate.viewport != viewport ||
      oldDelegate.scale != scale ||
      oldDelegate.kind != kind ||
      oldDelegate.ink != ink ||
      oldDelegate.baselineLevel != baselineLevel ||
      oldDelegate.priceInput != priceInput;
}

final class PineWorkspaceCandlePainter extends CustomPainter {
  const PineWorkspaceCandlePainter(
    this.candles,
    this.viewport,
    this.scale,
    this.up,
    this.down, {
    this.nativeRaster = false,
    this.devicePixelRatio = 1,
    this.nativeLowerWickFloor = false,
  });
  final List<TradeCandle> candles;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final Color up, down;
  final bool nativeRaster;
  final double devicePixelRatio;

  /// Explicit isolated raster witness; no effect without nativeRaster.
  final bool nativeLowerWickFloor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..strokeWidth = 1;
    final halfBody = math.max(0.5, viewport.barWidth * 0.3);
    final (start, end) = viewport.visibleIndices(
      plotWidth: size.width,
      candleCount: candles.length,
      overdraw: 1,
    );
    final y = scale.prepareYForFrame();
    for (var index = start; index < end; index++) {
      final candle = candles[index];
      final x = viewport.chartX(
        index: index,
        plotWidth: size.width,
        candleCount: candles.length,
      );
      final open = y(candle.open), close = y(candle.close);
      final highY = y(candle.high), lowY = y(candle.low);
      if (!x.isFinite ||
          !open.isFinite ||
          !close.isFinite ||
          !highY.isFinite ||
          !lowY.isFinite) {
        continue;
      }
      final top = math.min(open, close);
      final rising = candle.close >= candle.open;
      if (nativeRaster && devicePixelRatio.isFinite && devicePixelRatio > 0) {
        // Raster snapping is display-only. Keep the same price/time transform
        // for drawing anchors, Replay, overlays and crosshair navigation.
        final dpr = devicePixelRatio;
        final column = (x * dpr).floorToDouble();
        final slot = viewport.barWidth * dpr;
        final pixels = math.max(
          1.0,
          math.min(
            math.max(1.0, slot.floorToDouble() - 1),
            (slot * .83).roundToDouble(),
          ),
        );
        final left = column - ((pixels - 1) / 2).floorToDouble();
        final wickTop = math.min(highY, lowY);
        final wickBottom = math.max(highY, lowY);
        final high = (wickTop * dpr).roundToDouble();
        // The fit is in physical pixel edges. Keep an optional conservative
        // bottom row for the isolated witness, without changing the body,
        // top wick, viewport, or the production rendering path.
        final low = nativeLowerWickFloor
            ? (wickBottom * dpr).floorToDouble()
            : (wickBottom * dpr).roundToDouble();
        final bodyTop = (top * dpr).roundToDouble();
        final bodyEnd = (math.max(open, close) * dpr).roundToDouble();
        paint.color =
            rising ? const Color(0xff089981) : const Color(0xfff23645);
        canvas.drawRect(
          Rect.fromLTRB(
            column / dpr,
            high / dpr,
            (column + 1) / dpr,
            math.max(high + 1, low + 1) / dpr,
          ),
          paint,
        );
        canvas.drawRect(
          Rect.fromLTRB(
            left / dpr,
            bodyTop / dpr,
            (left + pixels) / dpr,
            math.max(bodyTop + 1, bodyEnd + 1) / dpr,
          ),
          paint,
        );
        continue;
      }
      paint.color = rising ? up : down;
      canvas.drawLine(Offset(x, highY), Offset(x, lowY), paint);
      canvas.drawRect(
        Rect.fromLTRB(
          x - halfBody,
          top,
          x + halfBody,
          math.max(top + 1, math.max(open, close)),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PineWorkspaceCandlePainter oldDelegate) =>
      !identical(candles, oldDelegate.candles) ||
      viewport != oldDelegate.viewport ||
      scale != oldDelegate.scale ||
      up != oldDelegate.up ||
      down != oldDelegate.down ||
      nativeRaster != oldDelegate.nativeRaster ||
      nativeLowerWickFloor != oldDelegate.nativeLowerWickFloor ||
      devicePixelRatio != oldDelegate.devicePixelRatio;
}

/// Read-only annotations. Never expand the market scale to fit an order.
class _PaperOverlay extends StatelessWidget {
  const _PaperOverlay(this.levels, this.scale, this.size);
  final List<({String label, double price, Color color})> levels;
  final ChartPriceScale scale;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final y = scale.prepareYForFrame();
    final occupied = <double>[];
    final children = <Widget>[];
    for (final line in levels) {
      if (!line.price.isFinite || line.price <= 0) continue;
      final top = y(line.price);
      if (!top.isFinite || top < 0 || top >= size.height) continue;
      children.add(Positioned(
        left: 0, right: 0, top: top, height: 1,
        child: ColoredBox(color: line.color),
      ));
      if (occupied.any((value) => (value-top).abs() < 24)) continue;
      occupied.add(top);
      children.add(Positioned(
        left: 4, top: top < 22 ? top : top - 20,
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('${line.label} · ${line.price}',
              textDirection: TextDirection.ltr,
              style: TextStyle(color: line.color, fontSize: 11, fontWeight: FontWeight.w600)),
          ),
        ),
      ));
    }
    return Stack(children: children);
  }
}
