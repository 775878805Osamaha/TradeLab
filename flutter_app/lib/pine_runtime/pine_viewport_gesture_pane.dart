import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chart/chart_price_text_formatter.dart';
import '../chart/chart_axis_ticks.dart';
import '../chart/chart_annotations.dart' show ChartResistanceSettings;
import '../engineering_preview/preview34_glyph.dart';
import '../engineering_preview/preview34_ui.dart';
import '../chart/chart_viewport.dart';
import '../chart/drawing_anchor_step.dart';
import '../chart/drawing_tools_sheet.dart'
    show DrawingCatalogKind, DrawingToolGlyphPainter;
import '../data/tradelab_data.dart';
import '../data/secure_record_queue.dart';
import 'pine_inspection_description.dart';
import 'pine_viewport_witness_chrome.dart';
import 'pine_chart_adapter.dart' show PineChartCandle;
import 'pine_raw_drawing_magnet.dart';

import 'pine_drawing_layer_order.dart';

part 'pine_drawing_shelf.dart';
part 'pine_drawing_rail_favorites.dart';
part 'pine_visible_candle_inspector.dart';
part 'pine_loaded_candle_locator.dart';
part 'pine_viewport_bookmark.dart';
part 'pine_drawing_appearance.dart';
part 'pine_drawing_objects.dart';
part 'pine_price_channel.dart';
part 'pine_regression_trend.dart';
part 'pine_fib_extension.dart';
part 'pine_fib_time.dart';
part 'pine_anchored_vwap.dart';
part 'pine_position_drawing.dart';
part 'pine_direction_drawings.dart';
part 'pine_gann_geometry.dart';
part 'pine_harmonic_geometry.dart';
part 'pine_oriented_shapes.dart';
part 'pine_price_annotations.dart';
part 'pine_polyline_geometry.dart';
part 'pine_curved_geometry.dart';
part 'pine_freehand_geometry.dart';
part 'pine_wave_geometry.dart';
part 'pine_position_scenario.dart';
part 'pine_drawing_label_placement.dart';
part 'pine_drawing_coordinates.dart';
part 'pine_fib_resistance_geometry.dart';

typedef PineViewportPlot = Widget Function(
  ChartViewport viewport,
  ChartPriceScale scale,
  Size plotSize,
);

enum _GestureKind { plot, price, time, gutter }

enum _PlotDrag { horizontal, vertical }

/// Optional reference calibration for the isolated viewport only. Ratios and
/// tick geometry are logical pixels. No app route or runtime default uses it.
@immutable
final class PineViewportWitnessStyle {
  const PineViewportWitnessStyle({
    this.initialPrice,
    this.priceWidth = 64,
    this.timeHeight = 22,
    this.calendarGrid = false,
    this.fitPriceLabels = false,
    this.chrome,
    this.fling = false,
    this.editDrawings = false,
    this.reserveCompactLegend = false,
  });

  final ChartPriceScale? initialPrice;
  final double priceWidth;
  final double timeHeight;

  /// Paint below plot content; the opt-in plot must remain transparent.
  final bool calendarGrid, fitPriceLabels;
  final PineViewportWitnessChrome? chrome;
  final bool fling, editDrawings, reserveCompactLegend;
}

/// Opt-in workspace-only navigation. No market data is mutated or requested.
/// All children, gestures, and the rulers receive the same plot dimensions.
final class PineViewportGesturePane extends StatefulWidget {
  const PineViewportGesturePane({
    super.key,
    required this.candles,
    this.displayScaleCandles,
    required this.plot,
    this.revealedOpenUtcMs = const [],
    this.drawingWitness = false,
    this.regressionWitness = false,
    this.anchoredVwapWitness = false,
    this.anchoredVwapIntervalMs,
    this.initialViewport = const ChartViewport(rightMarginBars: 2),
    this.witnessStyle,
    this.seriesIdentity,
    this.drawingShelfScope,
    this.viewportBookmarkScope,
    this.viewportBookmarkStore = const PineViewportBookmarkStore(),
    this.drawingShelfStore = const PineDrawingShelfStore(),
    this.drawingRailStore = const PineDrawingRailStore(),
    this.confirmedLiveIntervalMs,
    this.chartCandleFocus,
    this.onRequestOlderHistory,
    this.onCancelOlderHistory,
    this.inspectionHeader,
    this.revealedMarketCandles = const [],
  });

  final List<TradeCandle> candles;
  /// Presentation-only candles, with the same indices. Raw candles remain
  /// authoritative for the market legend and inspected price.
  final List<TradeCandle>? displayScaleCandles;
  final PineViewportPlot plot;

  /// Optional readout of an index already admitted by the pane. A missing
  /// inspection denotes the latest revealed candle, not a new market lookup.
  final Widget Function(BuildContext, int?)? inspectionHeader;
  final List<PineChartCandle> revealedMarketCandles;
  final bool drawingWitness;
  final bool regressionWitness;
  final bool anchoredVwapWitness;
  final int? anchoredVwapIntervalMs;

  /// Timestamps from the already revealed candle prefix, never an external clock.
  final List<int> revealedOpenUtcMs;
  final ChartViewport initialViewport;
  final PineViewportWitnessStyle? witnessStyle;
  final Object? seriesIdentity;
  final PineDrawingShelfScope? drawingShelfScope;
  final PineDrawingShelfStore drawingShelfStore;
  final PineDrawingRailStore drawingRailStore;
  final PineViewportBookmarkScope? viewportBookmarkScope;
  final PineViewportBookmarkStore viewportBookmarkStore;

  /// Opt-in for the checked Spot close stream, never Replay or local data.
  final int? confirmedLiveIntervalMs;
  final ValueListenable<PineChartCandle?>? chartCandleFocus;

  /// The owner verifies/pins public historical pages. These callbacks are
  /// intent signals only; a standalone or Replay pane has no history client.
  final VoidCallback? onRequestOlderHistory;
  final VoidCallback? onCancelOlderHistory;

  static const priceWidth = 64.0;
  static const timeHeight = 22.0;

  @override
  State<PineViewportGesturePane> createState() =>
      _PineViewportGesturePaneState();
}

final class _PineViewportGesturePaneState extends State<PineViewportGesturePane>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late ChartViewport _viewport = widget.initialViewport;
  late ChartPriceScale? _manualPrice = widget.witnessStyle?.initialPrice;
  ChartTouchGesture? _plotGesture;
  final _horizontalScale = PineWitnessHorizontalScale();
  _GestureKind? _kind;
  _PlotDrag? _plotDrag;
  Offset? _plotDown;
  Offset? _lastPointer;
  Offset? _axisAnchor;
  late List<int> _axisTimes = PineWitnessTimeAxis.validated(
    widget.revealedOpenUtcMs,
    widget.candles.length,
  );
  final _scaleMemo = ChartPriceScaleMemo();
  (PineViewportPlot, ChartViewport, ChartPriceScale, Size)? _plotKey;
  Widget? _cachedPlot;

  Widget _plot(ChartPriceScale scale, Size size) {
    final key = (widget.plot, _viewport, scale, size);
    if (_plotKey != key) {
      _cachedPlot = RepaintBoundary(child: widget.plot(_viewport, scale, size));
      _plotKey = key;
    }
    return _cachedPlot!;
  }

  bool _drawing = false;
  bool _trendAngleSnap = false;
  bool _drawingMagnet = false;

  bool get _canMagnetDrawings =>
      widget.displayScaleCandles == null &&
      _axisTimes.isNotEmpty &&
      widget.revealedMarketCandles.length == _axisTimes.length &&
      widget.candles.length == _axisTimes.length;
  bool _mobileDrawingRailOpen = false;
  bool _railPreferencesReady = false;
  bool _railPreferencesBusy = false;
  bool _railEditorOpen = false;
  int _railPreferencesEpoch = 0;
  List<PineWitnessDrawingKind> _railFavoriteTools = PineDrawingRailFavorites.defaults;
  PineWitnessDrawingKind _drawingKind = PineWitnessDrawingKind.trend;
  bool _logarithmic = false;
  ChartPriceReferenceMode _referenceMode = ChartPriceReferenceMode.price;
  ({ChartPriceScale raw, ChartPriceReferenceMode mode, double? base})? _relativeKey;
  ChartPriceScale? _relativeFrame;
  bool _inverted = false;
  int? _selectedDrawing;
  ({int index, Offset position})? _editingHandle;
  PineWitnessTrend? _translationStart;
  PineWitnessAnchor? _pending, _pendingSecond;
  final _patternDraft = <PineWitnessAnchor>[];
  List<PineWitnessTrend> _drawings = const [];
  bool _drawingsHidden = false;
  PineWitnessDrawingLayout? _drawingLayout;
  final _drawingObjectsRevision = ValueNotifier(0);
  int _drawingObjectScopes = 0;

  void _refreshDrawingObjects() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drawingObjectsRevision.value++;
    });
  }

  bool get _usesPreviewDrawingLayout =>
      widget.witnessStyle?.reserveCompactLegend == true &&
      widget.witnessStyle?.editDrawings == true &&
      widget.drawingWitness;

  PineWitnessDrawingProjection? _drawingProjection(
      PineWitnessTrend line, Size plot, ChartPriceScale scale) {
    final layout = _drawingLayout;
    if ((line.kind == PineWitnessDrawingKind.regression && !widget.regressionWitness) ||
        (line.kind == PineWitnessDrawingKind.anchoredVwap && !widget.anchoredVwapWitness)) {
      return null;
    }
    if (_usesPreviewDrawingLayout &&
        layout != null &&
        layout.matches(_axisTimes, _viewport, scale, plot) &&
        layout.contains(line)) return layout.forDrawing(line);
    return PineWitnessDrawingProjection._legacy(
        line, _axisTimes, _viewport, scale, plot,
        rawCandles: widget.regressionWitness || widget.anchoredVwapWitness
            ? widget.candles : null,
        vwapIntervalMs: widget.anchoredVwapIntervalMs);
  }
  final _undoDrawings = <List<PineWitnessTrend>>[];
  final _redoDrawings = <List<PineWitnessTrend>>[];
  List<PineWitnessTrend>? _drawingEditStart;

  void _recordDrawingChange([List<PineWitnessTrend>? before]) {
    if (_undoDrawings.length == 32) _undoDrawings.removeAt(0);
    _undoDrawings.add(before ?? _drawings);
    _redoDrawings.clear();
  }

  bool get _canRedoDrawing => _pending == null && _redoDrawings.isNotEmpty;

  void _restoreDrawingState({required bool redo}) {
    // Committed redo cannot be applied on top of provisional geometry.
    if (redo && !_canRedoDrawing) return;
    _openPin = null;
    if (!redo && _pending != null) {
      // A channel has two provisional anchors before it is committed.
      // Step back one anchor without touching the committed drawing history.
      if (_patternDraft.isNotEmpty) {
        _patternDraft.removeLast();
        _pending = _patternDraft.firstOrNull;
      } else if (_pendingSecond != null) {
        _pendingSecond = null;
      } else {
        _pending = null;
        _patternDraft.clear();
      }
      return;
    }
    _finishDrawingEdit(commit: false);
    final source = redo ? _redoDrawings : _undoDrawings;
    final destination = redo ? _undoDrawings : _redoDrawings;
    if (source.isEmpty) return;
    destination.add(_drawings);
    _drawings = source.removeLast();
    _pending = null;
    _patternDraft.clear();
    _pendingSecond = null;
    _selectedDrawing = null;
    _endGesture();
  }

  void _clearDrawingHistory() {
    _undoDrawings.clear();
    _redoDrawings.clear();
    _drawingEditStart = null;
  }

  static const _togglePositionLock = 61;
  static const _editAppearance = 62;
  static const _editPositionPrices = 63;
  static const _editScenarioTarget = 75;
  static const _editResistance = 76;
  static const _editExactCoordinates = 77;
  static const _editAngle = 78;
  static const _removeInteriorPoint = 79;
  static const _reverseChain = 80;

  void _applyDrawingStyle(PineWitnessTrend observed, int option) {
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    if (_drawingEditStart != null ||
        widget.witnessStyle?.editDrawings != true) return;
    if (option == _togglePositionLock) {
      setState(() {
        _endGesture();
        _recordDrawingChange();
        _drawings = [..._drawings]..[index] =
            observed.copyWith(positionLocked: !observed.positionLocked);
      });
      return;
    }
    if (!observed.kind.isFib ||
        option < 3 || option > 9) return;
    final mask = observed.levelMask ^ (1 << (option - 3));
    if (mask == 0) return;
    setState(() {
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = observed.copyWith(levelMask: mask);
    });
  }

  Future<void> _editDrawingAppearance(PineWitnessTrend observed) async {
    final identity = widget.seriesIdentity;
    final value = await showPreviewPanel<PineWitnessTrend>(
      context,
      previewLabel(context, 'مظهر الرسم وملاحظته', 'Appearance and note'),
      _PineDrawingAppearance(observed),
    );
    if (!mounted || value == null || widget.seriesIdentity != identity ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        _drawingEditStart != null || value.sameAnchorsAndStyle(observed) ||
        ((observed.plotTextAnchor != null || observed.kind.isWave) &&
            !_drawingRevealed(observed))) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    if (value.kind == PineWitnessDrawingKind.anchoredVwap &&
        !_canApplyVwap(value, notify: true)) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = _fencePlotTextUpdate(value);
    });
  }

  int _coordinateEditEpoch = 0;

  Future<void> _editCompoundDraftCoordinates() async {
    final kind = _drawingKind;
    bool active() => mounted && _drawing && _drawingKind == kind &&
        kind.isWaveCombo && _tickerVisible && _appInteractive &&
        widget.drawingWitness && widget.witnessStyle?.editDrawings == true;
    if (!active()) return;
    final observed = List<PineWitnessAnchor>.unmodifiable(_patternDraft);
    final source = _axisTimes;
    final scope = _drawingObjectScopes;
    final lease = _visibleInspectorEpoch;
    final epoch = ++_coordinateEditEpoch;
    bool usesLog() => _manualPrice?.usesLogarithmic ?? _logarithmic;
    final logarithmic = usesLog();
    if (!PineDrawingMarketCoordinates.validCompoundDraft(kind, observed, source,
        logarithmic: logarithmic)) return;
    final value = await showPreviewPanel<List<PineWitnessAnchor>>(
      context,
      previewLabel(context, 'نقاط الموجة قيد الرسم', 'Wave draft points'),
      _DrawingCoordinateEditor.waveDraft(kind, observed, source,
          logarithmic: logarithmic),
    );
    if (value == null || !active() || scope != _drawingObjectScopes ||
        lease != _visibleInspectorEpoch || epoch != _coordinateEditEpoch ||
        !identical(source, _axisTimes) || usesLog() != logarithmic ||
        !listEquals(observed, _patternDraft) || value.length != observed.length ||
        !PineDrawingMarketCoordinates.validCompoundDraft(kind, value, _axisTimes,
            logarithmic: logarithmic) || listEquals(observed, value)) return;
    setState(() {
      _patternDraft..clear()..addAll(value);
      _pending = _patternDraft.first;
    });
  }

  Future<void> _editDrawingCoordinates(PineWitnessTrend observed) async {
    if (observed.positionLocked ||
        !(observed.kind.hasExactMarketCoordinates || observed.kind.isWave ||
            observed.kind.isHarmonic) ||
        observed.kind.isHarmonic &&
            !PineHarmonicGeometry.valid(observed.kind, PineHarmonicGeometry.anchors(observed)) ||
        observed.kind.hasExactThirdPoint && observed.channelAnchor == null ||
        observed.kind.hasExactFourthPoint && observed.fourthAnchor == null ||
        !_tickerVisible || !_appInteractive || !_drawingRevealed(observed)) return;
    final scope = _drawingObjectScopes;
    final series = widget.seriesIdentity;
    final sourceTimes = _axisTimes;
    final epoch = ++_coordinateEditEpoch;
    final revealLease = _visibleInspectorEpoch;
    bool usesLog() => _manualPrice?.usesLogarithmic ?? _logarithmic;
    final wasLogarithmic = usesLog();
    final value = await showPreviewPanel<List<PineWitnessAnchor>>(
      context, previewLabel(context, 'إحداثيات الرسم', 'Drawing coordinates'),
      _DrawingCoordinateEditor(observed, sourceTimes,
          logarithmic: wasLogarithmic),
    );
    if (!mounted || value == null || epoch != _coordinateEditEpoch ||
        revealLease != _visibleInspectorEpoch ||
        scope != _drawingObjectScopes || series != widget.seriesIdentity ||
        !identical(sourceTimes, _axisTimes) || usesLog() != wasLogarithmic ||
        !_drawingRevealed(observed) || !_tickerVisible || !_appInteractive ||
        _drawingEditStart != null || !widget.drawingWitness ||
        widget.witnessStyle?.editDrawings != true ||
        !PineDrawingMarketCoordinates.validAnchors(observed.kind, value, _axisTimes,
            logarithmic: wasLogarithmic, closed: observed.polyClosed,
            arrows: observed.pathArrows)) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    if (listEquals(value, PineDrawingMarketCoordinates.anchors(observed))) return;
    final updated = observed.copyWith(
        first: value[0],
        last: observed.kind.hasExactSinglePoint ? value[0] : value[1],
        channelAnchor: observed.kind.hasExactThirdPoint || observed.kind.isHarmonic
            ? value[2] : null,
        fourthAnchor: observed.kind.hasExactFourthPoint || observed.kind.isHarmonic
            ? value[3] : null,
        fifthAnchor: observed.kind.isHarmonic && value.length == 5 ? value[4] : null,
        extraPathAnchors: observed.kind.isWave || observed.kind.isChain
            ? value.skip(2).toList(growable: false)
            : null);
    if (observed.kind == PineWitnessDrawingKind.triangle ||
        observed.kind == PineWitnessDrawingKind.rotatedRectangle ||
        observed.kind.isRawChannel || observed.kind.isCurved ||
        observed.kind.isHarmonic || observed.kind.isChain) {
      final layout = _drawingLayout;
      if (layout == null || PineWitnessDrawingProjection.project(updated,
          _axisTimes, _viewport, layout._scale, layout._size) == null) return;
    }
    setState(() {
      _endGesture();
      _recordDrawingChange();
      if (identical(_openPin, observed)) _openPin = null;
      _drawings = [..._drawings]..[index] = updated;
    });
  }

  Future<void> _editTrendAngle(PineWitnessTrend observed) async {
    if (observed.kind != PineWitnessDrawingKind.trendAngle ||
        observed.positionLocked || !_drawingRevealed(observed)) return;
    final layout = _drawingLayout;
    final line = layout?.forDrawing(observed);
    if (layout == null || line == null) return;
    final dx = line.last.dx - line.first.dx;
    final angle = pineProjectedTrendAngle(line.first, line.last);
    if (dx == 0 || angle == null) return;
    _stopFling();
    final scope = _drawingObjectScopes;
    final series = widget.seriesIdentity;
    final scale = layout._scale;
    final shown = widget.displayScaleCandles ?? widget.candles;
    final initialManual = _manualPrice;
    double? endpoint(double degrees) => PineTrendAngleEdit.endpoint(
        degrees: degrees, dx: dx, firstPrice: observed.first.price, scale: scale);
    final value = await showPreviewPanel<double>(
      context, previewLabel(context, 'ضبط زاوية العرض', 'Set view angle'),
      _TrendAngleEditor(angle, endpoint, forward: dx > 0),
      fitContent: true,
    );
    if (!mounted || value == null || scope != _drawingObjectScopes ||
        series != widget.seriesIdentity || !_appInteractive || !_tickerVisible ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        _drawingEditStart != null || !_drawingRevealed(observed)) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;

    final current = _drawingLayout;
    final currentLine = current?.forDrawing(observed);
    final currentScale = current?._scale;
    if (current == null || currentLine == null || currentScale == null ||
        current._size.width != layout._size.width ||
        (currentLine.last.dx - currentLine.first.dx - dx).abs() > 1e-8 ||
        !listEquals(shown, widget.displayScaleCandles ?? widget.candles) ||
        initialManual?.minimum != _manualPrice?.minimum ||
        initialManual?.maximum != _manualPrice?.maximum ||
        (currentScale.height == scale.height &&
            (currentScale.minimum != scale.minimum ||
                currentScale.maximum != scale.maximum)) ||
        currentScale.logarithmic != scale.logarithmic ||
        currentScale.inverted != scale.inverted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(previewLabel(context,
          'تغيّر الشارت. افتح ضبط الزاوية مجددًا.',
          'The chart changed. Open angle settings again.')),
      ));
      return;
    }
    // The editor captures the visible scale before the keyboard may shrink
    // the panel. Commit raw price from that original display transform.
    if ((value - angle).abs() <= 1e-7) return;
    final raw = endpoint(value);
    if (raw == null || raw == observed.last.price) return;
    final next = observed.copyWith(
        last: (openUtcMs: observed.last.openUtcMs, price: raw));
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = next;
    });
  }

  Future<void> _editFibResistance(PineWitnessTrend observed) async {
    final scope = _drawingObjectScopes;
    final value = await showPreviewPanel<ChartResistanceSettings>(
      context, previewLabel(context, 'مستويات مقاومة فيبوناتشي', 'Fib resistance levels'),
      _FibResistanceEditor(observed),
    );
    if (!mounted || value == null || scope != _drawingObjectScopes ||
        !_drawingRevealed(observed) || !widget.drawingWitness ||
        widget.witnessStyle?.editDrawings != true || _drawingEditStart != null ||
        PineFibResistanceGeometry.same(value, observed.resistance)) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = observed.copyWith(resistance: value);
    });
  }

  Future<void> _editPositionScenario(PineWitnessTrend observed) async {
    final original = observed.scenarioTarget;
    if (original == null || observed.positionLocked) return;
    final scope = _drawingObjectScopes;
    final target = await showPreviewPanel<PineScenarioTarget>(
      context, previewLabel(context, 'هدف السيناريو', 'Scenario target'),
      _PositionScenarioEditor(original,
          positiveOnly: _manualPrice?.usesLogarithmic ?? _logarithmic),
    );
    if (!mounted || target == null || target == original ||
        scope != _drawingObjectScopes || !_drawingRevealed(observed) ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        _drawingEditStart != null) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = observed.copyWith(scenarioTarget: target);
    });
  }

  String _fibResistancePlacementInstruction() => _pending == null
      ? previewLabel(context, 'حدّد بداية خط المرجع', 'Place trend guide start')
      : previewLabel(context, 'حدّد نهاية خط المرجع', 'Place trend guide end');

  String _scenarioPlacementInstruction() => _pending == null
      ? previewLabel(context, 'حدّد مصدر السيناريو', 'Place scenario source')
      : previewLabel(context, 'حدّد السعر والمدة للهدف', 'Place target price and horizon');

  Future<void> _editPosition(PineWitnessTrend observed) async {
    final series = widget.seriesIdentity;
    final revision = _drawingObjectScopes;
    final value = await showPreviewPanel<PineWitnessTrend>(
      context, previewLabel(context, 'أسعار الرسم', 'Drawing prices'),
      _PinePositionPriceEditor(observed,
        requirePositive: _manualPrice?.usesLogarithmic ?? _logarithmic),
    );
    if (!mounted || value == null || widget.seriesIdentity != series ||
        revision != _drawingObjectScopes || !_drawingRevealed(observed) ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        observed.positionLocked || _drawingEditStart != null ||
        value.sameAnchorsAndStyle(observed)) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = value;
    });
  }

  String _wavePlacementInstruction() {
    final tag = _drawingKind.waveLabels[_patternDraft.length];
    return previewLabel(context, 'حدّد نقطة الموجة $tag', 'Place wave point $tag');
  }

  String _positionPlacementInstruction() => _pending == null
      ? previewLabel(context, 'حدّد سعر الدخول', 'Place the entry')
      : _pendingSecond == null
      ? previewLabel(context, 'حدّد سعر الوقف', 'Place the stop')
      : previewLabel(context, 'حدّد سعر الهدف', 'Place the target');

  String _orientedPlacementInstruction() {
    if (_drawingKind == PineWitnessDrawingKind.circle) {
      return _pending == null
          ? previewLabel(context, 'حدّد مركز الدائرة', 'Place circle center')
          : previewLabel(context, 'حدّد نقطة نصف القطر', 'Place radius point');
    }
    return _pending == null
        ? previewLabel(context, 'حدّد الزاوية الأولى', 'Place first corner')
        : _pendingSecond == null
        ? previewLabel(context, 'حدّد نهاية الضلع', 'Place edge end')
        : previewLabel(context, 'حدّد عرض المستطيل', 'Place rectangle width');
  }

  String _annotationPlacementInstruction() => _pending == null
      ? _drawingKind == PineWitnessDrawingKind.anchoredText
          ? previewLabel(context, 'حدّد موضعًا ثابتًا على الشاشة', 'Place text at a fixed point on screen')
          : _drawingKind == PineWitnessDrawingKind.chartText
          ? previewLabel(context, 'حدّد موضع النص', 'Place text')
          : previewLabel(context, 'حدّد نقطة الإشارة', 'Place annotation point')
      : _drawingKind == PineWitnessDrawingKind.signpost
          ? previewLabel(context, 'حدّد ارتفاع النص عموديًا', 'Place label vertically')
          : previewLabel(context, 'حدّد موضع النص', 'Place text box');

  Future<String?> _annotationText(PineWitnessTrend drawing) =>
      showPreviewPanel<String>(context,
          previewLabel(context, 'نص الشرح', 'Annotation text'),
          _AnnotationTextEditor(drawing));

  // Text-required tools commit the placement and text as one undo transaction.
  bool _placingAnnotation = false;
  PineWitnessTrend? _openPin;
  Offset? _pinDoubleTapAt;
  void _completeAnnotation(PineWitnessTrend pending) {
    if (_placingAnnotation) return;
    _placingAnnotation = true;
    final series = widget.seriesIdentity;
    final scope = _drawingObjectScopes;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      bool fresh() => mounted && widget.seriesIdentity == series &&
          scope == _drawingObjectScopes && _drawing && _appInteractive &&
          _drawingKind == pending.kind && _pending == pending._first &&
          widget.drawingWitness && widget.witnessStyle?.editDrawings == true &&
          _drawings.length < 64 && _drawingRevealed(pending);
      try {
        if (!fresh()) return;
        final text = await _annotationText(pending);
        if (!fresh()) return;
        setState(() {
          _pending = null;
          _drawing = false;
          if (text != null) {
            _recordDrawingChange();
            _drawings = [..._drawings, pending.copyWith(note: text)];
          }
        });
      } finally {
        _placingAnnotation = false;
      }
    });
  }

  Future<void> _editAnnotationText(PineWitnessTrend drawing) async {
    final series = widget.seriesIdentity;
    final scope = _drawingObjectScopes;
    final text = await _annotationText(drawing);
    if (!mounted || text == null || text == drawing.note ||
        series != widget.seriesIdentity || scope != _drawingObjectScopes ||
        !_drawingRevealed(drawing) || _drawingEditStart != null) return;
    final index = _selectedDrawing;
    if (index == null || !identical(_drawings[index], drawing)) return;
    setState(() {
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] =
          _fencePlotTextUpdate(drawing.copyWith(note: text));
    });
  }

  static const _editAnnotation = 73;

  bool _canFinishChain({required bool closed}) => _drawing &&
      _drawingKind.isChain && _drawings.length < 64 &&
      PinePolylineGeometry.valid(_drawingKind, _patternDraft, closed: closed,
          arrows: _drawingKind == PineWitnessDrawingKind.path ? PinePolylineGeometry.endArrow : 0) &&
      _patternDraft.every((p) => PineWitnessTrend._indexOfTime(_axisTimes, p.openUtcMs) != null);

  void _finishChain({required bool closed}) {
    if (!_canFinishChain(closed: closed)) return;
    final drawing = PineWitnessTrend(_patternDraft[0], _patternDraft[1],
        kind: _drawingKind, extraPathAnchors: List.unmodifiable(_patternDraft.skip(2)),
        polyClosed: closed);
    _recordDrawingChange();
    _drawings = [..._drawings, drawing];
    _patternDraft.clear();
    _pending = null;
    _drawing = false;
  }

  void _appendChain(Offset contact, PineWitnessAnchor next, Size plot, ChartPriceScale scale) {
    if (_drawingKind == PineWitnessDrawingKind.polyline && _canFinishChain(closed: true)) {
      final first = PineWitnessTrend.project(_patternDraft.first, _axisTimes, _viewport, scale, plot);
      if (first != null && (first - contact).distance <= 12) {
        _finishChain(closed: true);
        return;
      }
    }
    if (_patternDraft.length >= PinePolylineGeometry.maxVertices ||
        (_patternDraft.isNotEmpty && _patternDraft.last == next)) return;
    _patternDraft.add(next);
    _pending = _patternDraft.first;
  }

  Widget _chainActions() {
    final polyline = _drawingKind == PineWitnessDrawingKind.polyline;
    Widget button(String id, String ar, String en, VoidCallback? action) =>
        IntrinsicWidth(child: PreviewAction(
          key: ValueKey('drawing-chain-$id'),
          label: previewLabel(context, ar, en), showLabel: true, onPressed: action,
        ));
    return Wrap(
      alignment: WrapAlignment.center, spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(liveRegion: true, child: Text(
          previewLabel(context, '${_patternDraft.length} / 24 نقطة',
              '${_patternDraft.length} / 24 points'),
          style: Theme.of(context).textTheme.labelSmall,
        )),
        button('finish', 'إنهاء', 'Finish',
            !_canFinishChain(closed: false) ? null : () => setState(() => _finishChain(closed: false))),
        if (polyline) button('close', 'إغلاق الشكل', 'Close shape',
            !_canFinishChain(closed: true) ? null : () => setState(() => _finishChain(closed: true))),
        button('cancel', 'إلغاء', 'Cancel', () => setState(() {
          _patternDraft.clear();
          _pending = null;
          _drawing = false;
        })),
      ],
    );
  }

  String _curvePlacementInstruction() {
    final count = _drawingKind == PineWitnessDrawingKind.doubleCurve
        ? _patternDraft.length : _pending == null ? 0 : _pendingSecond == null ? 1 : 2;
    return switch (count) {
      0 => previewLabel(context, 'حدّد بداية المنحنى', 'Place curve start'),
      1 => previewLabel(context, 'حدّد نهاية المنحنى', 'Place curve end'),
      2 => previewLabel(context, 'حدّد نقطة الانحناء الأولى', 'Place first bend'),
      _ => previewLabel(context, 'حدّد نقطة الانحناء الثانية', 'Place second bend'),
    };
  }

  void _invalidPosition({bool sameTime = false}) {
    final long = _drawingKind == PineWitnessDrawingKind.longPosition;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
      sameTime
        ? previewLabel(context, 'اختر شمعة أخرى لتحديد عرض الرسم.',
            'Choose another candle to set the drawing width.')
        : long
        ? previewLabel(context, 'للشراء: الوقف أسفل الدخول والهدف أعلى منه.',
            'Long: stop below entry and target above entry.')
        : previewLabel(context, 'للبيع: الوقف أعلى الدخول والهدف أسفل منه.',
            'Short: stop above entry and target below entry.'),
    )));
  }

  Future<void> _editFib(PineWitnessTrend observed) async {
    final identity = widget.seriesIdentity;
    final value = await showPreviewPanel<PineWitnessFibLevels>(
        context,
        observed.kind == PineWitnessDrawingKind.fibExtension
            ? previewLabel(context, 'مستويات امتداد فيبوناتشي', 'Fib extension levels')
            : previewLabel(context, 'مستويات Fibonacci', 'Fibonacci levels'),
        _FibLevelEditor(initial: observed.levels, timeAxis: observed.kind.isFibTime));
    if (!mounted || value == null || widget.seriesIdentity != identity ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        !_drawingRevealed(observed) || _drawingEditStart != null) return;
    final index = _selectedDrawing;
    if (index == null ||
        !identical(_drawings[index], observed) ||
        listEquals(value.ratios, observed.levels.ratios) &&
            listEquals(value.names, observed.levels.names)) return;
    setState(() {
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = observed.copyWith(levels: value);
    });
  }

  ChartViewport? _flingStart;
  int _flingCount = 0;
  double _flingWidth = 0;
  // A muted ticker still accumulates elapsed simulation time. Stop its
  // simulation so returning to this pane cannot jump the viewport.
  bool _tickerVisible = true;
  bool _appInteractive = true;
  bool get _acceptsInput => _tickerVisible && _appInteractive && !_cancelled;
  int _flingEpoch = 0;
  bool _multitouch = false;
  bool _cancelled = false;
  bool _movedHorizontally = false;
  bool _previewGroupStartedOnRuler = false;
  _GestureKind? _previewPreviousTapTarget, _previewCurrentTapTarget;
  bool _previewLongPressOwnsPlot = false;
  Size? _previewGestureGeometry;
  ChartPriceScale? _previewInspectionScale;
  int _visibleInspectorEpoch = 0;
  bool get _retainLeadingHistory =>
      widget.witnessStyle?.reserveCompactLegend == true;

  // A previous pointer sequence has coordinates from the old plot. A resize
  // (safe-area, orientation, tab/keyboard) must not reuse them, including a
  // running fling whose clamping bounds were derived from the old width.
  void _syncPreviewGestureGeometry(Size? plot) {
    if (widget.witnessStyle?.reserveCompactLegend != true) return;
    final previous = _previewGestureGeometry;
    _previewGestureGeometry = plot;
    if (previous == null || previous == plot) return;
    _interruptInput(notify: false);
    if (plot == null) {
      _inspection.value = null;
      return;
    }
    // The contact positions are invalid after a resize, but a completed
    // inspection already stores a candle ordinal and price. Keep that bar at
    // its proportional x, or keep the center of an uninspected scrolled view.
    _viewport = _viewport.resized(
      oldWidth: previous.width,
      newWidth: plot.width,
      candleCount: widget.candles.length,
      inspectedIndex: _inspection.value?.index,
    );
  }

  bool _olderRequestedDuringContact = false;
  bool _olderRequestInSight = false;

  void _historyIntent(ChartViewport view, double width, int count,
      {required bool towardOlder, bool wheelApproach = false}) {
    final request = widget.onRequestOlderHistory;
    if (!_retainLeadingHistory || request == null) return;
    final alreadyRequested =
        wheelApproach ? _olderRequestInSight : _olderRequestedDuringContact;
    if (towardOlder && !alreadyRequested &&
        view.isNearLeadingHistory(
            plotWidth: width, candleCount: count, withinBars: 2)) {
      _olderRequestInSight = true;
      if (!wheelApproach) _olderRequestedDuringContact = true;
      request();
    } else if (_olderRequestInSight &&
        !view.isNearLeadingHistory(
            plotWidth: width, candleCount: count, withinBars: 12)) {
      _olderRequestInSight = false;
      widget.onCancelOlderHistory?.call();
    }
  }

  late final _fling = AnimationController.unbounded(vsync: this)
    ..addListener(_updateFling);

  void _updateFling() {
    final start = _flingStart;
    if (start == null) return;
    final displacement = _fling.value;
    final next = start.pan(
      deltaX: displacement,
      plotWidth: _flingWidth,
      candleCount: _flingCount,
      retainLeadingHistory: _retainLeadingHistory,
    );
    if (next != _viewport) setState(() => _viewport = next);
    _historyIntent(next, _flingWidth, _flingCount,
        towardOlder: displacement > 0);
    // FrictionSimulation moves in one direction. Once the existing time
    // navigation bound clamps it, later ticks cannot change the viewport.
    if (displacement != 0 &&
        next.scrollBars != start.scrollBars + displacement / start.barWidth) {
      _stopFling();
    }
  }

  void _stopFling() {
    if (_flingStart == null) return;
    _flingEpoch++;
    _flingStart = null;
    _fling.stop();
  }

  void _startFling(double velocity, Size size, int count) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_tickerVisible ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        (MediaQuery.maybeOf(context)?.disableAnimations ?? false) ||
        !velocity.isFinite ||
        velocity.abs() < 120 ||
        count <= 1) return;
    // A release already at the bound should not start a no-op ticker.
    if (_viewport.pan(
          deltaX: velocity.sign,
          plotWidth: size.width,
          candleCount: count,
          retainLeadingHistory: _retainLeadingHistory,
        ) ==
        _viewport) return;
    final epoch = ++_flingEpoch;
    _flingStart = _viewport;
    _flingWidth = size.width;
    _flingCount = count;
    _fling
        .animateWith(
      FrictionSimulation(.075, 0, velocity.clamp(-4000.0, 4000.0)),
    )
        .whenCompleteOrCancel(() {
      if (epoch == _flingEpoch) _flingStart = null;
    });
  }

  int _viewportBookmarkEpoch = 0;
  PineViewportBookmark? _pendingViewportBookmark;
  bool _writingViewportBookmark = false;

  void _retireViewportBookmark() {
    _viewportBookmarkEpoch++;
    _pendingViewportBookmark = null;
  }

  void _viewportBookmarkNotice(String ar, String en) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(previewLabel(context, ar, en))),
    );
  }

  Future<void> _readViewportBookmark({bool explicit = false}) async {
    final scope = widget.viewportBookmarkScope;
    if (scope == null) return;
    final store = widget.viewportBookmarkStore;
    final request = ++_viewportBookmarkEpoch;
    bool accepted() => mounted && _appInteractive && _tickerVisible &&
        request == _viewportBookmarkEpoch &&
        widget.viewportBookmarkScope == scope &&
        identical(widget.viewportBookmarkStore, store);
    try {
      final raw = await store.read(scope);
      if (!accepted()) return;
      final saved = raw == null ? null : PineViewportBookmark.decode(scope, raw);
      if (saved == null) {
        if (explicit) _viewportBookmarkNotice('لا يوجد عرض محفوظ', 'No saved view');
        return;
      }
      final plot = _previewGestureGeometry;
      if (explicit && (plot == null || saved.resolve(_viewport, _axisTimes, plot.width) == null)) {
        _viewportBookmarkNotice('الشمعة المحفوظة أو موضعها غير متاح', 'Saved candle or position is unavailable');
        return;
      }
      setState(() {
        // Apply both axes together once the exact UTC anchor resolves in the
        // current plot. This never changes drawings, candle data or Replay.
        _pendingViewportBookmark = saved;
      });
    } on Exception {
      if (accepted() && explicit) {
        _viewportBookmarkNotice('تعذّرت استعادة العرض', 'Could not restore the view');
      }
    }
  }

  Future<void> _chooseViewportBookmark() async {
    final scope = widget.viewportBookmarkScope;
    final identity = widget.seriesIdentity;
    final store = widget.viewportBookmarkStore;
    if (scope == null || _writingViewportBookmark) return;
    _retireViewportBookmark();
    final menuEpoch = _viewportBookmarkEpoch;
    _stopFling();
    bool scoped() => mounted && widget.viewportBookmarkScope == scope &&
        widget.seriesIdentity == identity && identical(widget.viewportBookmarkStore, store);
    final command = await showPreviewPanel<_ViewBookmarkCommand>(
      context, previewLabel(context, 'عرض الشارت المحفوظ', 'Saved chart view'),
      Builder(builder: (panel) => Column(children: [
        PreviewRow(
          key: const Key('viewport-bookmark-save'),
          title: previewLabel(panel, 'حفظ عرض الشارت', 'Save chart view'),
          subtitle: previewLabel(panel, 'احفظ موضع الوقت والتكبير ومقياس السعر لهذا الرمز والفاصل.',
              'Save time position, zoom, and price scale for this symbol and interval.'),
          onTap: () => Navigator.pop(panel, _ViewBookmarkCommand.save),
        ),
        PreviewRow(
          key: const Key('viewport-bookmark-restore'),
          title: previewLabel(panel, 'استعادة العرض المحفوظ', 'Restore saved view'),
          onTap: () => Navigator.pop(panel, _ViewBookmarkCommand.restore),
        ),
        PreviewRow(
          key: const Key('viewport-bookmark-clear'),
          title: previewLabel(panel, 'إزالة العرض المحفوظ', 'Remove saved view'),
          onTap: () => Navigator.pop(panel, _ViewBookmarkCommand.clear),
        ),
      ])),
    );
    if (command == null || !scoped() || _writingViewportBookmark ||
        menuEpoch != _viewportBookmarkEpoch) return;
    if (command == _ViewBookmarkCommand.restore) {
      await _readViewportBookmark(explicit: true);
      return;
    }
    _writingViewportBookmark = true;
    try {
      if (command == _ViewBookmarkCommand.clear) {
        await store.delete(scope);
        if (scoped()) _viewportBookmarkNotice('أُزيل العرض المحفوظ', 'Saved view removed');
      } else {
        final plot = _previewGestureGeometry;
        final snapshot = plot == null ? null :
            PineViewportBookmark.capture(_viewport, _axisTimes, plot.width,
              priceAxis: PineViewportPriceBookmark.capture(
                logarithmic: _logarithmic, inverted: _inverted,
                manual: _manualPrice,
              ));
        if (snapshot == null) {
          _viewportBookmarkNotice('لا توجد شمعة ظاهرة لحفظها', 'No visible candle to save');
          return;
        }
        await store.write(scope, snapshot.encode(scope));
        if (scoped()) _viewportBookmarkNotice('حُفظ عرض الشارت', 'Chart view saved');
      }
    } on Exception {
      if (scoped()) _viewportBookmarkNotice('تعذّر تعديل العرض المحفوظ', 'Could not update the saved view');
    } finally {
      _writingViewportBookmark = false;
    }
  }

  final _inspection = ValueNotifier<({int index, double price})?>(null);

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _appInteractive = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.chartCandleFocus?.addListener(_receiveChartCandleFocus);
    _readViewportBookmark();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerVisible = TickerMode.of(context);
    if (!_tickerVisible) {
      _visibleInspectorEpoch++;
      _coordinateEditEpoch++;
      _retireViewportBookmark();
      _interruptInput(notify: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInteractive = state == AppLifecycleState.resumed;
    if (!_appInteractive) {
      _visibleInspectorEpoch++;
      _coordinateEditEpoch++;
      _retireViewportBookmark();
      _interruptInput();
    }
  }

  void _interruptInput({bool notify = true}) {
    final hadFreehandDraft = _freehand.isNotEmpty;
    _resetFreehand(resetContacts: true);
    _previewPreviousTapTarget = _previewCurrentTapTarget = null;
    _previewLongPressOwnsPlot = false;
    _cancelled = true;
    _stopFling();
    // Close the current recognizer sequence. A release or movement from a
    // pre-interruption contact cannot restart it or commit a drawing.
    if (notify && (_drawingEditStart != null || hadFreehandDraft)) {
      setState(_endGesture);
    } else {
      _endGesture();
    }
  }

  @override
  void deactivate() {
    _stopFling();
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.chartCandleFocus?.removeListener(_receiveChartCandleFocus);
    _fling.dispose();
    _inspection.dispose();
    _drawingObjectsRevision.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PineViewportGesturePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chartCandleFocus, widget.chartCandleFocus)) {
      oldWidget.chartCandleFocus?.removeListener(_receiveChartCandleFocus);
      widget.chartCandleFocus?.addListener(_receiveChartCandleFocus);
    }
    final bookmarkScopeChanged = oldWidget.viewportBookmarkScope != widget.viewportBookmarkScope ||
        oldWidget.seriesIdentity != widget.seriesIdentity ||
        !identical(oldWidget.viewportBookmarkStore, widget.viewportBookmarkStore);
    if (bookmarkScopeChanged) {
      _retireViewportBookmark();
      _trendAngleSnap = false;
      _drawingMagnet = false;
    }
    if (!_canShowMobileDrawingRail || bookmarkScopeChanged ||
        oldWidget.drawingShelfScope != widget.drawingShelfScope ||
        !identical(oldWidget.drawingRailStore, widget.drawingRailStore)) {
      _mobileDrawingRailOpen = false;
      _railPreferencesEpoch++;
      _railPreferencesReady = _railPreferencesBusy = _railEditorOpen = false;
      _railFavoriteTools = PineDrawingRailFavorites.defaults;
    }

    if (oldWidget.seriesIdentity != widget.seriesIdentity ||
        oldWidget.drawingShelfScope != widget.drawingShelfScope) {
      _drawingShelfScopeRevision++;
      _drawingObjectScopes++;
      _refreshDrawingObjects();
      // Roll back an unfinished drag before discarding the old series.
      // Otherwise _endGesture restores its pre-edit drawing list.
      _interruptInput(notify: false);
      _drawings = const [];
      _drawingsHidden = false;
      _clearDrawingHistory();
      _drawing = false;
      _drawingKind = PineWitnessDrawingKind.trend;
      _logarithmic = false;
      _referenceMode = ChartPriceReferenceMode.price;
      _inverted = false;
      _reset();
    }
    if (bookmarkScopeChanged) _readViewportBookmark();
    final oldStyle = oldWidget.witnessStyle;
    final style = widget.witnessStyle;
    // A compact geometry change is remapped in LayoutBuilder. Cosmetic and
    // capability changes must not silently throw away an active viewport.
    final compact = oldStyle?.reserveCompactLegend == true &&
        style?.reserveCompactLegend == true;
    final geometryChanged = oldStyle?.priceWidth != style?.priceWidth ||
        oldStyle?.timeHeight != style?.timeHeight;
    final capabilitiesChanged = oldStyle?.fling != style?.fling ||
        oldStyle?.editDrawings != style?.editDrawings;
    if (oldStyle?.initialPrice != style?.initialPrice ||
        (!compact && (geometryChanged || capabilitiesChanged ||
            oldStyle?.calendarGrid != style?.calendarGrid))) {
      _reset();
    } else if (compact && capabilitiesChanged) {
      // Retire a held contact or running fling under the old capabilities.
      // Discard unfinished creation, but keep committed annotations and pan.
      _interruptInput(notify: false);
      if (oldStyle?.editDrawings == true && style?.editDrawings != true) {
        _trendAngleSnap = false;
        _drawing = false;
        _pending = null;
        _patternDraft.clear();
        _pendingSecond = null;
        _selectedDrawing = null;
      }
    }
    if (!_canMagnetDrawings || !widget.drawingWitness ||
        widget.witnessStyle?.editDrawings != true) _drawingMagnet = false;
    if (oldWidget.drawingWitness && !widget.drawingWitness) {
      _trendAngleSnap = false;
      _drawingObjectScopes++;
      _refreshDrawingObjects();
      _interruptInput(notify: false);
      _drawing = false;
      _pending = null;
      _patternDraft.clear();
      _pendingSecond = null;
      _drawings = const [];
      _drawingsHidden = false;
      _clearDrawingHistory();
      _selectedDrawing = null;
      _editingHandle = null;
    }
    final timesChanged =
        !listEquals(oldWidget.revealedOpenUtcMs, widget.revealedOpenUtcMs) ||
            oldWidget.candles.length != widget.candles.length;
    // A stable plot callback may read the latest candle frame through its
    // owner. Equal bounds/viewport are not proof that the plot is unchanged.
    // Retain the cached child for inspection-only changes, not new series data.
    if (timesChanged ||
        !identical(oldWidget.candles, widget.candles) ||
        oldWidget.seriesIdentity != widget.seriesIdentity) {
      _plotKey = null;
      _cachedPlot = null;
    }
    if (!timesChanged &&
        (oldWidget.anchoredVwapWitness != widget.anchoredVwapWitness ||
            oldWidget.anchoredVwapIntervalMs != widget.anchoredVwapIntervalMs ||
            widget.anchoredVwapWitness &&
                !identical(widget.candles, oldWidget.candles))) {
      _refreshDrawingObjects();
    }
    if (timesChanged) {
      _refreshDrawingObjects();
      final nextTimes = PineWitnessTimeAxis.validated(
        widget.revealedOpenUtcMs,
        widget.candles.length,
      );
      final interval = widget.confirmedLiveIntervalMs;
      final shift = interval != null &&
              interval == oldWidget.confirmedLiveIntervalMs &&
              widget.seriesIdentity == oldWidget.seriesIdentity
          ? _verifiedLiveShift(oldWidget.candles, nextTimes, interval)
          : null;
      final plot = _previewGestureGeometry;
      final prepended = shift == null &&
              plot != null &&
              widget.onRequestOlderHistory != null &&
              widget.seriesIdentity == oldWidget.seriesIdentity
          ? _verifiedHistoryPrepend(oldWidget.candles, nextTimes, plot.width)
          : null;
      final previousTimes = _axisTimes;
      _axisTimes = nextTimes;
      final selected = _selectedDrawing;
      if (selected != null && !_drawingRevealed(_drawings[selected])) {
        _interruptInput(notify: false);
        _selectedDrawing = null;
        _translationStart = null;
      }
      if (prepended != null && plot != null) {
        _viewport = _viewport.afterVerifiedHistoryPrepend(
            plotWidth: plot.width, oldCount: oldWidget.candles.length,
            newCount: widget.candles.length, prepended: prepended);
        _olderRequestInSight = false;
        _olderRequestedDuringContact = false;
        _stopFling(); // Its start and clamping bounds belonged to the old list.
        // The verified overlap holds every shared candle at the same x.
        // Keep real plot navigation alive, but never carry an editing
        // gesture, ruler, or trackpad's synthetic pinch across the update.
        final touching = _horizontalScale._positions.length;
        final plotNavigation = _kind == _GestureKind.plot &&
            !_cancelled && !_drawing && _drawingEditStart == null;
        final horizontalDrag = plotNavigation &&
            touching == 1 && !_multitouch && _plotDrag == _PlotDrag.horizontal;
        final pinch = plotNavigation &&
            touching == 2 && _plotGesture?.hadMultiTouch == true;
        if (pinch) {
          // Rebase the scale and its centroid over the already remapped
          // viewport. The first update cannot replay pre-prepend motion.
          _horizontalScale.rebase();
          _plotGesture = ChartTouchGesture();
        } else if (!horizontalDrag) {
          _interruptInput(notify: false);
        }
        _remapInspection(previousTimes, oldIndexToNewIndex: prepended);
      } else if (shift == null) {
        // Replay cursor changes, gaps, and context replacements still reset.
        _reset();
      } else {
        final oldCount = oldWidget.candles.length;
        final newCount = widget.candles.length;
        // Match the same last overlapping confirmed candle by ordinal.
        _viewport = _viewport.remapHistoricalAnchor(
          oldCount: oldCount,
          oldIndex: oldCount - 1,
          newCount: newCount,
          newIndex: oldCount - 1 - shift,
        );
        // An in-progress gesture cannot continue against a replaced ordinal
        // window. A completed inspection can follow its confirmed candle.
        _interruptInput(notify: false);
        _remapInspection(previousTimes, oldIndexToNewIndex: -shift);
        _pending = null;
        _patternDraft.clear();
        _pendingSecond = null;
      }
    } else if (!identical(widget.candles, oldWidget.candles)) {
      final older = oldWidget.candles;
      final current = widget.candles;
      for (var i = 0; i < current.length; i++) {
        if (!identical(current[i], older[i])) {
          _reset();
          break;
        }
      }
    }
  }

  void _remapInspection(List<int> previousTimes,
      {required int oldIndexToNewIndex}) {
    final inspection = _inspection.value;
    if (inspection == null) return;
    final previousIndex = inspection.index;
    final nextIndex = previousIndex + oldIndexToNewIndex;
    // Never reassign a crosshair to the adjacent candle if its original
    // inspected open rolled out of the verified overlap.
    _inspection.value = previousIndex >= 0 &&
            previousIndex < previousTimes.length &&
            nextIndex >= 0 &&
            nextIndex < _axisTimes.length &&
            previousTimes[previousIndex] == _axisTimes[nextIndex]
        ? (index: nextIndex, price: inspection.price)
        : null;
  }

  int? _verifiedHistoryPrepend(
    List<TradeCandle> oldCandles, List<int> nextTimes, double plotWidth,
  ) {
    if (!_retainLeadingHistory || _axisTimes.length != oldCandles.length ||
        _axisTimes.isEmpty || nextTimes.length != widget.candles.length) return null;
    final prepended = nextTimes.indexOf(_axisTimes.first);
    if (prepended <= 0) return null;
    final overlap = nextTimes.length - prepended;
    if (overlap > _axisTimes.length) return null;
    for (var i = 0; i < overlap; i++) {
      if (_axisTimes[i] != nextTimes[i + prepended] ||
          !identical(oldCandles[i], widget.candles[i + prepended])) return null;
    }
    // A stale result after the user moved outside the shared history is not
    // a basis for claiming that the last view was preserved.
    final (visibleStart, _) = _viewport.visibleIndices(
        plotWidth: plotWidth, candleCount: oldCandles.length, overdraw: 0);
    return visibleStart < overlap ? prepended : null;
  }

  int? _verifiedLiveShift(
    List<TradeCandle> previous,
    List<int> nextTimes,
    int interval,
  ) {
    if (interval <= 0 || _axisTimes.length < 2 || nextTimes.length < 2 ||
        nextTimes.last - _axisTimes.last != interval) return null;
    // The stream appends one bar; at its existing bound it drops one oldest
    // row. A rebuilt or lossy history is not a verified incremental close.
    final shift = _axisTimes.length + 1 - nextTimes.length;
    if (shift < 0 || shift > 1) return null;
    for (var i = 0; i < nextTimes.length - 1; i++) {
      if (nextTimes[i] != _axisTimes[i + shift] ||
          !identical(widget.candles[i], previous[i + shift])) return null;
    }
    return shift;
  }

  void _returnToLatestRevealed() {
    _retireViewportBookmark();
    final cancel = _olderRequestInSight ? widget.onCancelOlderHistory : null;
    setState(() {
      _interruptInput(notify: false);
      _olderRequestInSight = _olderRequestedDuringContact = false;
      _viewport = ChartViewport(
        barWidth: _viewport.barWidth,
        rightMarginBars: _viewport.rightMarginBars,
      );
      _inspection.value = null;
    });
    cancel?.call();
  }

  void _resetFromUser() {
    _retireViewportBookmark();
    final cancel = _olderRequestInSight ? widget.onCancelOlderHistory : null;
    setState(_reset);
    // Reset abandons the approach that started this asynchronous read. The
    // next approach may request again, but stale work should not append data
    // or consume bandwidth after the user returned to the default window.
    cancel?.call();
  }

  void _reset() {
    _openPin = null;
    // Flutter may continue delivering long-press updates for a pointer held
    // across a rewind or symbol switch. Only a fresh contact may inspect.
    _interruptInput(notify: false);
    _previewGestureGeometry = null;
    _selectedDrawing = null;
    _olderRequestInSight = false;
    _olderRequestedDuringContact = false;
    _viewport = widget.initialViewport;
    _manualPrice = widget.witnessStyle?.initialPrice;
    _inspection.value = null;
    _pending = null;
    _patternDraft.clear();
    _pendingSecond = null;
  }

  // Drag updates are reversible previews until the owning pointer is lifted.
  // Cancelling a drag must not clear an existing redo stack.
  void _finishDrawingEdit({required bool commit}) {
    final start = _drawingEditStart;
    _drawingEditStart = null;
    if (start == null) return;
    if (commit) {
      // Returning to the same visual anchors is not an edit. Keep an
      // existing redo branch and recover the exact pre-drag object identities.
      if (_usesPreviewDrawingLayout &&
          start.length == _drawings.length &&
          Iterable<int>.generate(start.length)
              .every((i) => _drawings[i].sameAnchorsAndStyle(start[i]))) {
        _drawings = start;
        return;
      }
      _recordDrawingChange(start);
    } else {
      _drawings = start;
    }
  }

  void _endGesture() {
    _finishDrawingEdit(commit: false);
    _kind = null;
    _plotDrag = null;
    _plotDown = null;
    _plotGesture = null;
    _lastPointer = null;
    _axisAnchor = null;
    _horizontalScale.rebase();
    _movedHorizontally = false;
    _editingHandle = null;
    _translationStart = null;
  }

  _GestureKind _targetAt(Offset point, Size plot) =>
      point.dy >= plot.height
          ? (point.dx >= plot.width ? _GestureKind.gutter : _GestureKind.time)
          : (point.dx >= plot.width ? _GestureKind.price : _GestureKind.plot);

  void _resetRuler(_GestureKind target, Size plot, int count) {
    setState(() {
      _interruptInput(notify: false);
      if (target == _GestureKind.price) {
        _manualPrice = null;
      } else {
        _viewport = _viewport.resetTimeScale(
          plotWidth: plot.width,
          candleCount: count,
          targetBarWidth: widget.initialViewport.barWidth,
          retainLeadingHistory: _retainLeadingHistory,
        );
      }
      _inspection.value = null;
    });
    if (target == _GestureKind.time) {
      _historyIntent(_viewport, plot.width, count, towardOlder: false);
    }
  }

  bool get _canUseRulerAction =>
      _appInteractive &&
      _tickerVisible &&
      !_drawing &&
      _horizontalScale._positions.isEmpty;

  void _rulerAction(_GestureKind target, Size plot, int count,
      ChartPriceScale scale, double? change) {
    if (!_canUseRulerAction) return;
    if (change == null) {
      _resetRuler(target, plot, count);
      return;
    }
    _stopFling();
    if (target == _GestureKind.price) {
      final current = _manualPrice ?? scale;
      final next =
          current.dragPriceAxis(deltaY: -change, focalY: plot.height / 2);
      if (next != current) setState(() => _manualPrice = next);
    } else {
      final next = _viewport.dragTimeAxis(
        deltaX: change,
        anchorX: plot.width / 2,
        plotWidth: plot.width,
        candleCount: count,
        retainLeadingHistory: true,
      );
      _historyIntent(next, plot.width, count, towardOlder: false);
      if (next != _viewport) setState(() => _viewport = next);
    }
  }

  void _compactWheel(PointerSignalEvent event, Size plot, int count,
      ChartPriceScale scale) {
    if (event is! PointerScrollEvent || !_canUseRulerAction ||
        _kind != null || !event.localPosition.isFinite ||
        !event.scrollDelta.isFinite || event.scrollDelta == Offset.zero) return;
    final point = event.localPosition;
    final target = _targetAt(point, plot);
    if (target == _GestureKind.gutter) return;
    final delta = event.scrollDelta;
    final horizontal = delta.dx.abs() > delta.dy.abs();
    if (horizontal && target == _GestureKind.price) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_canUseRulerAction || _kind != null) return;
      _stopFling();
      if (target == _GestureKind.price) {
        final current = _manualPrice ?? scale;
        final next = current.dragPriceAxis(deltaY: delta.dy, focalY: point.dy);
        if (next != current) setState(() => _manualPrice = next);
        return;
      }
      final pan = target == _GestureKind.plot && horizontal;
      final next = pan
          ? _viewport.pan(deltaX: -delta.dx, plotWidth: plot.width,
              candleCount: count, retainLeadingHistory: true)
          : _viewport.dragTimeAxis(deltaX: horizontal ? -delta.dx : -delta.dy,
              anchorX: point.dx, plotWidth: plot.width,
              candleCount: count, retainLeadingHistory: true);
      if (next != _viewport) setState(() => _viewport = next);
      // A scroll stream has no touch-down boundary. Request only once on
      // approach; backing away or a verified prepend re-arms the edge.
      _historyIntent(next, plot.width, count,
          towardOlder: pan && delta.dx < 0, wheelApproach: true);
    });
  }

  void _inspect(Offset point, Size plotSize, ChartPriceScale scale,
      {bool clampHeldContact = false}) {
    if (!_acceptsInput || !point.isFinite) return;
    if (clampHeldContact) {
      // This contact already owns the plot, so a thumb leaving its visual
      // bounds can reach the nearest edge without freezing the crosshair.
      point = Offset(
        point.dx.clamp(.5, plotSize.width - .5).toDouble(),
        point.dy.clamp(.5, plotSize.height - .5).toDouble(),
      );
    } else if (!(Offset.zero & plotSize).contains(point)) {
      return;
    }
    final pick = ChartCrosshairSnap.resolve(
      viewport: _viewport,
      touchX: point.dx,
      plotWidth: plotSize.width,
      candleCount: widget.candles.length,
      stickToVisible: clampHeldContact,
    );
    final index = pick.index;
    final price = scale.price(point.dy);
    _inspection.value =
        index != null && price.isFinite ? (index: index, price: price) : null;
  }

  void _stepCrosshair(int? direction, Size plot, ChartPriceScale scale) {
    if (!_canUseRulerAction || _horizontalScale._positions.isNotEmpty ||
        _kind != null || _drawingEditStart != null) return;
    if (direction == null) {
      _inspection.value = null;
      return;
    }
    final count = widget.candles.length;
    final (first, end) = _viewport.visibleIndices(
      plotWidth: plot.width, candleCount: count, overdraw: 0,
    );
    if (first >= end) return;
    _stopFling();
    double x(int index) => _viewport.chartX(
        index: index, candleCount: count, plotWidth: plot.width);
    var left = first;
    var right = end - 1;
    while (left <= right && x(left) < 0) { left++; }
    while (right >= left && x(right) >= plot.width) { right--; }
    if (right < left) return;
    final inspected = _inspection.value?.index;
    final index = inspected != null && inspected >= left && inspected <= right
        ? (inspected + direction).clamp(left, right)
        : (_viewport.indexAt(x: plot.width / 2, plotWidth: plot.width,
            candleCount: count) ?? right).clamp(left, right);
    final close = widget.candles[index].close;
    if (close.isFinite && scale.y(close).isFinite) {
      _inspection.value = (index: index, price: close);
    }
  }

  Future<void> _openVisibleCandleInspector() async {
    final plot = _previewGestureGeometry;
    if (!mounted || !_tickerVisible || !_appInteractive || plot == null) return;
    final snapshot = PineVisibleCandleSnapshot.capture(
      revealed: widget.revealedMarketCandles, market: widget.candles,
      opens: _axisTimes, viewport: _viewport, width: plot.width,
      inspected: _inspection.value?.index,
    );
    if (snapshot == null) return;
    _stopFling();
    final request = ++_visibleInspectorEpoch;
    final owner = widget.seriesIdentity;
    final scope = _drawingObjectScopes;
    final opens = _axisTimes;
    final selected = await showPreviewPanel<PineChartCandle>(
      context, previewLabel(context, 'فحص الشموع الظاهرة', 'Inspect visible candles'),
      _PineVisibleCandleInspector(snapshot,
        owner is String ? owner : null, canMark: !_drawing),
      fitContent: true,
    );
    if (!mounted || selected == null || !selected.confirmed ||
        request != _visibleInspectorEpoch || owner != widget.seriesIdentity ||
        scope != _drawingObjectScopes || !_tickerVisible || !_appInteractive ||
        _drawing || !identical(opens, _axisTimes)) return;
    final currentPlot = _previewGestureGeometry;
    final scale = _previewInspectionScale;
    if (currentPlot == null || scale == null) return;
    final index = PineWitnessTrend._indexOfTime(_axisTimes, selected.openUtcMs);
    final current = widget.revealedMarketCandles;
    if (index == null || index >= current.length ||
        !identical(current[index], selected) ||
        index >= widget.candles.length ||
        !identical(widget.candles[index], selected.candle)) return;

    final close = selected.candle.close;
    final x = _viewport.chartX(
      index: index, candleCount: current.length, plotWidth: currentPlot.width);
    final y = scale.y(close);
    if (!close.isFinite || !(Offset.zero & currentPlot).contains(Offset(x, y))) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(previewLabel(context, 'إغلاق الشمعة خارج العرض الحالي.',
            'The candle close is outside the current chart view.')),
      ));
      return;
    }
    // Update only the existing inspection/legend/HA readout, not the viewport,
    // drawing state or Pine/Replay input. The price is the admitted raw close.
    _inspection.value = (index: index, price: close);
  }

  Future<void> _openLoadedCandleLocator() async {
    if (!mounted || !_tickerVisible || !_appInteractive || _drawing ||
        _previewGestureGeometry == null || _axisTimes.isEmpty ||
        widget.revealedMarketCandles.length != _axisTimes.length) return;
    _stopFling();
    _retireViewportBookmark();
    final request = ++_visibleInspectorEpoch;
    final series = widget.seriesIdentity;
    final scope = _drawingObjectScopes;
    final opens = _axisTimes;
    final rows = widget.revealedMarketCandles;
    final market = widget.candles;
    final row = await showPreviewPanel<PineChartCandle>(
      context, previewLabel(context, 'تحديد شمعة محمّلة بالوقت', 'Locate loaded candle by UTC'),
      _PineLoadedCandleLocatorPanel(
        lookup: (input) => PineLoadedCandleLocator.lookup(input, opens, rows, market),
        first: opens.first, last: opens.last),
      fitContent: true,
    );
    if (!mounted || row == null ||
        request != _visibleInspectorEpoch || series != widget.seriesIdentity ||
        scope != _drawingObjectScopes || !_tickerVisible || !_appInteractive ||
        _drawing || !identical(opens, _axisTimes)) return;
    _focusLoadedCandle(row);
  }

  void _receiveChartCandleFocus() {
    final row = widget.chartCandleFocus?.value;
    if (row == null) return;
    _focusLoadedCandle(row);
  }

  void _focusLoadedCandle(PineChartCandle row) {
    if (!mounted || !row.confirmed || !_tickerVisible || !_appInteractive ||
        _drawing || _drawingEditStart != null) return;
    final plot = _previewGestureGeometry;
    if (plot == null) return;
    final index = PineWitnessTrend._indexOfTime(_axisTimes, row.openUtcMs);
    final live = widget.revealedMarketCandles;
    if (index == null || index >= live.length || index >= widget.candles.length ||
        !identical(live[index], row) || !identical(widget.candles[index], row.candle)) {
      return;
    }
    final next = _viewport.focusBar(
      index: index, plotWidth: plot.width, candleCount: live.length);
    final x = next.chartX(index: index, plotWidth: plot.width, candleCount: live.length);
    if (!x.isFinite || x < 0 || x >= plot.width) return;
    // This is a requested navigation, not a history edge approach.
    // Keep the independent price ruler and the exact raw close.
    _stopFling();
    _retireViewportBookmark();
    setState(() {
      _interruptInput(notify: false);
      _viewport = next;
      _inspection.value = (index: index, price: row.candle.close);
    });
  }

  void _armDrawing(PineWitnessDrawingKind kind) {
    _openPin = null;
    _endGesture();
    _drawing = !_drawing || _drawingKind != kind;
    if (_drawing) _drawingsHidden = false;
    _drawingKind = kind;
    _selectedDrawing = null;
    _inspection.value = null;
    _pending = null;
    _patternDraft.clear();
    _pendingSecond = null;
  }

  PineAnchoredVwapFit? _vwapFit(PineWitnessTrend drawing) {
    if (!widget.anchoredVwapWitness) return null;
    return _drawingLayout?.anchoredVwapFor(drawing) ??
        PineAnchoredVwapFit.compute(drawing, _axisTimes, widget.candles,
            intervalMs: widget.anchoredVwapIntervalMs);
  }

  bool _canApplyVwap(PineWitnessTrend drawing, {bool notify = false}) {
    final fit = _vwapFit(drawing);
    if (fit?.value != null) return true;
    if (notify) {
      final text = fit == null
          ? previewLabel(context, 'يلزم حجم تداول موثّق',
              'Verified traded volume required')
          : _vwapStatusLabel(fit.status, Directionality.of(context) == TextDirection.rtl);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
    }
    return false;
  }

  final _freehand = <PineFreehandSample>[];
  final _freehandContacts = <int>{};
  int? _freehandPointer;
  Offset? _lastFreehandPixel;
  bool get _inking => _drawing && _drawingKind.isFreehand;

  void _resetFreehand({bool resetContacts = false}) {
    _freehandPointer = null;
    _freehand.clear();
    _lastFreehandPixel = null;
    if (resetContacts) _freehandContacts.clear();
  }

  void _sampleFreehand(Offset point, Size plot, ChartPriceScale scale,
      {bool finish = false}) {
    final next = PineFreehandGeometry.pick(point, _axisTimes, _viewport, scale, plot);
    if (next == null) {
      // Do not bridge a pointer excursion onto rulers or unrevealed space.
      _resetFreehand();
      return;
    }
    final prev = _lastFreehandPixel;
    if (_freehand.isNotEmpty &&
        (_freehand.last == next || (!finish && prev != null && (prev - point).distanceSquared < 4))) return;
    if (_freehand.length >= PineFreehandGeometry.maxSamples) {
      final thin = <PineFreehandSample>[_freehand.first];
      for (var i = 2; i < _freehand.length; i += 2) {
        if (thin.last != _freehand[i]) thin.add(_freehand[i]);
      }
      if (thin.last != _freehand.last) thin.add(_freehand.last);
      _freehand..clear()..addAll(thin);
    }
    _freehand.add(next);
    _lastFreehandPixel = point;
  }

  void _freehandDown(PointerDownEvent e, Size plot, ChartPriceScale scale) {
    if (!_appInteractive || !_tickerVisible) return;
    _freehandContacts.add(e.pointer);
    if (_freehandContacts.length != 1) {
      setState(_resetFreehand);
      return;
    }
    if (e.buttons != kPrimaryButton || !(Offset.zero & plot).contains(e.localPosition)) return;
    setState(() {
      _freehandPointer = e.pointer;
      _sampleFreehand(e.localPosition, plot, scale);
    });
  }

  void _freehandUp(PointerEvent e, Size plot, ChartPriceScale scale, {required bool cancelled}) {
    if (!_freehandContacts.remove(e.pointer) || e.pointer != _freehandPointer) return;
    setState(() {
      if (!cancelled && _appInteractive && _tickerVisible) {
        _sampleFreehand(e.localPosition, plot, scale, finish: true);
        if (PineFreehandGeometry.valid(_freehand) && _drawings.length < 64 &&
            PineFreehandGeometry.project(_freehand, _axisTimes, _viewport, scale, plot) != null) {
          final samples = List<PineFreehandSample>.unmodifiable(_freehand);
          final stroke = PineWitnessTrend(samples.first.anchor, samples.last.anchor,
              kind: _drawingKind, freehandSamples: samples,
              palette: _drawingKind == PineWitnessDrawingKind.highlighter ? 3 : 0);
          _recordDrawingChange();
          _drawings = [..._drawings, stroke];
          _drawing = false;
        }
      }
      _resetFreehand();
    });
  }

  PineWitnessAnchor? _pickTrendAngle(
    PineWitnessAnchor fixed, Offset pointer, Size plot, ChartPriceScale scale,
  ) {
    final fixedIndex = PineWitnessTrend._indexOfTime(_axisTimes, fixed.openUtcMs);
    final index = _viewport.indexAt(x: pointer.dx, plotWidth: plot.width,
        candleCount: _axisTimes.length);
    if (fixedIndex == null || index == null || !pointer.isFinite ||
        !(Offset.zero & plot).contains(pointer)) return null;
    double xFor(int i) => _viewport.chartX(index: i, plotWidth: plot.width,
        candleCount: _axisTimes.length);
    final fixedX = xFor(fixedIndex);
    final fixedY = scale.y(fixed.price);
    if (!(Offset.zero & plot).contains(Offset(fixedX, fixedY))) return null;
    final dx = pointer.dx - fixedX;
    final dy = pointer.dy - fixedY;
    if (dx.abs() < .001 && dy.abs() < .001) return null;
    final sector = (math.atan2(dy, dx) / (math.pi / 4)).round();
    final vertical = sector.abs() == 2;
    final diagonal = sector.isOdd;
    final targetIndex = vertical ? fixedIndex : index;
    final targetX = xFor(targetIndex);
    if (!vertical && targetIndex == fixedIndex) return null;
    final targetY = vertical ? pointer.dy :
        diagonal ? fixedY + dy.sign * (targetX - fixedX).abs() : fixedY;
    if (!(Offset.zero & plot).contains(Offset(targetX, targetY))) return null;
    final price = vertical || diagonal ? scale.price(targetY) : fixed.price;
    return price.isFinite
        ? (openUtcMs: _axisTimes[targetIndex], price: price)
        : null;
  }

  PineWitnessAnchor? _pickDrawingAnchor(
    Offset point, Size plot, ChartPriceScale scale, PineWitnessDrawingKind kind,
  ) {
    final picked = PineWitnessTrend.pick(point, _axisTimes, _viewport, scale, plot);
    if (picked == null || !_drawingMagnet || !_canMagnetDrawings ||
        kind.isFreehand ||
        kind == PineWitnessDrawingKind.vertical ||
        kind == PineWitnessDrawingKind.signpost ||
        kind == PineWitnessDrawingKind.positionScenario ||
        kind == PineWitnessDrawingKind.regression) return picked;
    final index = PineWitnessTrend._indexOfTime(_axisTimes, picked.openUtcMs);
    if (index == null) return picked;
    return pineRawDrawingMagnet(
      picked, pointerY: point.dy, scale: scale,
      candle: widget.revealedMarketCandles[index],
      market: widget.candles[index],
    );
  }

  void _tap(Offset point, Size plot, ChartPriceScale scale) {
    if (_placingAnnotation || !point.isFinite || !(Offset.zero & plot).contains(point)) return;
    if (_drawingKind == PineWitnessDrawingKind.positionScenario && _pending != null) {
      final source = _pending!;
      final target = PinePositionScenario.pick(
          source, point, _axisTimes, _viewport, scale, plot);
      if (target == null) return;
      _recordDrawingChange();
      _drawings = [..._drawings, PineWitnessTrend(source, source,
          kind: _drawingKind, scenarioTarget: target,
          pattern: PineWitnessLinePattern.dashed)];
      _pending = null;
      _drawing = false;
      return;
    }
    if (_drawingKind == PineWitnessDrawingKind.anchoredText) {
      if (_axisTimes.isEmpty) return;
      final anchor = PinePlotTextAnchor.pick(point, plot, _axisTimes.last);
      if (anchor == null) return;
      _completeAnnotation(PineWitnessTrend(null, null,
          kind: _drawingKind, fill: PineWitnessFill.none, plotTextAnchor: anchor));
      return;
    }
    final next = _pickDrawingAnchor(point, plot, scale, _drawingKind);
    if (next == null) return;
    if (_drawingKind == PineWitnessDrawingKind.doubleCurve) {
      if (_patternDraft.length == 1 && _patternDraft.first == next) return;
      if (_patternDraft.length < 3) {
        _patternDraft.add(next);
        _pending = _patternDraft.first;
        return;
      }
      final shape = PineWitnessTrend(_patternDraft[0], _patternDraft[1],
          kind: _drawingKind, channelAnchor: _patternDraft[2], fourthAnchor: next);
      if (PineWitnessDrawingProjection.project(shape, _axisTimes, _viewport, scale, plot) == null) return;
      _recordDrawingChange();
      _drawings = [..._drawings, shape];
      _patternDraft.clear();
      _pending = null;
      _drawing = false;
      return;
    }
    if (_drawingKind.isChain) {
      _appendChain(point, next, plot, scale);
      return;
    }
    if (_drawingKind.isWave) {
      if (!PineWaveGeometry.canAppend(_patternDraft, next)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
            previewLabel(context, 'اختر شمعة لاحقة لكل نقطة.',
                'Choose a later candle for each point.'))));
        return;
      }
      _patternDraft.add(next);
      _pending = _patternDraft.first;
      if (_patternDraft.length == _drawingKind.waveLabels.length) {
        if (!PineWaveGeometry.valid(_drawingKind, _patternDraft) ||
            _patternDraft.any((p) => PineWitnessTrend._indexOfTime(
                _axisTimes, p.openUtcMs) == null)) {
          _pending = null;
          _patternDraft.clear();
          return;
        }
        final wave = PineWitnessTrend(_patternDraft[0], _patternDraft[1],
            kind: _drawingKind,
            extraPathAnchors: List.unmodifiable(_patternDraft.skip(2)));
        _recordDrawingChange();
        _drawings = [..._drawings, wave];
        _drawing = false;
        _pending = _pendingSecond = null;
        _patternDraft.clear();
      }
      return;
    }
    if (_drawingKind.isHarmonic) {
      if (!PineHarmonicGeometry.nextAllowed(_patternDraft, next)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
          previewLabel(context, 'اختر شمعة لاحقة عند انعطاف معاكس.',
              'Choose a later candle on the opposite swing.'),
        )));
        return;
      }
      _patternDraft.add(next);
      _pending = _patternDraft.first;
      if (_patternDraft.length == _drawingKind.patternLabels.length) {
        final candidate = PineWitnessTrend(_patternDraft[0], _patternDraft[1],
            kind: _drawingKind, channelAnchor: _patternDraft[2],
            fourthAnchor: _patternDraft[3], fifthAnchor: _patternDraft.length == 5 ? next : null);
        if (!PineHarmonicGeometry.valid(candidate.kind, _patternDraft)) return;
        _recordDrawingChange();
        _drawings = [..._drawings, candidate];
        _pending = null;
        _patternDraft.clear();
        _drawing = false;
      }
      return;
    }
    if (_drawingKind.singleAnchor) {
      final candidate = PineWitnessTrend(next, next, kind: _drawingKind,
          fill: _drawingKind == PineWitnessDrawingKind.chartText
              ? PineWitnessFill.none : PineWitnessFill.original);
      if (candidate.kind == PineWitnessDrawingKind.anchoredVwap &&
          !_canApplyVwap(candidate, notify: true)) return;
      if (_drawingKind.requiresAnnotationText) {
        _pending = next;
        _completeAnnotation(candidate);
        return;
      }
      _recordDrawingChange();
      _drawings = [..._drawings, candidate];
      _drawing = false;
      return;
    }
    if (_drawingKind.threeAnchors) {
      if (_pending == null) {
        _pending = next;
      } else if (_pendingSecond == null) {
        if (PineWitnessTrend.hasArea(_drawingKind, _pending!, next)) {
          _pendingSecond = next;
        } else if (_drawingKind.isPosition) {
          _invalidPosition();
        }
      } else {
        final candidate = PineWitnessTrend(_pending!, _pendingSecond!,
            kind: _drawingKind, channelAnchor: next);
        if (PineWitnessDrawingProjection.project(
            candidate, _axisTimes, _viewport, scale, plot) == null) {
          if (_drawingKind.isPosition) {
            _invalidPosition(sameTime: _pending!.openUtcMs == _pendingSecond!.openUtcMs &&
                _pending!.openUtcMs == next.openUtcMs);
          }
          return;
        }
        _recordDrawingChange();
        _drawings = [..._drawings, candidate];
        _pending = _pendingSecond = null;
        _patternDraft.clear();
        _drawing = false;
      }
      return;
    }
    final first = _pending;
    if (first == null) {
      _pending = next;
      return;
    }
    final last = _drawingKind == PineWitnessDrawingKind.signpost
        ? (openUtcMs: first.openUtcMs, price: next.price)
        : _trendAngleSnap && _drawingKind == PineWitnessDrawingKind.trend
        ? _pickTrendAngle(first, point, plot, scale)
        : next;
    if (last == null) return;
    if (PineWitnessTrend.hasArea(_drawingKind, first, last)) {
      final candidate = PineWitnessTrend(first, last, kind: _drawingKind);
      if (candidate.kind.requiresAnnotationText) {
        _completeAnnotation(candidate);
        return;
      }
      if (candidate.kind.isOrientedShape && PineWitnessDrawingProjection.project(
          candidate, _axisTimes, _viewport, scale, plot) == null) return;
      if (candidate.kind == PineWitnessDrawingKind.regression &&
          (!widget.regressionWitness ||
            PineRegressionTrendFit.compute(candidate, _axisTimes, widget.candles) == null)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content:
          Text(previewLabel(context, 'اختر نطاقًا من الشموع المعروضة ضمن الحد.',
            'Choose a supported interval of revealed candles.'))));
        return;
      }
      _recordDrawingChange();
      _drawings = [..._drawings, candidate];
      _pending = null;
      _patternDraft.clear();
      _pendingSecond = null;
      _drawing =
          _drawingKind == PineWitnessDrawingKind.trend && _drawings.length < 64;
    }
  }

  ({int index, Offset position})? _drawingHandleAt(
    Offset point,
    Size plot,
    ChartPriceScale scale,
  ) {
    final i = _selectedDrawing;
    if (i == null) return null;
    final drawing = _drawings[i];
    if (drawing.positionLocked || drawing.hidden || drawing.kind.isFreehand) return null;
    final projected = _drawingProjection(drawing, plot, scale);
    if (projected == null) return null;
    return PineWitnessTrend.nearestVisibleHandle(
      point,
      plot,
      projected.wave?.points ?? projected.curved?.controls ?? projected.chain?.vertices ?? projected.orientedShape?.controls ?? projected.harmonic?.points ?? drawing.controlPoints(projected.first, projected.last, plot,
          projected.control),
    );
  }

  void _togglePin(PineWitnessTrend pin) {
    if (!_appInteractive || !_tickerVisible || _drawingsHidden || _drawing ||
        _drawingEditStart != null ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        pin.hidden || !_drawingRevealed(pin)) return;
    final index = _drawings.indexOf(pin);
    if (index < 0 ||
        _drawingLayout?.forDrawing(pin)?.annotation?.visiblePoint != true) return;
    setState(() {
      if (identical(_openPin, pin)) {
        _openPin = null;
        _selectedDrawing = null;
      } else {
        _openPin = pin;
        _selectedDrawing = index;
        _inspection.value = null;
      }
    });
  }

  int? _drawingAt(Offset point, Size plot, ChartPriceScale scale) {
    if (_drawingsHidden || !(Offset.zero & plot).contains(point)) return null;
    for (var i = _drawings.length - 1; i >= 0; i--) {
      final drawing = _drawings[i];
      if (drawing.hidden) continue;
      final projected = _drawingProjection(drawing, plot, scale);
      if (projected == null) continue;
      if (drawing.kind.isPosition) {
        if (projected.position!.hit(point, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind == PineWitnessDrawingKind.anchoredVwap) {
        if (projected.anchoredVwap!.hit(point)) return i;
        continue;
      }
      if (projected.resistance case final resistance?) {
        if (resistance.hit(point, drawing.strokeWidth)) return i;
        continue;
      }
      if (projected.scenario case final scenario?) {
        if (scenario.hit(point, drawing.strokeWidth)) return i;
        continue;
      }
      if (projected.wave case final wave?) {
        if (wave.hit(point, drawing.strokeWidth)) return i;
        continue;
      }
      if (projected.freehand case final stroke?) {
        if (stroke.hit(point, PineFreehandGeometry.width(drawing.kind, drawing.strokeWidth))) return i;
        continue;
      }
      if (projected.curved case final curve?) {
        if (curve.hit(point, drawing.strokeWidth, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (projected.chain case final chain?) {
        if (chain.hit(point, width: drawing.strokeWidth, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (projected.annotation case final annotation?) {
        if (drawing.kind == PineWitnessDrawingKind.pin) {
          if (annotation.hitPin(point)) return i;
          if (!identical(_openPin, drawing)) continue;
        }
        final card = annotation.layout(drawing, Theme.of(context).textTheme.bodySmall,
            Directionality.of(context), priceDigits: widget.witnessStyle?.chrome?.digits,
            legendBand: _drawingLegendBand(plot));
        if (card == null) continue;
        try {
          if (annotation.hit(card, point)) return i;
        } finally {
          card.dispose();
        }
        continue;
      }
      if (drawing.kind.isOrientedShape) {
        if (projected.orientedShape!.hit(point, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind.isHarmonic) {
        if (projected.harmonic!.hit(point, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind.isGann) {
        if (projected.gann!.hit(point)) return i;
        continue;
      }
      if (drawing.kind.isFibTime) {
        if (projected.fibTime!.hit(point, guide: drawing.fibGuide,
            fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind == PineWitnessDrawingKind.fibExtension) {
        if (projected.fibExtension!.hit(point,
            guide: drawing.fibGuide, fill: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind.isRawChannel ||
          drawing.kind == PineWitnessDrawingKind.regression) {
        if (projected.priceChannel!.sections.any((section) =>
            section.hit(point, fill: drawing.fillEnabled))) return i;
        continue;
      }
      if (drawing.kind.isRange) {
        if (projected.hitRange(drawing.kind, point, drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind == PineWitnessDrawingKind.ellipse ||
          drawing.kind == PineWitnessDrawingKind.triangle) {
        if (projected.hitFilledShape(drawing.kind, point, interior: drawing.fillEnabled)) return i;
        continue;
      }
      if (drawing.kind.usesProjectedStroke
          ? projected.strokes(drawing.kind, plot).any((segment) =>
              PineWitnessTrend.distanceToSegment(
                  point, segment.$1, segment.$2) <= 10)
          : drawing.hitBody(point, projected.first, projected.last, scale,
              parallel: projected.parallel)) {
        return i;
      }
    }
    return null;
  }

  void _moveEndpoint(Offset focal, Size plot, ChartPriceScale scale) {
    final index = _selectedDrawing;
    final handle = _editingHandle;
    final origin = _plotDown;
    if (index == null || handle == null || origin == null) return;
    final endpoint = handle.index;
    final old = _drawings[index];
    if (old.kind == PineWitnessDrawingKind.positionScenario) {
      final at = PineWitnessTrend.draggedHandle(handle.position, origin, focal);
      final picked = endpoint == 0
          ? PineWitnessTrend.pick(at, _axisTimes, _viewport, scale, plot) : old.first;
      final target = endpoint == 1
          ? PinePositionScenario.pick(old.first, at, _axisTimes, _viewport, scale, plot)
          : old.scenarioTarget;
      if (picked == null || target == null) return;
      final updated = old.copyWith(first: picked, last: picked, scenarioTarget: target);
      if (old.sameAnchorsAndStyle(updated)) return;
      setState(() {
        _drawingEditStart ??= _drawings;
        _drawings = [..._drawings]..[index] = updated;
      });
      return;
    }
    if (old.kind == PineWitnessDrawingKind.anchoredText) {
      _movePlotText(index, old, PineWitnessTrend.draggedHandle(
          handle.position, origin, focal), plot);
      return;
    }
    final horizontal = old.kind == PineWitnessDrawingKind.horizontal;
    // Preserve the grab offset. Touching the edge of a handle must not jump
    // the drawing to the pointer before the pointer has actually moved.
    final point =
        PineWitnessTrend.draggedHandle(handle.position, origin, focal);
    final price = scale.price(point.dy);
    final next = horizontal
        ? (point.isFinite &&
                (Offset.zero & plot).contains(point) &&
                price.isFinite
            ? (openUtcMs: old.first.openUtcMs, price: price)
            : null)
        : _trendAngleSnap && old.kind == PineWitnessDrawingKind.trend
        ? _pickTrendAngle(endpoint == 0 ? old.last : old.first, point, plot, scale)
        : _pickDrawingAnchor(point, plot, scale, old.kind);
    if (next == null) return;
    final baseNext = old.kind == PineWitnessDrawingKind.regression
        ? (openUtcMs: next.openUtcMs, price: endpoint == 0 ? old.first.price : old.last.price)
        : next;
    final first = switch (old.kind) {
      PineWitnessDrawingKind.vertical =>
        (openUtcMs: next.openUtcMs, price: old.first.price),
      _ => endpoint == 0 ? baseNext : old.first,
    };
    final last = old.kind == PineWitnessDrawingKind.signpost
        ? (openUtcMs: first.openUtcMs, price: endpoint == 1 ? next.price : old.last.price)
        : old.kind.singleAnchor
        ? first
        : endpoint == 1
            ? baseNext
            : old.last;
    final vertexList = old.kind.isChain || old.kind.isWave;
    final third = !vertexList && endpoint == 2 ? next : old.channelAnchor;
    final extra = vertexList && endpoint >= 2
        ? (old.extraPathAnchors.toList()..[endpoint - 2] = next) : old.extraPathAnchors;
    final updated = old.copyWith(first: first, last: last, channelAnchor: third,
        fourthAnchor: !vertexList && endpoint == 3 ? next : old.fourthAnchor,
        fifthAnchor: !vertexList && endpoint == 4 ? next : old.fifthAnchor,
        extraPathAnchors: extra);
    if (!PineWitnessTrend.hasArea(old.kind, first, last) ||
        updated.sameAnchorsAndStyle(old)) return;
    if ((old.kind.isWave || old.kind.threeAnchors || old.kind.isHarmonic || old.kind.isOrientedShape || old.kind.isChain || old.kind.isCurved) &&
        PineWitnessDrawingProjection.project(
            updated, _axisTimes, _viewport, scale, plot) == null) return;
    if (old.kind == PineWitnessDrawingKind.regression &&
        PineRegressionTrendFit.compute(updated, _axisTimes, widget.candles) == null) return;
    if (old.kind == PineWitnessDrawingKind.anchoredVwap && !_canApplyVwap(updated)) return;
    setState(() {
      _drawingEditStart ??= _drawings;
      _drawings = [..._drawings]..[index] = updated;
    });
  }

  PineWitnessTrend _fencePlotTextUpdate(PineWitnessTrend drawing) {
    final current = drawing.plotTextAnchor;
    return current == null || _axisTimes.isEmpty ? drawing :
        drawing.copyWith(plotTextAnchor: current.availableFrom(_axisTimes.last));
  }

  void _movePlotText(int index, PineWitnessTrend start, Offset target, Size plot) {
    if (_axisTimes.isEmpty || !target.isFinite || plot.isEmpty) return;
    final old = _drawings[index];
    final anchor = PinePlotTextAnchor.pick(
        Offset(target.dx.clamp(0.0, plot.width), target.dy.clamp(0.0, plot.height)),
        plot, math.max(start.plotTextAnchor!.availableFromUtcMs, _axisTimes.last));
    if (anchor == null || old.plotTextAnchor?.fraction == anchor.fraction) return;
    setState(() {
      _drawingEditStart ??= _drawings;
      _drawings = [..._drawings]..[index] = start.copyWith(plotTextAnchor: anchor);
    });
  }

  void _translateDrawing(Offset point, Size plot, ChartPriceScale scale) {
    final index = _selectedDrawing;
    final start = _translationStart;
    final origin = _plotDown;
    if (index == null ||
        start == null ||
        origin == null ||
        !(Offset.zero & plot).contains(point)) return;
    if (start.kind == PineWitnessDrawingKind.positionScenario) {
      final shift = (point.dx - origin.dx) / _viewport.barWidth;
      if (!shift.isFinite) return;
      final updated = start.translated(_axisTimes, scale,
          barDelta: shift.round(), verticalPixels: point.dy - origin.dy);
      if (updated == null || updated.sameAnchorsAndStyle(_drawings[index])) return;
      setState(() {
        _drawingEditStart ??= _drawings;
        _drawings = [..._drawings]..[index] = updated;
      });
      return;
    }
    if (start.kind.isFreehand) {
      final samples = PineFreehandGeometry.moved(start.freehandSamples, _axisTimes,
          scale, (point.dx - origin.dx) / _viewport.barWidth, point.dy - origin.dy);
      if (samples == null) return;
      final updated = start.copyWith(first: samples.first.anchor, last: samples.last.anchor,
          freehandSamples: samples);
      if (updated.sameAnchorsAndStyle(_drawings[index])) return;
      setState(() {
        _drawingEditStart ??= _drawings;
        _drawings = [..._drawings]..[index] = updated;
      });
      return;
    }
    if (start.kind == PineWitnessDrawingKind.anchoredText) {
      _movePlotText(index, start, start.plotTextAnchor!.project(plot) + point - origin, plot);
      return;
    }
    final a = _viewport.indexAt(
        x: origin.dx, plotWidth: plot.width, candleCount: _axisTimes.length);
    final b = _viewport.indexAt(
        x: point.dx, plotWidth: plot.width, candleCount: _axisTimes.length);
    if (a == null || b == null) return;
    final updated = start.translated(_axisTimes, scale,
        barDelta: b - a, verticalPixels: point.dy - origin.dy);
    final old = _drawings[index];
    if (updated == null ||
        (updated.kind.isOrientedShape && PineWitnessDrawingProjection.project(
            updated, _axisTimes, _viewport, scale, plot) == null) ||
        (updated.kind.isPosition && updated.positionDistances == null) ||
        (updated.kind == PineWitnessDrawingKind.anchoredVwap && !_canApplyVwap(updated)) ||
        (updated.kind == PineWitnessDrawingKind.regression &&
         PineRegressionTrendFit.compute(updated, _axisTimes, widget.candles) == null) ||
        old.sameAnchorsAndStyle(updated)) {
      return;
    }
    setState(() {
      _drawingEditStart ??= _drawings;
      _drawings = [..._drawings]..[index] = updated;
    });
  }

  Widget? _menuCheck(BuildContext context, bool value) => value
      ? Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: PreviewGlyph(Icons.check,
              color: PreviewPalette.of(context).accent),
        )
      : null;

  bool _drawingShelfBusy = false;
  int _drawingShelfScopeRevision = 0;

  Future<bool> _confirmShelfAction(bool save) async {
    final result = await showPreviewPanel<bool>(
      context,
      save
          ? previewLabel(context, 'استبدال النسخة المحلية', 'Overwrite local copy')
          : previewLabel(context, 'استعادة النسخة المحلية', 'Restore local copy'),
      Builder(builder: (panel) => Column(children: [
        PreviewRow(
          title: save
              ? previewLabel(panel, 'استبدال', 'Overwrite')
              : previewLabel(panel, 'استعادة', 'Restore'),
          onTap: () => Navigator.pop(panel, true),
        ),
        PreviewRow(
          title: previewLabel(panel, 'إلغاء', 'Cancel'),
          onTap: () => Navigator.pop(panel, false),
        ),
      ])),
    );
    return result == true;
  }

  Future<void> _drawingShelf({required bool save}) async {
    final scope = widget.drawingShelfScope;
    final store = widget.drawingShelfStore;
    final revision = _drawingShelfScopeRevision;
    final series = widget.seriesIdentity;
    final observed = _drawings;
    if (scope == null || _drawingShelfBusy || _pending != null ||
        _drawingEditStart != null || save && observed.isEmpty) return;
    bool fresh() => mounted && revision == _drawingShelfScopeRevision &&
        widget.drawingShelfScope == scope &&
        identical(widget.drawingShelfStore, store) &&
        widget.seriesIdentity == series && widget.drawingWitness &&
        widget.witnessStyle?.editDrawings == true && _appInteractive &&
        identical(_drawings, observed) && _pending == null &&
        _drawingEditStart == null;

    void notice(String ar, String en) {
      if (!fresh()) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(previewLabel(context, ar, en))),
      );
    }

    _drawingShelfBusy = true;
    try {
      final recordKey = PineDrawingShelfStore.key(scope);
      final raw = await SecureRecordQueue.run(recordKey, () => store.read(scope));
      if (!fresh()) return;
      if (!save && raw == null) {
        notice('لا توجد رسومات محفوظة', 'No saved drawings');
        return;
      }
      if (save && raw != null) {
        PineDrawingShelfCodec.decode(scope, raw, _axisTimes);
      }
      final confirmation = save ? raw != null : observed.isNotEmpty;
      if (confirmation && !await _confirmShelfAction(save)) return;
      if (!fresh()) return;
      if (save) {
        final encoded = PineDrawingShelfCodec.encode(scope, observed, _axisTimes);
        final saved = await SecureRecordQueue.run(PineDrawingShelfStore.key(scope), () async {
          final current = await store.read(scope);
          if (!fresh() || current != raw) return false;
          if (current != null) PineDrawingShelfCodec.decode(scope, current, _axisTimes);
          PineDrawingShelfCodec.decode(scope, encoded, _axisTimes);
          await store.write(scope, encoded);
          return true;
        });
        if (!saved) {
          notice('تغيرت الرسومات المحفوظة. أعد المحاولة', 'Saved drawings changed. Retry');
          return;
        }
        notice('حُفظت الرسومات على هذا الجهاز', 'Drawings saved on this device');
      } else {
        // The sheet can remain open across a write by another chart.
        // Restore only the snapshot the user agreed to load.
        final current = await SecureRecordQueue.run(recordKey, () => store.read(scope));
        if (!fresh()) return;
        if (current != raw) {
          notice('تغيرت الرسومات المحفوظة. أعد المحاولة', 'Saved drawings changed. Retry');
          return;
        }
        final restored = PineDrawingShelfCodec.decode(scope, raw!, _axisTimes);
        notice('استُعيدت الرسومات المحلية', 'Local drawings restored');
        setState(() {
          _endGesture();
          _recordDrawingChange();
          _drawings = restored;
          _drawingsHidden = false;
          _selectedDrawing = null;
          _drawing = false;
          _pending = _pendingSecond = null;
          _patternDraft.clear();
        });
      }
    } on PineDrawingShelfUnrevealed {
      notice('حمّل الشموع الأصلية أولًا', 'Load the original candles first');
    } catch (_) {
      notice('تعذّر الوصول إلى الرسومات المحفوظة',
          'Could not access saved drawings');
    } finally {
      _drawingShelfBusy = false;
    }
  }

  bool _drawingRevealed(PineWitnessTrend drawing) {
    if (drawing.kind == PineWitnessDrawingKind.anchoredText) {
      return drawing.plotTextAnchor?.revealed(_axisTimes) ?? false;
    }
    bool contains(PineWitnessAnchor p) =>
        PineWitnessTrend._indexOfTime(_axisTimes, p.openUtcMs) != null;
    final third = drawing.channelAnchor;
    return (drawing.kind != PineWitnessDrawingKind.regression ||
        widget.regressionWitness) &&
        (drawing.kind != PineWitnessDrawingKind.anchoredVwap || widget.anchoredVwapWitness) &&
        contains(drawing.first) && contains(drawing.last) &&
        (third == null || contains(third)) &&
        (drawing.fourthAnchor == null || contains(drawing.fourthAnchor!)) &&
        (drawing.fifthAnchor == null || contains(drawing.fifthAnchor!)) &&
        drawing.extraPathAnchors.every(contains) &&
        drawing.freehandSamples.every((sample) => contains(sample.anchor));
  }

  double _drawingLegendBand(Size plot) {
    final witness = widget.witnessStyle;
    final chrome = witness?.chrome;
    return witness?.reserveCompactLegend == true && chrome != null && plot.width > 16
        ? PineWitnessLegendPainter.compactBandHeight(
            plot.height, chrome.volumesFor(widget.candles.length) != null)
        : 0;
  }

  bool _canSelectObject(PineWitnessTrend drawing) {
    if (drawing.hidden || _drawingsHidden || !_drawingRevealed(drawing)) {
      return false;
    }
    final plot = _previewGestureGeometry;
    final projection = _drawingLayout?.forDrawing(drawing);
    if (plot == null || projection == null) return false;
    if (drawing.kind.isPosition) {
      return projection.position!.bounds.overlaps(Offset.zero & plot);
    }
    if (drawing.kind == PineWitnessDrawingKind.anchoredVwap) {
      return projection.anchoredVwap!.visible(plot);
    }
    if (projection.resistance case final resistance?) return resistance.strokes.isNotEmpty;
    if (projection.scenario case final scenario?) return scenario.visible;
    if (projection.wave case final wave?) return wave.visible;
    if (projection.freehand case final stroke?) {
      return stroke.visible(PineFreehandGeometry.width(drawing.kind, drawing.strokeWidth));
    }
    if (projection.curved case final curve?) return curve.visible(plot, drawing.strokeWidth, fill: drawing.fillEnabled);
    if (projection.chain case final chain?) return chain.visible(plot, width: drawing.strokeWidth, fill: drawing.fillEnabled);
    if (projection.annotation case final annotation?) {
      if (drawing.kind == PineWitnessDrawingKind.pin) return annotation.visiblePoint;
      final card = annotation.layout(
          drawing, Theme.of(context).textTheme.bodySmall, Directionality.of(context),
          priceDigits: widget.witnessStyle?.chrome?.digits,
          legendBand: _drawingLegendBand(plot));
      if (card == null) return false;
      card.dispose();
      return true;
    }
    if (drawing.kind.isOrientedShape) return projection.orientedShape!.visible(fill: drawing.fillEnabled);
    if (drawing.kind.isHarmonic) return projection.harmonic!.visible(plot);
    if (drawing.kind.isGann) return projection.gann!.visible;
    if (drawing.kind.isFibTime) {
      return projection.fibTime!.visible(plot, guide: drawing.fibGuide);
    }
    if (drawing.kind == PineWitnessDrawingKind.fibExtension) {
      return projection.fibExtension!.visible(plot, guide: drawing.fibGuide);
    }
    if (drawing.kind.isRawChannel ||
        drawing.kind == PineWitnessDrawingKind.regression) {
      return projection.priceChannel!.visible;
    }
    if (drawing.kind.isRange) {
      return projection.rangeBounds(drawing.kind).overlaps(Offset.zero & plot);
    }
    if (drawing.kind.usesProjectedStroke) {
      return projection.strokes(drawing.kind, plot).isNotEmpty;
    }
    final first = projection.first;
    final last = projection.last;
    if (PineWitnessDrawingProjection.hasVisibleExtent(first, last, plot)) {
      return true;
    }
    final third = projection.control;
    return third != null &&
        (PineWitnessDrawingProjection.hasVisibleExtent(first, third, plot) ||
         PineWitnessDrawingProjection.hasVisibleExtent(last, third, plot));
  }

  /// Locate only a genuine, already revealed market anchor that is off the
  /// horizontal viewport. Hidden/plot-fixed drawings never become visible by
  /// navigation, and a manual price range is not silently changed.
  ChartViewport? _locateDrawingViewport(PineWitnessTrend drawing) {
    final plot = _previewGestureGeometry;
    if (plot == null || drawing.hidden || _drawingsHidden ||
        drawing.plotTextAnchor != null || !_drawingRevealed(drawing)) return null;
    final index = PineWitnessTrend._indexOfTime(_axisTimes, drawing.first.openUtcMs);
    if (index == null) return null;
    final options = (
      index: index, plotWidth: plot.width, candleCount: _axisTimes.length);
    final oldX = _viewport.chartX(index: options.index,
        plotWidth: options.plotWidth, candleCount: options.candleCount);
    if (!oldX.isFinite || (oldX >= 0 && oldX < plot.width)) return null;
    final result = _viewport.focusBar(index: options.index,
        plotWidth: options.plotWidth, candleCount: options.candleCount);
    final nextX = result.chartX(index: options.index,
        plotWidth: options.plotWidth, candleCount: options.candleCount);
    return result != _viewport && nextX.isFinite && nextX >= 0 &&
        nextX < plot.width ? result : null;
  }

  bool get _canOpenDrawingObjectsDirectly =>
      _tickerVisible && _appInteractive && _drawingEditStart == null &&
      _pending == null && _patternDraft.isEmpty && _freehandContacts.isEmpty &&
      _drawings.any(_drawingRevealed);

  Future<void> _openDrawingObjectsDirectly() async {
    // The rendered shortcut may have been obtained before a new draft,
    // Replay rewind or another admitted data scope. Recheck at activation.
    if (!_canOpenDrawingObjectsDirectly ||
        widget.witnessStyle?.editDrawings != true ||
        widget.witnessStyle?.reserveCompactLegend != true) return;
    await _manageDrawingObjects();
  }

  Future<void> _manageDrawingObjects() async {
    _stopFling();
    final scope = _drawingObjectScopes;
    final locationEpoch = _visibleInspectorEpoch;
    final times = _axisTimes;
    bool canLocate(PineWitnessTrend drawing) =>
        _tickerVisible && locationEpoch == _visibleInspectorEpoch &&
        identical(times, _axisTimes) && _locateDrawingViewport(drawing) != null;
    bool fresh() => mounted && _drawingObjectScopes == scope &&
        widget.drawingWitness && widget.witnessStyle?.editDrawings == true &&
        _appInteractive;
    List<PineWitnessTrend> items() => fresh()
        ? _drawings.where(_drawingRevealed).toList(growable: false)
        : const [];
    bool reorderLayers(
      List<PineWitnessTrend> observed,
      List<PineWitnessTrend> revealed,
      Set<PineWitnessTrend> targets, {
      required bool toFront,
      bool oneStep = false,
    }) {
      final reordered = PineDrawingLayerOrder.move(
          observed, revealed, targets, toFront: toFront, oneStep: oneStep);
      if (reordered == null) return false;
      final selected = _selectedDrawing;
      final selectedObject = selected == null ? null : observed[selected];
      setState(() {
        _interruptInput(notify: false);
        _recordDrawingChange();
        _drawings = reordered;
        final index = reordered.indexWhere((d) => identical(d, selectedObject));
        _selectedDrawing = index < 0 ? null : index;
      });
      _drawingObjectsRevision.value++;
      _refreshDrawingObjects();
      return true;
    }

    bool canMoveLayer(PineWitnessTrend drawing, bool toFront) =>
        fresh() && _tickerVisible && _drawingEditStart == null &&
        _pending == null && _patternDraft.isEmpty && _freehandContacts.isEmpty &&
        PineDrawingLayerOrder.canMoveOne(items(), drawing, toFront: toFront);

    Future<void> openBatch() async {
      if (!fresh() || !_tickerVisible || _drawingEditStart != null ||
          _pending != null || _patternDraft.isNotEmpty || _freehand.isNotEmpty) return;
      final observed = _drawings;
      final lease = _visibleInspectorEpoch;
      final source = _axisTimes;
      final candidates = List<PineWitnessTrend>.unmodifiable(items());
      if (candidates.isEmpty) return;
      final choice = await showPreviewPanel<_DrawingBatchChange>(
        context,
        previewLabel(context, 'إدارة الرسومات المحددة', 'Manage selected drawings'),
        _DrawingBatchPanel(candidates,
            copyCapacity: _drawingObjectLimit - observed.length),
        fitContent: true,
      );
      if (choice == null || !fresh() || !_tickerVisible ||
          lease != _visibleInspectorEpoch || !identical(source, _axisTimes) ||
          !identical(observed, _drawings) || _drawingEditStart != null ||
          _pending != null || _patternDraft.isNotEmpty || _freehand.isNotEmpty) return;

      // Validate the whole transaction before changing any object. Indexes
      // from the sheet are presentation only, not live list identifiers.
      final targets = Set<PineWitnessTrend>.identity()..addAll(choice.targets);
      final current = Set<PineWitnessTrend>.identity()..addAll(observed);
      if (targets.isEmpty || targets.length != choice.targets.length ||
          targets.any((d) => !current.contains(d) || !_drawingRevealed(d))) return;
      if (choice.property == _DrawingBatchProperty.stack ||
          choice.property == _DrawingBatchProperty.step) {
        reorderLayers(observed, candidates, targets, toFront: choice.value,
            oneStep: choice.property == _DrawingBatchProperty.step);
        return;
      }
      final grouping = choice.property == _DrawingBatchProperty.group;
      if (grouping && !PineWitnessTrend.validName(choice.group)) return;
      final duplicate = choice.property == _DrawingBatchProperty.duplicate;
      final delete = choice.property == _DrawingBatchProperty.delete;
      if (delete && !choice.value) return;
      if (duplicate &&
          (!choice.value || observed.length + targets.length > _drawingObjectLimit)) {
        return;
      }
      final changed = Set<PineWitnessTrend>.identity()
        ..addAll(targets.where((d) => grouping
            ? d.groupName != choice.group
            : choice.property.valueOf(d) != choice.value));
      if (changed.isEmpty) return;
      setState(() {
        _interruptInput(notify: false);
        _recordDrawingChange();
        if (delete) {
          final selected = _selectedDrawing;
          final selectedObject = selected == null ? null : observed[selected];
          _drawings = [for (final d in observed) if (!targets.contains(d)) d];
          final i = selectedObject == null ? -1 :
              _drawings.indexWhere((d) => identical(d, selectedObject));
          _selectedDrawing = i < 0 ? null : i;
          return;
        }
        if (duplicate) {
          // Copy original drawings in their actual stacking order. Every
          // copy gets an independent text-edit lease without offsetting time.
          _drawings = [
            ...observed,
            for (final d in observed)
              if (targets.contains(d)) _fencePlotTextUpdate(d.copyWith()),
          ];
          return;
        }
        final selected = _selectedDrawing;
        if (choice.property == _DrawingBatchProperty.visibility &&
            selected != null && changed.contains(observed[selected])) {
          _selectedDrawing = null;
        }
        _drawings = [
          for (final d in observed)
            if (changed.contains(d))
              switch (choice.property) {
                _DrawingBatchProperty.visibility =>
                  _fencePlotTextUpdate(d.copyWith(hidden: choice.value)),
                _DrawingBatchProperty.position =>
                  d.copyWith(positionLocked: choice.value),
                _DrawingBatchProperty.group =>
                  _fencePlotTextUpdate(d.copyWith(groupName: choice.group)),
                _DrawingBatchProperty.duplicate ||
                  _DrawingBatchProperty.delete ||
                  _DrawingBatchProperty.step ||
                  _DrawingBatchProperty.stack => d,
              }
            else d,
        ];
      });
      _drawingObjectsRevision.value++;
      _refreshDrawingObjects();
    }

    await showPreviewPanel<void>(
      context,
      previewLabel(context, 'عناصر الرسم', 'Drawing objects'),
      _PineDrawingObjects(
        revision: _drawingObjectsRevision,
        items: items,
        openBatch: openBatch,
        canSelect: (drawing) => fresh() && _canSelectObject(drawing),
        canLocate: (drawing) => fresh() && canLocate(drawing),
        canMoveLayer: canMoveLayer,
        groupHidden: () => fresh() && _drawingsHidden,
        canDuplicate: () => fresh() && _drawings.length < _drawingObjectLimit,
        dataStatus: (context, drawing) {
          if (!fresh() || drawing.kind != PineWitnessDrawingKind.anchoredVwap) return null;
          final fit = _vwapFit(drawing);
          return fit == null ? null
              : _vwapStatusLabel(fit.status, Directionality.of(context) == TextDirection.rtl);
        },
        apply: (drawing, action) async {
          if (!fresh() || _drawingEditStart != null || _pending != null ||
              !_drawingRevealed(drawing)) return false;
          final oneStep = action == _DrawingObjectAction.forward ||
              action == _DrawingObjectAction.backward;
          if (oneStep || action == _DrawingObjectAction.front ||
              action == _DrawingObjectAction.back) {
            final toFront = action == _DrawingObjectAction.front ||
                action == _DrawingObjectAction.forward;
            if (!canMoveLayer(drawing, toFront)) return false;
            return reorderLayers(
                _drawings, items(), Set<PineWitnessTrend>.identity()..add(drawing),
                toFront: toFront, oneStep: oneStep);
          }
          var index = _drawings.indexOf(drawing);
          if (index < 0) return false;
          if (action == _DrawingObjectAction.rename) {
            final observed = _drawings;
            final lease = _visibleInspectorEpoch;
            final source = _axisTimes;
            final name = await _editObjectName(context, drawing.objectName);
            if (name == null || !fresh() || !_tickerVisible ||
                lease != _visibleInspectorEpoch || !identical(source, _axisTimes) ||
                !identical(observed, _drawings) || _drawingEditStart != null ||
                _pending != null || !_drawingRevealed(drawing) ||
                name == drawing.objectName || !PineWitnessTrend.validName(name)) {
              return false;
            }
            setState(() {
              _interruptInput(notify: false);
              _recordDrawingChange();
              _drawings = [...observed]..[index] =
                  _fencePlotTextUpdate(drawing.copyWith(objectName: name));
            });
            _drawingObjectsRevision.value++;
            _refreshDrawingObjects();
            return true;
          }
          if (action == _DrawingObjectAction.select) {
            if (!_canSelectObject(drawing)) return false;
            setState(() {
              _interruptInput(notify: false);
              _drawing = false;
              _selectedDrawing = index;
              _inspection.value = null;
            });
            return true;
          }
          if (action == _DrawingObjectAction.locate) {
            if (!canLocate(drawing)) return false;
            final next = _locateDrawingViewport(drawing);
            if (next == null) return false;
            _retireViewportBookmark();
            setState(() {
              _interruptInput(notify: false);
              _drawing = false;
              _viewport = next;
              _selectedDrawing = index;
              _inspection.value = null;
            });
            return true;
          }
          if (action == _DrawingObjectAction.duplicate &&
              _drawings.length >= _drawingObjectLimit) return false;
          if (action == _DrawingObjectAction.delete) {
            final approved = await showPreviewPanel<bool>(
              context,
              previewLabel(context, 'حذف عنصر الرسم', 'Delete drawing object'),
              Builder(builder: (panel) => Column(children: [
                PreviewRow(
                  title: _drawingObjectLabel(panel, drawing.kind),
                  subtitle: previewLabel(panel, 'يمكنك التراجع بعد الحذف.',
                      'You can undo this deletion.'),
                ),
                PreviewRow(
                  key: const Key('drawing-object-confirm-delete'),
                  title: previewLabel(panel, 'حذف', 'Delete'),
                  onTap: () => Navigator.pop(panel, true),
                ),
                PreviewRow(
                  key: const Key('drawing-object-cancel-delete'),
                  title: previewLabel(panel, 'إلغاء', 'Cancel'),
                  onTap: () => Navigator.pop(panel, false),
                ),
              ])),
            );
            if (approved != true || !fresh() || !_drawingRevealed(drawing) ||
                _drawingEditStart != null || _pending != null) return false;
            index = _drawings.indexOf(drawing);
            if (index < 0) return false;
          }
          setState(() {
            _interruptInput(notify: false);
            _recordDrawingChange();
            final selected = _selectedDrawing;
            if (action == _DrawingObjectAction.duplicate) {
              // Copy the exact coordinates; never invent a timestamp/price or
              // advance Replay to offset the copy. The new row is independent.
              _drawings = [..._drawings, _fencePlotTextUpdate(drawing.copyWith())];
              return;
            }
            if (action == _DrawingObjectAction.positionLock) {
              _drawings = [..._drawings]..[index] =
                  _fencePlotTextUpdate(drawing.copyWith(
                      positionLocked: !drawing.positionLocked));
              return;
            }
            if (action == _DrawingObjectAction.delete) {
              _drawings = [..._drawings]..removeAt(index);
              if (selected != null && selected > index) {
                _selectedDrawing = selected - 1;
              }
            } else {
              _drawings = [..._drawings]..[index] =
                  _fencePlotTextUpdate(drawing.copyWith(hidden: !drawing.hidden));
            }
            if (selected == index) _selectedDrawing = null;
          });
          _drawingObjectsRevision.value++;
          _refreshDrawingObjects();
          return true;
        },
      ),
      fitContent: true,
    );
  }

  // Market-price drawings share the existing chart coordinate transform.
  // Do not expose this row on a replay/derived/unqualified surface.
  bool get _canShowMobileDrawingRail => widget.viewportBookmarkScope != null &&
      widget.drawingShelfScope != null &&
      widget.drawingWitness &&
      widget.witnessStyle?.editDrawings == true;

  Future<void> _readRailPreferences() async {
    if (!_canShowMobileDrawingRail || _railPreferencesReady || _railPreferencesBusy) return;
    final epoch = _railPreferencesEpoch;
    final store = widget.drawingRailStore;
    setState(() => _railPreferencesBusy = true);
    var restored = PineDrawingRailFavorites.defaults;
    try {
      final raw = await store.read();
      if (raw != null) restored = PineDrawingRailFavorites.decode(raw);
    } catch (_) {
      // The default stays usable; do not replace corrupt/failed storage on read.
    }
    if (!mounted || epoch != _railPreferencesEpoch) return;
    setState(() {
      _railFavoriteTools = restored;
      _railPreferencesReady = true;
      _railPreferencesBusy = false;
    });
  }

  Future<void> _editRailFavorites() async {
    if (!_canShowMobileDrawingRail || _railPreferencesBusy || _railEditorOpen) return;
    final epoch = _railPreferencesEpoch;
    final store = widget.drawingRailStore;
    if (!_railPreferencesReady) await _readRailPreferences();
    if (!mounted || epoch != _railPreferencesEpoch || !_appInteractive ||
        !_tickerVisible || !_railPreferencesReady || _railEditorOpen) return;
    _railEditorOpen = true;
    final draft = await showPreviewPanel<List<PineWitnessDrawingKind>>(
      context,
      previewLabel(context, 'مفضلة أدوات الرسم', 'Drawing rail favorites'),
      _RailFavoritesEditor(_railFavoriteTools),
      fitContent: true,
      bodyOwnsScroll: true,
    );
    if (!mounted || epoch != _railPreferencesEpoch) return;
    _railEditorOpen = false;
    if (draft == null || !_appInteractive || !_tickerVisible ||
        listEquals(draft, _railFavoriteTools)) return;
    setState(() => _railPreferencesBusy = true);
    var saved = false;
    try {
      await store.write(PineDrawingRailFavorites.encode(draft));
      saved = true;
    } catch (_) {
      // Keep the loaded list until a complete successful write.
    }
    if (!mounted || epoch != _railPreferencesEpoch) return;
    setState(() {
      _railPreferencesBusy = false;
      if (saved) _railFavoriteTools = draft;
    });
    if (!saved && _appInteractive && _tickerVisible) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
          previewLabel(context, 'تعذّر حفظ مفضلة الرسم', 'Could not save drawing favorites'))));
    }
  }

  void _toggleMobileDrawingRail() {
    if (!_canShowMobileDrawingRail) return;
    _retireViewportBookmark();
    setState(() {
      _interruptInput(notify: false);
      _mobileDrawingRailOpen = !_mobileDrawingRailOpen;
    });
    if (_mobileDrawingRailOpen) _readRailPreferences();
  }

  Widget _mobileDrawingRail() {
    final palette = PreviewPalette.of(context);
    final canPlace = _axisTimes.isNotEmpty && _drawings.length < 64;
    Widget command(String id, String ar, String en, IconData icon,
        VoidCallback? apply, {bool? selected}) {
      return SizedBox(
        height: 44,
        child: PreviewAction(
          key: ValueKey('drawing-rail-$id'),
          label: previewLabel(context, ar, en),
          icon: icon,
          onPressed: apply,
          selected: selected,
          showLabel: false,
        ),
      );
    }

    return DecoratedBox(
      key: const Key('drawing-mobile-rail'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(right: BorderSide(color: palette.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          command('close', 'إغلاق شريط الرسم', 'Close drawing rail',
              Icons.chevron_left, _toggleMobileDrawingRail),
          command('customize', 'تخصيص شريط الرسم', 'Customize drawing rail',
              Icons.tune, _railPreferencesBusy ? null : _editRailFavorites),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              primary: false,
              children: [
                command('cursor', 'المؤشر', 'Cursor', Icons.near_me_outlined,
                    () {
                  if (_drawing) setState(() => _armDrawing(_drawingKind));
                }, selected: !_drawing),
                for (final tool in _railFavoriteTools.map((kind) => _railToolByKind[kind]!))
                  command(tool.kind.name, tool.ar, tool.en, tool.icon,
                      canPlace ? () => setState(() => _armDrawing(tool.kind)) : null,
                      selected: _drawing && _drawingKind == tool.kind),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseDrawing({
    required bool includeTrend,
    required bool allowMobileRail,
  }) async {
    if (_freehandContacts.isNotEmpty) setState(() => _resetFreehand());
    final series = widget.seriesIdentity;
    final drawingScope = widget.drawingShelfScope;
    final times = _axisTimes;
    final hasValidVolume = widget.anchoredVwapWitness && widget.candles.any((bar) =>
        bar.sourceVolume != null && bar.sourceVolume!.isFinite && bar.sourceVolume! >= 0);
    final hasPositiveVolume = hasValidVolume && widget.candles.any((bar) =>
        bar.sourceVolume != null && bar.sourceVolume!.isFinite && bar.sourceVolume! > 0);
    final choice = await showPreviewPanel<Object>(
      context,
      previewLabel(context, 'أدوات الرسم', 'Drawing tools'),
      Builder(
        builder: (panel) => Column(children: [
          if (widget.revealedMarketCandles.isNotEmpty && _previewGestureGeometry != null)
            PreviewRow(
              key: const Key('preview34-inspect-visible-candles'),
              title: previewLabel(panel, 'فحص الشموع الظاهرة', 'Inspect visible candles'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.inspectCandles),
            ),
          if (!_drawing && widget.revealedMarketCandles.isNotEmpty &&
              _previewGestureGeometry != null)
            PreviewRow(
              key: const Key('preview34-locate-loaded-candle'),
              title: previewLabel(panel, 'تحديد شمعة محمّلة بالوقت', 'Locate loaded candle by UTC'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.locateCandle),
            ),
          if (_canShowMobileDrawingRail && allowMobileRail)
            PreviewRow(
              key: const Key('drawing-toggle-mobile-rail'),
              title: _mobileDrawingRailOpen
                  ? previewLabel(panel, 'إخفاء شريط الرسم', 'Hide drawing rail')
                  : previewLabel(panel, 'إظهار شريط الرسم', 'Show drawing rail'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.rail),
            ),
          if (_canShowMobileDrawingRail && allowMobileRail)
            PreviewRow(
              key: const Key('drawing-customize-mobile-rail'),
              title: previewLabel(panel, 'تخصيص شريط الرسم', 'Customize drawing rail'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.railSettings),
            ),
          if (_drawing)
            PreviewRow(
              title: previewLabel(panel, 'إلغاء وضع الرسم', 'Cancel drawing placement'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.cancel),
            ),
          if (_drawings.any(_drawingRevealed) && _pending == null &&
              widget.witnessStyle?.reserveCompactLegend == true)
            PreviewRow(
              key: const Key('drawing-open-objects'),
              title: previewLabel(panel, 'عناصر الرسم', 'Drawing objects'),
              subtitle: previewLabel(panel, 'تحديد أو إخفاء رسم بعينه',
                  'Select or hide individual drawings'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.objects),
            ),
          if (_drawings.isNotEmpty)
            PreviewRow(
              title: _drawingsHidden
                  ? previewLabel(panel, 'إظهار الرسومات', 'Show drawings')
                  : previewLabel(panel, 'إخفاء الرسومات', 'Hide drawings'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.visibility),
            ),
          if (_drawings.isNotEmpty)
            PreviewRow(
              title: previewLabel(panel, 'مسح كل الرسومات', 'Clear all drawings'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.clear),
            ),
          if (widget.drawingShelfScope != null && _axisTimes.isNotEmpty &&
              _pending == null && _drawingEditStart == null) ...[
            if (_drawings.isNotEmpty)
              PreviewRow(
                title: previewLabel(panel, 'حفظ الرسومات محليًا', 'Save drawings locally'),
                onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.save),
              ),
            PreviewRow(
              title: previewLabel(panel, 'استعادة الرسومات المحلية', 'Restore local drawings'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.restore),
            ),
          ],
          if (_drawings.length < 64 && widget.witnessStyle?.reserveCompactLegend == true)
            PreviewRow(
              key: const Key('drawing-anchored-vwap'),
              title: previewLabel(panel, 'متوسط مرجّح بالحجم من نقطة',
                  'Anchored VWAP'),
              subtitle: !widget.anchoredVwapWitness
                  ? previewLabel(panel, 'يلزم حجم تداول موثّق',
                      'Verified traded volume required')
                  : !hasValidVolume
                  ? previewLabel(panel, 'حجم التداول غير متاح', 'Traded volume unavailable')
                  : !hasPositiveVolume
                  ? previewLabel(panel, 'لا يوجد حجم تداول موجب', 'No positive traded volume')
                  : previewLabel(panel, 'حجم Binance Spot الأصلي',
                      'Original Binance Spot traded volume'),
              onTap: hasPositiveVolume
                  ? () => Navigator.pop(panel, PineWitnessDrawingKind.anchoredVwap)
                  : null,
            ),
          if (_drawings.length < 64)
          for (final (kind, ar, en) in [
            if (includeTrend)
              (PineWitnessDrawingKind.trend, 'خط الاتجاه', 'Trend line'),
            (PineWitnessDrawingKind.horizontal, 'خط أفقي', 'Horizontal line'),
            (PineWitnessDrawingKind.vertical, 'خط عمودي', 'Vertical line'),
            (PineWitnessDrawingKind.horizontalRay, 'شعاع أفقي', 'Horizontal ray'),
            (PineWitnessDrawingKind.ray, 'شعاع', 'Ray'),
            (PineWitnessDrawingKind.arrow, 'سهم', 'Arrow'),
            (PineWitnessDrawingKind.trendAngle, 'زاوية الاتجاه', 'Trend angle'),
            (PineWitnessDrawingKind.extendedLine, 'خط ممتد', 'Extended line'),
            (PineWitnessDrawingKind.crossLine, 'خط متقاطع', 'Cross line'),
            (PineWitnessDrawingKind.rectangle, 'مستطيل', 'Rectangle'),
            (PineWitnessDrawingKind.rotatedRectangle, 'مستطيل مائل', 'Rotated rectangle'),
            (PineWitnessDrawingKind.circle, 'دائرة', 'Circle'),
            (PineWitnessDrawingKind.path, 'مسار بأسهم', 'Path'),
            (PineWitnessDrawingKind.elliottImpulse, 'موجة إليوت الدافعة', 'Elliott impulse wave'),
            (PineWitnessDrawingKind.elliottCorrection, 'موجة إليوت التصحيحية', 'Elliott correction wave'),
            (PineWitnessDrawingKind.elliottTriangle, 'مثلث موجات إليوت', 'Elliott triangle wave'),
            (PineWitnessDrawingKind.elliottDoubleCombo, 'تركيب إليوت المزدوج', 'Elliott double combo'),
            (PineWitnessDrawingKind.elliottTripleCombo, 'تركيب إليوت الثلاثي', 'Elliott triple combo'),
            (PineWitnessDrawingKind.brush, 'فرشاة حرة', 'Brush'),
            (PineWitnessDrawingKind.highlighter, 'قلم تظليل', 'Highlighter'),
            (PineWitnessDrawingKind.curve, 'منحنى', 'Curve'),
            (PineWitnessDrawingKind.doubleCurve, 'منحنى مزدوج', 'Double curve'),
            (PineWitnessDrawingKind.polyline, 'خط متعدد النقاط', 'Polyline'),
            (PineWitnessDrawingKind.chartText, 'نص على الشارت', 'Chart text'),
            (PineWitnessDrawingKind.anchoredText, 'نص ثابت على الشاشة', 'Anchored text'),
            (PineWitnessDrawingKind.signpost, 'لافتة عمودية', 'Signpost'),
            (PineWitnessDrawingKind.priceNote, 'ملاحظة سعرية', 'Price note'),
            (PineWitnessDrawingKind.callout, 'شرح بإشارة', 'Callout'),
            (PineWitnessDrawingKind.priceLabel, 'ملصق السعر', 'Price label'),
            (PineWitnessDrawingKind.pin, 'دبوس ملاحظة', 'Pin'),
            (PineWitnessDrawingKind.ellipse, 'شكل بيضاوي', 'Ellipse'),
            (PineWitnessDrawingKind.triangle, 'مثلث', 'Triangle'),
            (
              PineWitnessDrawingKind.fibonacci,
              'تصحيح فيبوناتشي',
              'Fibonacci retracement'
            ),
            (PineWitnessDrawingKind.abcd, 'نموذج ABCD', 'ABCD pattern'),
            (PineWitnessDrawingKind.xabcd, 'نموذج XABCD', 'XABCD pattern'),
            (PineWitnessDrawingKind.cypher, 'نموذج سايفر', 'Cypher pattern'),
            (PineWitnessDrawingKind.gannBox, 'صندوق غان', 'Gann box'),
            (PineWitnessDrawingKind.gannFan, 'مروحة غان', 'Gann fan'),
            (PineWitnessDrawingKind.fibTimeZone, 'مناطق فيبوناتشي الزمنية', 'Fib time zone'),
            (PineWitnessDrawingKind.trendFibTime, 'فيبوناتشي زمني للاتجاه', 'Trend-based Fib time'),
            (PineWitnessDrawingKind.fibExtension, 'امتداد فيبوناتشي',
              'Trend-based Fib extension'),
            (
              PineWitnessDrawingKind.measure,
              'قياس السعر والوقت',
              'Measure price and time'
            ),
            (PineWitnessDrawingKind.longPosition, 'رسم مركز شراء', 'Long position drawing'),
            (PineWitnessDrawingKind.shortPosition, 'رسم مركز بيع', 'Short position drawing'),
            (PineWitnessDrawingKind.positionScenario, 'سيناريو سعري يدوي', 'Position scenario'),
            (PineWitnessDrawingKind.fibSpeedFan, 'مروحة مقاومة فيبوناتشي', 'Fib speed resistance fan'),
            (PineWitnessDrawingKind.fibSpeedArcs, 'أقواس مقاومة فيبوناتشي', 'Fib speed resistance arcs'),
            (PineWitnessDrawingKind.priceRange, 'نطاق السعر', 'Price range'),
            (PineWitnessDrawingKind.timeRange, 'نطاق الوقت', 'Time range'),
            (
              PineWitnessDrawingKind.channel,
              'قناة متوازية',
              'Parallel channel'
            ),
            (PineWitnessDrawingKind.disjointChannel, 'قناة متوازية مزاحة', 'Disjoint channel'),
            (PineWitnessDrawingKind.flatChannel, 'قناة بحدّ أفقي', 'Flat top/bottom'),
            (PineWitnessDrawingKind.priceChannel, 'قناة سعرية متوازية',
              'Price parallel channel'),
            if (widget.regressionWitness)
              (PineWitnessDrawingKind.regression, 'اتجاه الانحدار', 'Regression trend'),
          ])
            PreviewRow(
              title: previewLabel(panel, ar, en),
              trailing: _menuCheck(panel, _drawing && _drawingKind == kind),
              onTap: () => Navigator.pop(panel, kind),
            ),
        ]),
      ),
    );
    if (!mounted ||
        choice == null ||
        widget.seriesIdentity != series ||
        !widget.drawingWitness ||
        widget.witnessStyle?.editDrawings != true) return;
    if (choice == _PreviewDrawingCommand.locateCandle) {
      await _openLoadedCandleLocator();
      return;
    }
    if (choice == _PreviewDrawingCommand.inspectCandles) {
      await _openVisibleCandleInspector();
      return;
    }
    if (choice == _PreviewDrawingCommand.railSettings) {
      if (widget.drawingShelfScope == drawingScope) await _editRailFavorites();
      return;
    }
    if (choice == _PreviewDrawingCommand.rail) {
      if (widget.drawingShelfScope == drawingScope) _toggleMobileDrawingRail();
      return;
    }
    if (choice == _PreviewDrawingCommand.objects) {
      await _manageDrawingObjects();
      return;
    }
    if (choice == _PreviewDrawingCommand.save ||
        choice == _PreviewDrawingCommand.restore) {
      if (widget.drawingShelfScope != drawingScope) return;
      await _drawingShelf(save: choice == _PreviewDrawingCommand.save);
      return;
    }
    if (choice == _PreviewDrawingCommand.clear) {
      await _confirmClearDrawings();
      return;
    }
    if (choice == _PreviewDrawingCommand.visibility && _drawings.isNotEmpty) {
      setState(() {
        _endGesture();
        _drawingsHidden = !_drawingsHidden;
        _selectedDrawing = null;
        _drawing = false;
        _pending = _pendingSecond = null;
        _patternDraft.clear();
      });
      return;
    }
    if (choice == _PreviewDrawingCommand.cancel) {
      // A same-series live close does not prevent discarding pending anchors.
      if (_drawing) setState(() => _armDrawing(_drawingKind));
      return;
    }
    if (choice is PineWitnessDrawingKind &&
        identical(_axisTimes, times) &&
        _drawings.length < 64) {
      setState(() => _armDrawing(choice));
    }
  }

  Future<void> _confirmClearDrawings() async {
    final series = widget.seriesIdentity;
    final observed = _drawings;
    if (observed.isEmpty || _drawingEditStart != null) return;
    final confirmed = await showPreviewPanel<bool>(
      context,
      previewLabel(context, 'مسح كل الرسومات', 'Clear all drawings'),
      Builder(builder: (panel) => Column(children: [
        PreviewRow(
          title: previewLabel(panel, 'مسح ${observed.length} رسم',
              'Clear ${observed.length} drawings'),
          onTap: () => Navigator.pop(panel, true),
        ),
        PreviewRow(
          title: previewLabel(panel, 'إلغاء', 'Cancel'),
          onTap: () => Navigator.pop(panel, false),
        ),
      ])),
    );
    if (!mounted || confirmed != true || widget.seriesIdentity != series ||
        !widget.drawingWitness || widget.witnessStyle?.editDrawings != true ||
        _drawingEditStart != null || !identical(_drawings, observed)) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = const [];
      _selectedDrawing = null;
      _drawing = false;
      _pending = _pendingSecond = null;
      _patternDraft.clear();
    });
  }

  void _deleteDrawing(PineWitnessTrend observed) {
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    setState(() {
      _selectedDrawing = null;
      _editingHandle = null;
      _recordDrawingChange();
      _drawings = [..._drawings]..removeAt(index);
    });
  }

  Future<void> _chooseSelectedDrawing(PineWitnessTrend observed) async {
    final series = widget.seriesIdentity;
    final action = await showPreviewPanel<_PreviewDrawingCommand>(
      context,
      previewLabel(context, 'الرسم المحدد', 'Selected drawing'),
      Builder(
        builder: (panel) => Column(
          children: [
            PreviewRow(
              title: previewLabel(panel, 'تنسيق الرسم', 'Drawing style'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.style),
            ),
            PreviewRow(
              title: previewLabel(panel, 'حذف الرسم المحدد', 'Delete selected drawing'),
              onTap: () => Navigator.pop(panel, _PreviewDrawingCommand.delete),
            ),
          ],
        ),
      ),
    );
    final index = _selectedDrawing;
    if (!mounted ||
        widget.seriesIdentity != series ||
        index == null ||
        index >= _drawings.length ||
        !identical(_drawings[index], observed)) return;
    if (action == _PreviewDrawingCommand.style) {
      await _chooseDrawingStyle(observed);
    } else if (action == _PreviewDrawingCommand.delete) {
      _deleteDrawing(observed);
    }
  }

  double? _relativeBase(double width) {
    final raw = widget.revealedMarketCandles;
    if (raw.isEmpty || raw.length != widget.candles.length ||
        _axisTimes.length != raw.length) return null;
    final (start, end) = _viewport.visibleIndices(
        plotWidth: width, candleCount: raw.length, overdraw: 0);
    if (start >= end || start < 0 || start >= raw.length) return null;
    final first = raw[start];
    final price = first.candle.close;
    if (!first.confirmed || first.openUtcMs != _axisTimes[start] ||
        !price.isFinite || price <= 0) return null;
    return price;
  }

  ChartPriceScale _withDisplayedReference(ChartPriceScale raw, double width) {
    if (raw.usesLogarithmic || _referenceMode == ChartPriceReferenceMode.price) {
      return raw;
    }
    final base = _relativeBase(width);
    final key = (raw: raw, mode: _referenceMode, base: base);
    if (_relativeKey == key) return _relativeFrame!;
    _relativeKey = key;
    return _relativeFrame = ChartPriceScale(raw.minimum, raw.maximum, raw.height,
        inverted: raw.inverted, referenceMode: _referenceMode,
        referencePrice: base);
  }

  Future<void> _choosePriceScale() async {
    _retireViewportBookmark();
    final series = widget.seriesIdentity;
    final plot = _previewGestureGeometry;
    final base = plot == null ? null : _relativeBase(plot.width);
    final reference = base == null ? ChartPriceReferenceMode.price : _referenceMode;
    final scaleMode = (_logarithmic, _inverted);
    final automatic = _manualPrice == null;
    final action = await showPreviewPanel<_PreviewScaleAction>(
      context,
      previewLabel(context, 'مقياس السعر', 'Price scale'),
      Builder(
        builder: (panel) => Column(children: [
          for (final (choice, ar, en, checked) in [
            (
              _PreviewScaleAction.auto,
              'ملاءمة السعر للعرض',
              'Fit price to view',
              automatic
            ),
            (_PreviewScaleAction.regular, 'عادي', 'Regular',
                !scaleMode.$1 && reference == ChartPriceReferenceMode.price),
            if (base != null) ...[
              (_PreviewScaleAction.percent, 'النسبة المئوية', 'Percent',
                  reference == ChartPriceReferenceMode.percent),
              (_PreviewScaleAction.indexed100, 'مؤشر أساسه ١٠٠', 'Indexed to 100',
                  reference == ChartPriceReferenceMode.indexed100),
            ],
            (_PreviewScaleAction.log, 'لوغاريتمي', 'Logarithmic', scaleMode.$1),
            (
              _PreviewScaleAction.invert,
              'عكس مقياس السعر',
              'Invert price scale',
              scaleMode.$2
            ),
          ])
            PreviewRow(
              key: ValueKey('pine-price-scale-${choice.name}'),
              title: previewLabel(panel, ar, en),
              subtitle: choice == _PreviewScaleAction.percent ||
                      choice == _PreviewScaleAction.indexed100
                  ? previewLabel(panel, 'إغلاق أول شمعة ظاهرة ومؤكدة',
                      'Close of the first visible, confirmed candle')
                  : null,
              trailing: _menuCheck(panel, checked),
              onTap: () => Navigator.pop(panel, choice),
            ),
        ]),
      ),
    );
    if (!mounted ||
        action == null ||
        widget.seriesIdentity != series ||
        widget.witnessStyle?.reserveCompactLegend != true) return;
    _retireViewportBookmark();
    setState(() {
      switch (action) {
        case _PreviewScaleAction.auto:
          break;
        case _PreviewScaleAction.regular:
          _logarithmic = false;
          _referenceMode = ChartPriceReferenceMode.price;
        case _PreviewScaleAction.log:
          _logarithmic = true;
          _referenceMode = ChartPriceReferenceMode.price;
        case _PreviewScaleAction.percent:
          _logarithmic = false;
          _referenceMode = ChartPriceReferenceMode.percent;
        case _PreviewScaleAction.indexed100:
          _logarithmic = false;
          _referenceMode = ChartPriceReferenceMode.indexed100;
        case _PreviewScaleAction.invert:
          _inverted = !_inverted;
      }
      _manualPrice = null;
      _inspection.value = null;
      _stopFling();
      _endGesture();
    });
  }

  bool _canRemoveChainPoint(PineWitnessTrend drawing) =>
      drawing.kind.isChain && !drawing.positionLocked &&
      Iterable<int>.generate(drawing.extraPathAnchors.length + 2)
          .any((i) => PinePolylineGeometry.withoutInteriorPoint(drawing, i) != null);

  Future<void> _chooseChainPointRemoval(PineWitnessTrend observed) async {
    bool active() => mounted && _tickerVisible && _appInteractive &&
        widget.drawingWitness && widget.witnessStyle?.editDrawings == true &&
        _drawingEditStart == null && _pending == null && _drawingRevealed(observed);
    if (!active() || !_canRemoveChainPoint(observed)) return;
    final scope = _drawingObjectScopes;
    final reveal = _visibleInspectorEpoch;
    final revision = ++_coordinateEditEpoch;
    final source = _axisTimes;
    final entries = PinePolylineGeometry.anchors(observed);
    int? selected;
    final choice = await showPreviewPanel<int>(
      context, previewLabel(context, 'إزالة نقطة داخلية', 'Remove an interior point'),
      StatefulBuilder(builder: (panel, refresh) => Column(children: [
        for (var i = 1; i < entries.length - 1; i++)
          Semantics(
            selected: selected == i,
            child: PreviewRow(
              key: ValueKey('drawing-remove-chain-choice-$i'),
              title: previewLabel(panel, 'النقطة ' + (i + 1).toString(),
                  'Point ' + (i + 1).toString()),
              subtitle: PineDrawingMarketCoordinates.utcLabel(entries[i].openUtcMs)
                  + ' UTC · ' + entries[i].price.toString(),
              trailing: selected == i
                  ? const Padding(padding: EdgeInsetsDirectional.only(end: 10),
                      child: Icon(Icons.check, size: 18))
                  : null,
              onTap: PinePolylineGeometry.withoutInteriorPoint(observed, i) == null
                  ? null : () => refresh(() => selected = i),
            ),
          ),
        PreviewAction(
          key: const Key('drawing-remove-chain-apply'),
          label: previewLabel(panel, 'إزالة النقطة المحددة', 'Remove selected point'),
          showLabel: true,
          onPressed: selected == null ? null : () => Navigator.pop(panel, selected),
        ),
      ])),
      fitContent: true,
      waitForDismissal: true,
    );
    if (choice == null || !active() || scope != _drawingObjectScopes ||
        reveal != _visibleInspectorEpoch || revision != _coordinateEditEpoch ||
        !identical(source, _axisTimes) || ModalRoute.of(context)?.isCurrent != true) return;
    final index = _selectedDrawing;
    if (index == null || index >= _drawings.length ||
        !identical(_drawings[index], observed) || observed.positionLocked) return;
    final updated = PinePolylineGeometry.withoutInteriorPoint(observed, choice);
    final layout = _drawingLayout;
    if (updated == null || layout == null || PineWitnessDrawingProjection.project(
        updated, _axisTimes, _viewport, layout._scale, layout._size) == null) return;
    setState(() {
      _endGesture();
      _recordDrawingChange();
      _drawings = [..._drawings]..[index] = updated;
    });
    _drawingObjectsRevision.value++;
    _refreshDrawingObjects();
  }

  Future<void> _chooseDrawingStyle(PineWitnessTrend observed) async {
    final scope = _drawingObjectScopes;
    final reveal = _visibleInspectorEpoch;
    final source = _axisTimes;
    final option = await showPreviewPanel<int>(
      context,
      previewLabel(context, 'تنسيق الرسم', 'Drawing style'),
      Builder(
        builder: (panel) => Column(children: [
          PreviewRow(
            title: observed.positionLocked
                ? previewLabel(panel, 'إلغاء قفل موضع الرسم', 'Unlock drawing position')
                : previewLabel(panel, 'قفل موضع الرسم', 'Lock drawing position'),
            onTap: () => Navigator.pop(panel, _togglePositionLock),
          ),
          if (observed.kind.isChain)
            PreviewRow(
              key: const Key('drawing-remove-chain-point'),
              title: previewLabel(panel, 'إزالة نقطة داخلية', 'Remove an interior point'),
              subtitle: observed.positionLocked
                  ? previewLabel(panel, 'ألغِ القفل لتغيير النقاط', 'Unlock to change points')
                  : previewLabel(panel, 'تبقى نقطتا الطرف كما هما', 'Keeps both endpoints'),
              onTap: !_canRemoveChainPoint(observed) ? null
                  : () => Navigator.pop(panel, _removeInteriorPoint),
            ),
          if (observed.kind.isChain)
            PreviewRow(
              key: const Key('drawing-reverse-chain'),
              title: previewLabel(panel, 'عكس ترتيب النقاط', 'Reverse point order'),
              subtitle: previewLabel(panel, 'يتبع السهم اتجاه المسار الجديد',
                  'Endpoint arrows follow the new direction'),
              onTap: PinePolylineGeometry.reversed(observed) == null ? null
                  : () => Navigator.pop(panel, _reverseChain),
            ),
          if (observed.kind.hasExactMarketCoordinates || observed.kind.isWave || observed.kind.isHarmonic)
            PreviewRow(
              key: const Key('drawing-exact-coordinates'),
              title: previewLabel(panel, 'وقت الشمعة والسعر الأصلي', 'Candle time and raw price'),
              subtitle: observed.positionLocked
                  ? previewLabel(panel, 'ألغِ القفل لتغيير الموضع', 'Unlock to change coordinates')
                  : observed.kind.isChain
                      ? previewLabel(panel, 'تعديل نقاط المسار بدقة', 'Edit path points exactly')
                  : observed.kind.isWave
                      ? previewLabel(panel, 'تعديل جميع نقاط الموجة', 'Edit every wave pivot')
                      : observed.kind.isHarmonic
                          ? previewLabel(panel, 'تعديل جميع نقاط النموذج', 'Edit every pattern pivot')
                      : observed.kind.hasExactSinglePoint
                          ? previewLabel(panel, 'تعديل نقطة الرسم بدقة', 'Edit the anchor exactly')
                      : observed.kind.hasExactFourthPoint
                          ? previewLabel(panel, 'تعديل النقاط الأربع بدقة', 'Edit all four points exactly')
                      : observed.kind.hasExactThirdPoint
                          ? previewLabel(panel, 'تعديل النقاط الثلاث بدقة', 'Edit all three points exactly')
                          : previewLabel(panel, 'تعديل نقطتي الرسم بدقة', 'Edit both points exactly'),
              onTap: observed.positionLocked
                  ? null : () => Navigator.pop(panel, _editExactCoordinates),
            ),
          if (observed.kind == PineWitnessDrawingKind.trendAngle)
            PreviewRow(
              key: const Key('drawing-exact-angle'),
              title: previewLabel(panel, 'ضبط زاوية العرض', 'Set view angle'),
              subtitle: observed.positionLocked
                  ? previewLabel(panel, 'ألغِ القفل لتغيير الموضع', 'Unlock to edit the angle')
                  : observed.first.openUtcMs == observed.last.openUtcMs
                      ? previewLabel(panel, 'اختر شمعتين مختلفتين لضبط الزاوية', 'Use two different candles to set an angle')
                      : previewLabel(panel, 'احتفظ بنقطتي الوقت وعدّل الميل', 'Keep candle times and edit slope'),
              onTap: observed.positionLocked ||
                      observed.first.openUtcMs == observed.last.openUtcMs
                  ? null : () => Navigator.pop(panel, _editAngle),
            ),
          if (observed.kind.isFibResistance)
            PreviewRow(
              key: const Key('drawing-fib-resistance-settings'),
              title: previewLabel(panel, 'مستويات مقاومة فيبوناتشي', 'Fib resistance levels'),
              onTap: () => Navigator.pop(panel, _editResistance),
            ),
          if (observed.kind == PineWitnessDrawingKind.positionScenario)
            PreviewRow(
              key: const Key('drawing-scenario-target'),
              title: previewLabel(panel, 'سعر الهدف ومدته', 'Target price and horizon'),
              subtitle: previewLabel(panel, 'رسم يدوي، بلا أوامر', 'Manual drawing, no orders'),
              onTap: observed.positionLocked
                  ? null : () => Navigator.pop(panel, _editScenarioTarget),
            ),
          if (observed.kind.isPosition)
            PreviewRow(
              key: const Key('drawing-position-prices'),
              title: previewLabel(panel, 'أسعار الدخول والوقف والهدف',
                  'Entry, stop and target prices'),
              subtitle: observed.positionLocked
                  ? previewLabel(panel, 'ألغِ القفل لتعديل الأسعار', 'Unlock to edit prices')
                  : previewLabel(panel, 'رسم فقط، بلا أوامر', 'Drawing only, no orders'),
              onTap: observed.positionLocked
                  ? null : () => Navigator.pop(panel, _editPositionPrices),
            ),
          if (observed.kind.isPriceAnnotation)
            PreviewRow(
              key: const Key('annotation-edit-text'),
              title: observed.kind == PineWitnessDrawingKind.priceLabel
                  ? previewLabel(panel, 'سعر النقطة الأصلي', 'Exact anchor price')
                  : previewLabel(panel, 'تعديل نص الشرح', 'Edit annotation text'),
              onTap: () => Navigator.pop(panel, _editAnnotation),
            ),
          PreviewRow(
            key: const Key('drawing-open-appearance'),
            title: observed.kind == PineWitnessDrawingKind.priceLabel
                ? previewLabel(panel, 'المظهر', 'Appearance')
                : previewLabel(panel, 'المظهر والملاحظة', 'Appearance and note'),
            subtitle: previewLabel(panel, 'السماكة واللون والنمط والتعبئة',
                'Width, color, line pattern and fill'),
            onTap: () => Navigator.pop(panel, _editAppearance),
          ),
          for (final (value, ar, en, checked, enabled) in [
            if (observed.kind.isFib) ...[
              (
                60,
                'تعديل المستويات والأسماء',
                'Edit levels and labels',
                false,
                true
              ),
              for (final (i, ratio) in observed.levels.ratios.indexed)
                (
                  i + 3,
                  'المستوى ${(ratio * 100).toStringAsFixed(1)}%',
                  '${(ratio * 100).toStringAsFixed(1)}% level',
                  observed.hasLevel(i),
                  observed.levelMask != (1 << i)
                ),
            ],
          ])
            PreviewRow(
              title: previewLabel(panel, ar, en),
              trailing: _menuCheck(panel, checked),
              onTap: enabled ? () => Navigator.pop(panel, value) : null,
            ),
        ]),
      ),
    );
    if (!mounted ||
        option == null ||
        _selectedDrawing == null ||
        !identical(_drawings[_selectedDrawing!], observed)) return;
    if (option == 60) {
      await _editFib(observed);
    } else if (option == _editAppearance) {
      await _editDrawingAppearance(observed);
    } else if (option == _editAnnotation) {
      await _editAnnotationText(observed);
    } else if (option == _removeInteriorPoint) {
      await _chooseChainPointRemoval(observed);
    } else if (option == _reverseChain) {
      if (!_tickerVisible || !_appInteractive || !widget.drawingWitness ||
          widget.witnessStyle?.editDrawings != true || _drawingEditStart != null ||
          _pending != null || !_drawingRevealed(observed) ||
          scope != _drawingObjectScopes || reveal != _visibleInspectorEpoch ||
          !identical(source, _axisTimes)) return;
      final updated = PinePolylineGeometry.reversed(observed);
      final layout = _drawingLayout;
      if (updated == null || layout == null || PineWitnessDrawingProjection.project(
          updated, _axisTimes, _viewport, layout._scale, layout._size) == null) return;
      final index = _selectedDrawing!;
      setState(() {
        _endGesture();
        _recordDrawingChange();
        _drawings = [..._drawings]..[index] = updated;
      });
      _drawingObjectsRevision.value++;
      _refreshDrawingObjects();
    } else if (option == _editExactCoordinates) {
      await _editDrawingCoordinates(observed);
    } else if (option == _editAngle) {
      await _editTrendAngle(observed);
    } else if (option == _editResistance) {
      await _editFibResistance(observed);
    } else if (option == _editScenarioTarget) {
      await _editPositionScenario(observed);
    } else if (option == _editPositionPrices) {
      await _editPosition(observed);
    } else {
      _applyDrawingStyle(observed, option);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pane = _buildWithTools(context);
    final header = widget.inspectionHeader;
    if (header == null) return pane;
    return Column(children: [
      ValueListenableBuilder(
        valueListenable: _inspection,
        builder: (context, inspection, _) {
          final index = inspection?.index;
          return header(context,
              index != null && index >= 0 && index < widget.candles.length
                  ? index
                  : null);
        },
      ),
      Expanded(child: pane),
    ]);
  }

  Widget _buildWithTools(BuildContext context) {
    final pane = _buildPane(context);
    if (!widget.drawingWitness) return pane;
    final selected = _selectedDrawing;
    final selectedTool = selected == null ? null : _drawings[selected];
    final ownedToolbar = widget.witnessStyle?.reserveCompactLegend == true;
    Widget tool(String ar, String en, IconData icon,
        {required VoidCallback? onPressed, bool? selected}) {
      if (ownedToolbar) {
        return PreviewAction(
          label: previewLabel(context, ar, en),
          icon: icon,
          selected: selected,
          onPressed: onPressed,
        );
      }
      return IconButton(
        tooltip: en,
        icon: Icon(icon),
        isSelected: selected,
        onPressed: onPressed,
      );
    }

    final editable = widget.witnessStyle?.editDrawings == true;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Seven 44dp targets fit 320dp after moving the redundant trend
        // shortcut into Drawing tools. At 280dp combine contextual actions.
        // No hit target is shrunk, nor does selection add a second toolbar.
        final foldTrend = ownedToolbar && editable && constraints.maxWidth < 352;
        final foldSelection = foldTrend && constraints.maxWidth < 308;
        return Column(
          children: [
            SizedBox(
              height: 44,
              child: SingleChildScrollView(
                key: ownedToolbar ? const Key('preview-drawing-toolbar') : null,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (!foldTrend)
                      tool(
                        'خط الاتجاه', 'Trend line', Icons.show_chart,
                        selected: _drawing &&
                            _drawingKind == PineWitnessDrawingKind.trend,
                        onPressed: _axisTimes.isEmpty || _drawings.length >= 64
                            ? null
                            : () => setState(
                                  () => _armDrawing(PineWitnessDrawingKind.trend),
                                ),
                      ),
                    if (ownedToolbar && editable)
                      PreviewAction(
                        label: previewLabel(context, 'أدوات الرسم', 'Drawing tools'),
                        selected: _drawing,
                        icon: switch (_drawing ? _drawingKind : null) {
                          PineWitnessDrawingKind.horizontal =>
                            Icons.horizontal_rule,
                          PineWitnessDrawingKind.vertical =>
                            Icons.vertical_align_center,
                          PineWitnessDrawingKind.ray => Icons.north_east,
                          PineWitnessDrawingKind.arrow => Icons.arrow_forward,
                          PineWitnessDrawingKind.trendAngle => Icons.architecture,
                          PineWitnessDrawingKind.extendedLine => Icons.open_in_full,
                          PineWitnessDrawingKind.crossLine => Icons.add,
                          PineWitnessDrawingKind.horizontalRay =>
                            Icons.arrow_right_alt,
                          PineWitnessDrawingKind.fibSpeedFan || PineWitnessDrawingKind.fibSpeedArcs => Icons.architecture,
                          PineWitnessDrawingKind.positionScenario => Icons.flag_outlined,
                          PineWitnessDrawingKind.elliottImpulse || PineWitnessDrawingKind.elliottCorrection ||
                          PineWitnessDrawingKind.elliottTriangle ||
                          PineWitnessDrawingKind.elliottDoubleCombo ||
                          PineWitnessDrawingKind.elliottTripleCombo => Icons.multiline_chart,
                          PineWitnessDrawingKind.brush => Icons.brush_outlined,
                          PineWitnessDrawingKind.highlighter => Icons.highlight_outlined,
                          PineWitnessDrawingKind.anchoredText => Icons.pin_drop_outlined,
                          PineWitnessDrawingKind.chartText => Icons.text_fields,
                          PineWitnessDrawingKind.signpost => Icons.signpost_outlined,
                          PineWitnessDrawingKind.priceNote || PineWitnessDrawingKind.callout => Icons.comment_outlined,
                          PineWitnessDrawingKind.priceLabel => Icons.label_outline,
                          PineWitnessDrawingKind.pin => Icons.push_pin_outlined,
                          PineWitnessDrawingKind.circle || PineWitnessDrawingKind.ellipse => Icons.circle_outlined,
                          PineWitnessDrawingKind.triangle => Icons.change_history,
                          PineWitnessDrawingKind.path || PineWitnessDrawingKind.polyline ||
                          PineWitnessDrawingKind.curve || PineWitnessDrawingKind.doubleCurve => Icons.timeline,
                          PineWitnessDrawingKind.rectangle =>
                            Icons.crop_landscape,
                          PineWitnessDrawingKind.fibExtension ||
                          PineWitnessDrawingKind.abcd ||
                          PineWitnessDrawingKind.xabcd ||
                          PineWitnessDrawingKind.cypher ||
                          PineWitnessDrawingKind.gannBox ||
                          PineWitnessDrawingKind.gannFan ||
                          PineWitnessDrawingKind.fibTimeZone ||
                          PineWitnessDrawingKind.trendFibTime ||
                          PineWitnessDrawingKind.fibonacci =>
                            Icons.stacked_line_chart,
                          PineWitnessDrawingKind.priceRange => Icons.height,
                          PineWitnessDrawingKind.timeRange => Icons.width_normal,
                          PineWitnessDrawingKind.measure => Icons.square_foot,
                          PineWitnessDrawingKind.channel ||
                          PineWitnessDrawingKind.priceChannel ||
                          PineWitnessDrawingKind.disjointChannel ||
                          PineWitnessDrawingKind.flatChannel ||
                          PineWitnessDrawingKind.longPosition ||
                          PineWitnessDrawingKind.shortPosition ||
                          PineWitnessDrawingKind.regression ||
                          PineWitnessDrawingKind.anchoredVwap => Icons.ssid_chart,
                          _ => Icons.draw_outlined,
                        },
                        onPressed: _axisTimes.isNotEmpty
                            ? () => _chooseDrawing(includeTrend: foldTrend,
                                allowMobileRail: constraints.maxWidth >= 280)
                            : null,
                      ),
                    if (ownedToolbar)
                      PreviewAction(
                        label: previewLabel(context, 'مقياس السعر', 'Price scale'),
                        icon: Icons.straighten,
                        onPressed: _choosePriceScale,
                      ),
                    if (editable && _drawing && _drawingKind.isWaveCombo &&
                        _patternDraft.isNotEmpty)
                      PreviewAction(
                        key: const Key('drawing-wave-draft-coordinates'),
                        label: previewLabel(context, 'تعديل نقاط المسودة',
                            'Edit draft points'),
                        icon: Icons.edit_location_alt_outlined,
                        onPressed: _editCompoundDraftCoordinates,
                      ),
                    tool(
                      'تراجع عن الرسم', 'Undo last drawing', Icons.undo,
                      onPressed: _undoDrawings.isEmpty && _pending == null
                          ? null
                          : () => setState(() => _restoreDrawingState(redo: false)),
                    ),
                    if (editable)
                      tool(
                        'إعادة تغيير الرسم', 'Redo drawing change', Icons.redo,
                        onPressed: !_canRedoDrawing
                            ? null
                            : () => setState(() => _restoreDrawingState(redo: true)),
                      ),
                    if (ownedToolbar && editable && _canMagnetDrawings)
                      PreviewAction(
                        key: const Key('drawing-raw-price-magnet'),
                        label: previewLabel(context, 'مغناطيس أسعار الشمعة الأصلية',
                            'Raw candle price magnet'),
                        icon: Icons.adjust,
                        selected: _drawingMagnet,
                        onPressed: () => setState(() {
                          _drawingMagnet = !_drawingMagnet;
                        }),
                      ),
                    if (ownedToolbar && editable &&
                        (_drawing && _drawingKind == PineWitnessDrawingKind.trend ||
                         selectedTool?.kind == PineWitnessDrawingKind.trend &&
                         selectedTool?.positionLocked == false &&
                         selectedTool?.hidden == false))
                      PreviewAction(
                        key: const ValueKey('drawing-trend-angle-snap'),
                        label: previewLabel(context, 'محاذاة خط الاتجاه ٤٥°',
                            'Trend line 45° alignment'),
                        visibleLabel: '45°',
                        showLabel: true,
                        horizontalPadding: 3,
                        selected: _trendAngleSnap,
                        onPressed: () => setState(() {
                          _trendAngleSnap = !_trendAngleSnap;
                        }),
                      ),
                    if (editable && selectedTool != null)
                      PreviewAction(
                        label: foldSelection
                            ? previewLabel(context, 'الرسم المحدد', 'Selected drawing')
                            : previewLabel(context, 'تنسيق الرسم', 'Drawing style'),
                        icon: Icons.tune,
                        onPressed: () => foldSelection
                            ? _chooseSelectedDrawing(selectedTool)
                            : _chooseDrawingStyle(selectedTool),
                      ),
                    if (editable && !foldSelection)
                      tool(
                        'حذف الرسم المحدد',
                        'Delete selected drawing',
                        Icons.delete_outline,
                        onPressed: selectedTool == null
                            ? null
                            : () => _deleteDrawing(selectedTool),
                      ),
                    if (ownedToolbar && widget.viewportBookmarkScope != null)
                      tool('العرض المحفوظ', 'Saved chart view', Icons.bookmark_border,
                          onPressed: _chooseViewportBookmark),
                    if (ownedToolbar)
                      tool(
                        'إعادة ضبط عرض الشارت', 'Reset chart view', Icons.refresh,
                        onPressed: widget.candles.isEmpty ? null : _resetFromUser,
                      ),
                    // Keep the core selected-drawing actions and Reset at
                    // their original positions. The manager remains reachable
                    // via Drawing tools or the end of this scrollable rail.
                    if (ownedToolbar && editable && _canOpenDrawingObjectsDirectly)
                      PreviewAction(
                        key: const Key('drawing-objects-direct'),
                        label: previewLabel(context, 'إدارة الرسومات', 'Manage drawings'),
                        icon: Icons.folder_open_outlined,
                        onPressed: _openDrawingObjectsDirectly,
                      ),
                  ],
                ),
              ),
            ),
            if (_drawing && _drawingKind.isChain) _chainActions(),
            Expanded(
              child: Row(
                // Keep chart-time progression and prices fixed even in RTL.
                crossAxisAlignment: CrossAxisAlignment.stretch,
                textDirection: TextDirection.ltr,
                children: [
                  if (_mobileDrawingRailOpen && _canShowMobileDrawingRail &&
                      constraints.maxWidth >= 280)
                    SizedBox(
                      width: 46,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: widget.witnessStyle?.timeHeight ??
                              PineViewportGesturePane.timeHeight,
                        ),
                        child: _mobileDrawingRail(),
                      ),
                    ),
                  Expanded(key: const ValueKey('pine-plot-row-pane'), child: pane),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  static final _priceProbeDigit = RegExp(r'[0-9]');
  (TradeCandle, int, String)? _priceProbeKey;
  double _priceProbeWidth = 0;

  double _measurePriceGutter(TradeCandle last, PineViewportWitnessChrome chrome) {
    // Panning changes the visible viewport, not this source candle/font.
    // Avoid allocating a paragraph and laying it out with every touch frame.
    final key = (last, chrome.digits, chrome.axisFontFamily);
    if (_priceProbeKey != key) {
      final formatted = [last.high, last.low, last.close]
          .map((value) => ChartPriceTextFormatter.price(value, chrome.digits))
          .reduce((a, b) => a.length >= b.length ? a : b);
      final probe = chrome.text(
        formatted.replaceAll(_priceProbeDigit, '8'),
        const Color(0xff000000),
        strong: true,
      );
      // The tightest badge starts 1 dp inside the gutter, ends 4 dp
      // before its edge and reserves 4 dp of text padding on both sides.
      _priceProbeWidth = (probe.width + 1 + 4 + 8).ceilToDouble();
      probe.dispose();
      _priceProbeKey = key;
    }
    return _priceProbeWidth;
  }

  Widget _buildPane(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final witness = widget.witnessStyle;
          final baseWidth =
              witness?.priceWidth ?? PineViewportGesturePane.priceWidth;
          final chrome = witness?.chrome;
          // Use an already revealed price to size for this market. Never take
          // the length from future bars in a Replay feed.
          final double priceWidth;
          if (witness?.fitPriceLabels == true &&
              chrome != null &&
              widget.candles.isNotEmpty) {
            priceWidth = math.max(
              baseWidth,
              math.min(math.min(160, box.maxWidth * .37),
                  _measurePriceGutter(widget.candles.last, chrome)),
            );
          } else {
            priceWidth = baseWidth;
          }
          final timeHeight =
              witness?.timeHeight ?? PineViewportGesturePane.timeHeight;
          if (!priceWidth.isFinite ||
              priceWidth < 30 ||
              priceWidth > 160 ||
              !timeHeight.isFinite ||
              timeHeight < 16 ||
              timeHeight > 60) {
            _syncPreviewGestureGeometry(null);
            return const SizedBox.shrink();
          }
          final plotSize = Size(
            box.maxWidth - priceWidth,
            box.maxHeight - timeHeight,
          );
          if (!plotSize.isFinite ||
              plotSize.width < 16 ||
              plotSize.height < 16 ||
              widget.candles.isEmpty) {
            _syncPreviewGestureGeometry(null);
            return const SizedBox.shrink();
          }
          _syncPreviewGestureGeometry(plotSize);
          final count = widget.candles.length;
          if (_pendingViewportBookmark case final saved?) {
            _pendingViewportBookmark = null;
            final resolved = saved.resolve(_viewport, _axisTimes, plotSize.width);
            if (resolved != null) {
              _viewport = resolved;
              if (saved.priceAxis case final axis?) {
                _logarithmic = axis.logarithmic;
                _inverted = axis.inverted;
                _manualPrice = axis.manualScale(plotSize.height);
              }
            }
          }
          if (_retainLeadingHistory) {
            _viewport = _viewport.retainHistoryAfterGeometryChange(
                plotWidth: plotSize.width, candleCount: count);
          }
          final edit = widget.drawingWitness && witness?.editDrawings == true;
          final volumes = chrome?.volumesFor(count);
          final colors = Theme.of(context).colorScheme;
          final volumePainter = volumes == null
              ? null
              : PineWitnessVolumePainter(
                  widget.candles,
                  volumes,
                  _viewport,
                  MediaQuery.devicePixelRatioOf(context),
                );
          final compact =
              chrome != null && witness?.reserveCompactLegend == true;
          final legendBand = compact
              ? PineWitnessLegendPainter.compactBandHeight(
                  plotSize.height,
                  volumes != null,
                )
              : 0.0;
          final insetPercent = legendBand == 0
              ? 8
              : math.max(8, ((legendBand + 4) / plotSize.height * 100).ceil());

          final manual = _manualPrice;
          if (manual != null && manual.height != plotSize.height) {
            // Match the pane height once, not on every overlay-only update.
            _manualPrice = manual.withHeight(plotSize.height);
          }
          final rawScale = _manualPrice ??
              _scaleMemo.valuesFor(
                widget.displayScaleCandles ?? widget.candles,
                _viewport,
                plotSize.width,
                plotSize.height,
                topMarginPercent: insetPercent,
                logarithmic: _logarithmic,
                inverted: _inverted,
              );
          final scale = _withDisplayedReference(rawScale, plotSize.width);
          _previewInspectionScale = scale;
          final legendScale = rawScale.usesRelativeScale
              ? ChartPriceScale(rawScale.minimum, rawScale.maximum, rawScale.height,
                  inverted: rawScale.inverted)
              : rawScale;
          final drawingLayout = _usesPreviewDrawingLayout && !_drawingsHidden
              ? PineWitnessDrawingLayout.build(
                  _drawings, _axisTimes, _viewport, scale, plotSize,
                  previous: _drawingLayout,
                  rawCandles: widget.regressionWitness || widget.anchoredVwapWitness
                      ? widget.candles : null,
                  allowVwap: widget.anchoredVwapWitness,
                  vwapIntervalMs: widget.anchoredVwapIntervalMs,
                )
              : null;
          _drawingLayout = drawingLayout;
          final legendLayer = chrome == null ? null :
            Positioned(
              left: 0,
              top: 0,
              width: plotSize.width,
              height: plotSize.height,
              child: IgnorePointer(
                child: compact
                    ? RepaintBoundary(
                        child: ValueListenableBuilder(
                          valueListenable: _inspection,
                          builder: (_, inspection, __) {
                            var index = count - 1;
                            var inspected = false;
                            if (inspection != null &&
                                inspection.index >= 0 &&
                                inspection.index < count) {
                              final x = _viewport.chartX(
                                  index: inspection.index,
                                  candleCount: count,
                                  plotWidth: plotSize.width);
                              final y = scale.y(inspection.price);
                              if ((Offset.zero & plotSize)
                                  .contains(Offset(x, y))) {
                                index = inspection.index;
                                inspected = true;
                              }
                            }
                            final bar = widget.candles[index];
                            final arabic = Localizations.maybeLocaleOf(context)?.languageCode == 'ar';
                            String price(double value) => legendScale.axisLabel(value, chrome.digits);
                            return CustomPaint(
                              key: const ValueKey('compact-chart-ohlc-legend'),
                              painter: PineWitnessLegendPainter(
                                chrome, bar, legendScale,
                                volumes?[index], colors, compact: true,
                                inspectionDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                                inspectionDescription: pineInspectionDescription(
                                  arabic: arabic,
                                  index: index,
                                  revealedCount: count,
                                  revealedOpenUtcMs: _axisTimes,
                                  inspected: inspected,
                                  open: price(bar.open),
                                  high: price(bar.high),
                                  low: price(bar.low),
                                  close: price(bar.close),
                                ),
                              ),
                            );
                          },
                        ),
                      )
                    : CustomPaint(
                        painter: PineWitnessLegendPainter(
                          chrome, widget.candles.last, legendScale,
                          volumes?.last, colors,
                        ),
                      ),
              ),
            );
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTapDown: (_drawing && !_drawingKind.isChain) || !edit ? null
                : (details) => _pinDoubleTapAt = details.localPosition,
            // A cancel-only callback still registers the double-tap recognizer.
            // Single-point tools must receive their taps without that wait.
            onDoubleTapCancel: (_drawing && !_drawingKind.isChain) || !edit
                ? null
                : () => _pinDoubleTapAt = null,
            onDoubleTap: _drawing && !_drawingKind.isChain
                ? null
                : () {
                    final doubleTapPoint = _pinDoubleTapAt;
                    _pinDoubleTapAt = null;
                    if (!_acceptsInput) return;
                    if (_drawing && _drawingKind.isChain) {
                      if (doubleTapPoint == null ||
                          !(Offset.zero & plotSize).contains(doubleTapPoint)) return;
                      final end = PineWitnessTrend.pick(
                          doubleTapPoint, _axisTimes, _viewport, scale, plotSize);
                      if (end == null) return;
                      setState(() {
                        _appendChain(doubleTapPoint, end, plotSize, scale);
                        _finishChain(closed: false);
                      });
                      return;
                    }
                    final _GestureKind target;
                    if (_retainLeadingHistory) {
                      // The recognizer allows a small distance between taps.
                      // Do not use that tolerance to switch ownership across
                      // the chart, rulers, or corner.
                      final last = _previewCurrentTapTarget;
                      if (last == null || last != _previewPreviousTapTarget) {
                        return;
                      }
                      target = last;
                    } else {
                      target = _GestureKind.plot;
                    }
                    switch (target) {
                      case _GestureKind.gutter:
                        return;
                      case _GestureKind.price:
                      case _GestureKind.time:
                        _resetRuler(target, plotSize, count);
                      case _GestureKind.plot:
                        if (edit && doubleTapPoint != null) {
                          final index = _drawingAt(doubleTapPoint, plotSize, scale);
                          if (index != null && _drawings[index].kind == PineWitnessDrawingKind.pin &&
                              _drawingProjection(_drawings[index], plotSize, scale)
                                  ?.annotation?.hitPin(doubleTapPoint) == true) {
                            final pin = _drawings[index];
                            setState(() => _selectedDrawing = index);
                            _editAnnotationText(pin);
                            return;
                          }
                        }
                        _resetFromUser();
                    }
                  },
            onTapUp: (details) {
              if (!_acceptsInput || _inking) return;
              // In compact mode only plot taps may change drawing selection.
              // Ruler taps have their own controls and should leave it intact.
              if (_retainLeadingHistory &&
                  _targetAt(details.localPosition, plotSize) !=
                      _GestureKind.plot) {
                return;
              }
              if (_drawing) {
                setState(() => _tap(details.localPosition, plotSize, scale));
              } else {
                if (edit) {
                  final next =
                      _drawingAt(details.localPosition, plotSize, scale);
                  if (next != null && _drawings[next].kind == PineWitnessDrawingKind.pin &&
                      _drawingProjection(_drawings[next], plotSize, scale)?.annotation
                          ?.hitPin(details.localPosition) == true) {
                    _togglePin(_drawings[next]);
                    return;
                  }
                  if (next != _selectedDrawing || (next == null && _openPin != null)) {
                    setState(() {
                      _selectedDrawing = next;
                      if (next == null || !identical(_drawings[next], _openPin)) _openPin = null;
                    });
                  }
                  if (next != null) {
                    _inspection.value = null;
                    return;
                  }
                }
                _inspect(details.localPosition, plotSize, scale);
              }
            },
            onLongPressStart:
                (!widget.drawingWitness && !_retainLeadingHistory) || _drawing
                ? null
                : (detail) {
                    if (_retainLeadingHistory) {
                      final origin = _plotDown ?? detail.localPosition;
                      _previewLongPressOwnsPlot = _acceptsInput &&
                          !_multitouch &&
                          (Offset.zero & plotSize).contains(origin);
                      if (!_previewLongPressOwnsPlot) return;
                    }
                    _inspect(detail.localPosition, plotSize, scale);
                  },
            onLongPressMoveUpdate:
                (!widget.drawingWitness && !_retainLeadingHistory) || _drawing
                ? null
                : (detail) {
                    if (!_retainLeadingHistory || _previewLongPressOwnsPlot) {
                      _inspect(detail.localPosition, plotSize, scale,
                          clampHeldContact: _retainLeadingHistory);
                    }
                  },
            onLongPressEnd: _retainLeadingHistory && !_drawing
                ? (_) => _previewLongPressOwnsPlot = false
                : null,
            onScaleStart: (details) {
              if (!_acceptsInput || _inking) return;
              final p = details.localFocalPoint;
              // Use the physical contact, not the post-slop centroid, to
              // retain single-finger ownership of the touched surface.
              final origin = details.pointerCount == 1 ? _plotDown : null;
              final start = origin ?? p;
              _kind = _targetAt(start, plotSize);
              _lastPointer = p;
              _axisAnchor = start;
              _plotGesture = ChartTouchGesture();
              _multitouch |= details.pointerCount > 1;
              if (_kind == _GestureKind.plot &&
                  details.pointerCount == 1 &&
                  origin != null &&
                  p != origin) {
                // The recognizer consumes touch slop before ScaleStart. Use the
                // physical contact to choose an axis, but never replay that slop.
                final direction = p - origin;
                _plotDrag = direction.dy.abs() > direction.dx.abs()
                    ? _PlotDrag.vertical
                    : _PlotDrag.horizontal;
              }
            },
            onScaleUpdate: (details) {
              if (!_acceptsInput || _inking) return;
              final kind = _kind;
              if (kind == null || kind == _GestureKind.gutter) return;
              final p = details.localFocalPoint;
              if (!p.isFinite) {
                _lastPointer = null;
                return;
              }
              final previous = _lastPointer;
              _lastPointer = p;
              if (kind == _GestureKind.plot) {
                final delta = previous == null ? Offset.zero : p - previous;
                final multi = details.pointerCount > 1;
                _multitouch |= multi;
                if (multi) {
                  if (_drawingEditStart != null) {
                    setState(() => _finishDrawingEdit(commit: false));
                  }
                  _editingHandle = null;
                  _translationStart = null;
                }
                if (_translationStart != null) {
                  _translateDrawing(p, plotSize, scale);
                  return;
                }
                if (_editingHandle != null) {
                  _moveEndpoint(p, plotSize, scale);
                  return;
                }
                if (multi) {
                  _plotDrag = null;
                } else if (delta != Offset.zero && _plotDrag == null) {
                  _plotDrag = delta.dy.abs() > delta.dx.abs()
                      ? _PlotDrag.vertical
                      : _PlotDrag.horizontal;
                }
                final vertical = !multi && _plotDrag == _PlotDrag.vertical;
                final gesture = _plotGesture!;
                final next = gesture.update(
                  viewport: _viewport,
                  pointerCount: details.pointerCount,
                  focalX: p.dx,
                  scale: _horizontalScale.update(
                    details.pointerCount,
                    trackpadScale: details.horizontalScale,
                  ),
                  deltaX: vertical ? 0 : delta.dx,
                  plotWidth: plotSize.width,
                  candleCount: count,
                  retainLeadingHistory: _retainLeadingHistory,
                );
                if (gesture.ignoredPointerTransition && !multi)
                  _plotDrag = null;
                if (!gesture.ignoredPointerTransition) {
                  _historyIntent(next, plotSize.width, count,
                      towardOlder: !_drawing &&
                          (multi
                              ? next.barWidth < _viewport.barWidth
                              : !vertical && delta.dx > 0));
                }
                if (next != _viewport) {
                  _movedHorizontally |= !vertical && !multi && delta.dx != 0;
                  setState(() => _viewport = next);
                }
                if (vertical &&
                    !gesture.ignoredPointerTransition &&
                    details.pointerCount == 1 &&
                    delta.dy != 0) {
                  final displayed = _manualPrice ?? scale;
                  // The shared pan helper still rejects an externally supplied
                  // relative domain. This pane owns a raw linear domain;
                  // the relative transformation is rebuilt for labels only.
                  final source = _referenceMode == ChartPriceReferenceMode.price ||
                          !displayed.usesRelativeScale
                      ? displayed
                      : ChartPriceScale(displayed.minimum, displayed.maximum,
                          displayed.height, inverted: displayed.inverted);
                  final shifted = PineWitnessTicks.panPrice(source, delta.dy);
                  if (shifted != source) setState(() => _manualPrice = shifted);
                }
              } else if (details.pointerCount == 1 &&
                  previous != null &&
                  _axisAnchor != null) {
                // A change in pointer count ends ruler gestures; a recentered
                // centroid is not a user's ruler drag.
                if (kind == _GestureKind.price) {
                  final current = _manualPrice ?? scale;
                  final adjusted = current.height == plotSize.height
                      ? current
                      : current.withHeight(plotSize.height);
                  final next = adjusted.dragPriceAxis(
                    deltaY: p.dy - previous.dy,
                    focalY: _axisAnchor!.dy,
                  );
                  if (next != current) setState(() => _manualPrice = next);
                } else {
                  final next = _viewport.dragTimeAxis(
                    deltaX: p.dx - previous.dx,
                    anchorX: _axisAnchor!.dx,
                    plotWidth: plotSize.width,
                    candleCount: count,
                    retainLeadingHistory: _retainLeadingHistory,
                  );
                  _historyIntent(next, plotSize.width, count,
                      towardOlder: false);
                  if (next != _viewport) setState(() => _viewport = next);
                }
              } else if (details.pointerCount != 1) {
                _endGesture();
              }
            },
            onScaleEnd: (details) {
              final canFling = witness?.fling == true &&
                  _kind == _GestureKind.plot &&
                  _plotDrag == _PlotDrag.horizontal &&
                  _movedHorizontally &&
                  !_drawing &&
                  !_cancelled &&
                  !_multitouch &&
                  details.pointerCount == 0;
              if (_drawingEditStart != null) {
                setState(() => _finishDrawingEdit(
                      commit: !_cancelled &&
                          !_multitouch &&
                          details.pointerCount == 0,
                    ));
              }
              _endGesture();
              if (canFling) {
                _startFling(
                    details.velocity.pixelsPerSecond.dx, plotSize, count);
              }
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerSignal: _retainLeadingHistory
                  ? (event) {
                      _retireViewportBookmark();
                      _compactWheel(event, plotSize, count, scale);
                    }
                  : null,
              onPointerDown: (event) {
                _retireViewportBookmark();
                _stopFling();
                if (_inking) {
                  _freehandDown(event, plotSize, scale);
                  return;
                }
                final first = _horizontalScale._positions.isEmpty;
                // A second contact need not cross Flutter's touch slop to
                // make this group ineligible for one-finger inertia.
                if (!first) {
                  _multitouch = true;
                  _previewLongPressOwnsPlot = false;
                }
                final preview = witness?.reserveCompactLegend == true;
                final onRuler = preview &&
                    !(Offset.zero & plotSize).contains(event.localPosition);
                if (first && _appInteractive && _tickerVisible) {
                  _cancelled = false;
                  _multitouch = false;
                  _olderRequestedDuringContact = false;
                  _previewGroupStartedOnRuler = onRuler;
                  if (preview) {
                    _previewPreviousTapTarget = _previewCurrentTapTarget;
                    _previewCurrentTapTarget =
                        _targetAt(event.localPosition, plotSize);
                  }
                  if (edit && !_drawing) {
                    _editingHandle = _drawingHandleAt(
                      event.localPosition,
                      plotSize,
                      scale,
                    );
                    final selected = _selectedDrawing;
                    _translationStart = _editingHandle == null &&
                            selected != null &&
                            !_drawings[selected].positionLocked &&
                            _drawingAt(event.localPosition, plotSize, scale) ==
                                selected
                        ? _drawings[selected]
                        : null;
                  }
                } else if (preview &&
                    (_previewGroupStartedOnRuler || onRuler)) {
                  // Flutter can end and restart a scale recognizer as the
                  // pointer count changes. Raw pointer ownership still belongs
                  // to the old mixed group, not its new centroid. Freeze it
                  // until every contact lifts; preserve completed ruler motion.
                  _interruptInput();
                }
                _plotDown = first ? event.localPosition : null;
                _horizontalScale.track(event.pointer, event.localPosition.dx);
              },
              onPointerPanZoomStart: (_) {
                _retireViewportBookmark();
                if (_appInteractive && _tickerVisible &&
                    _horizontalScale._positions.isEmpty) {
                  _cancelled = false;
                  _multitouch = false;
                  _stopFling();
                }
              },
              onPointerMove: (event) {
                if (_inking) {
                  if (event.pointer == _freehandPointer) {
                    setState(() => _sampleFreehand(event.localPosition, plotSize, scale));
                  }
                  return;
                }
                _horizontalScale.track(event.pointer, event.localPosition.dx);
              },
              onPointerUp: (event) {
                if (_freehandContacts.contains(event.pointer)) {
                  _freehandUp(event, plotSize, scale, cancelled: false);
                  return;
                }
                _horizontalScale.release(event.pointer);
              },
              onPointerCancel: (event) {
                if (_freehandContacts.contains(event.pointer)) {
                  _freehandUp(event, plotSize, scale, cancelled: true);
                  return;
                }
                _cancelled = true;
                _stopFling();
                _horizontalScale.release(event.pointer);
                if (_drawingEditStart != null) {
                  setState(() => _finishDrawingEdit(commit: false));
                }
              },
              child: _chartKeyboardTraversal(Stack(
                fit: StackFit.expand,
                children: [
                  if (witness?.calendarGrid == true)
                    Positioned(
                      left: 0,
                      top: 0,
                      width: plotSize.width,
                      height: plotSize.height,
                      child: IgnorePointer(
                        child: ClipRect(
                          child: CustomPaint(
                            painter: _CalendarGrid(
                              PineWitnessCalendarGrid.price(
                                scale,
                                plotSize.height,
                                includeLogarithmic: true,
                              ),
                              PineWitnessCalendarGrid.time(
                                _viewport,
                                plotSize.width,
                                _axisTimes,
                              ),
                              Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (volumePainter != null)
                    Positioned(
                      left: 0,
                      top: 0,
                      width: plotSize.width,
                      height: plotSize.height,
                      child: IgnorePointer(
                        child: CustomPaint(painter: volumePainter),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    top: 0,
                    width: plotSize.width,
                    height: plotSize.height,
                    child: ClipRect(child: _plot(scale, plotSize)),
                  ),
                  if (!compact && legendLayer != null) legendLayer,
                  if (widget.drawingWitness && !_drawingsHidden &&
                      (_drawings.isNotEmpty || _pending != null || _freehand.isNotEmpty))
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _TrendPainter(
                            _drawings,
                            _pending,
                            _axisTimes,
                            _viewport,
                            scale,
                            plotSize,
                            Theme.of(context).colorScheme.tertiary,
                            pendingSecond: _pendingSecond,
                            pendingPattern: List.unmodifiable(_patternDraft),
                            freehandDraft: List.unmodifiable(_freehand),
                            freehandKind: _drawingKind,
                            noteDirection: Directionality.of(context),
                            noteStyle: Theme.of(context).textTheme.bodySmall,
                            annotationDigits: chrome?.digits,
                            legendBand: plotSize.width > 16 ? legendBand : 0,
                            openPin: _openPin,
                            onPinAction: _drawing ? null : _togglePin,
                            selected: _selectedDrawing,
                            layout: drawingLayout,
                          ),
                        ),
                      ),
                    ),
                  if (compact && legendLayer != null) legendLayer,
                  IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('pine-witness-rulers'),
                      painter: _Rulers(
                        plotSize,
                        _viewport,
                        scale,
                        count,
                        Theme.of(context).colorScheme,
                        _axisTimes,
                        Theme.of(context).textTheme.labelSmall,
                        calendarGrid: witness?.calendarGrid ?? false,
                        avoidPriceLabelOverlap:
                            witness?.fitPriceLabels ?? false,
                        chrome: chrome,
                        last: widget.candles.last,
                        volumePainter: volumePainter,
                      ),
                    ),
                  ),
                  if (_retainLeadingHistory && !_drawing)
                    for (final (target, rect) in [
                      (
                        _GestureKind.price,
                        Offset(plotSize.width, 0) &
                            Size(priceWidth, plotSize.height),
                      ),
                      (
                        _GestureKind.time,
                        Offset(0, plotSize.height) &
                            Size(plotSize.width, timeHeight),
                      ),
                    ])
                      Positioned.fromRect(
                        rect: rect,
                        child: _CompactRulerActions(
                          price: target == _GestureKind.price,
                          action: (change) => _rulerAction(
                              target, plotSize, count, scale, change),
                        ),
                      ),
                  if (_retainLeadingHistory && !_drawing)
                    Positioned(
                      left: 0, top: 0, width: plotSize.width,
                      height: plotSize.height,
                      child: _ChartCrosshairActions(
                        step: (direction) =>
                            _stepCrosshair(direction, plotSize, scale),
                      ),
                    ),
                  if (_retainLeadingHistory &&
                      !_drawing &&
                      plotSize.width >= 120 &&
                      plotSize.height >= 105 &&
                      _viewport.scrollBars >
                          math.max(2, plotSize.width / (3 * _viewport.barWidth)))
                    Positioned(
                      left: plotSize.width - 52,
                      top: plotSize.height - 52,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: PreviewAction(
                          key: const ValueKey('preview-chart-latest-revealed'),
                          label: previewLabel(context, 'العودة إلى أحدث شمعة ظاهرة',
                              'Return to latest revealed candle'),
                          icon: Icons.skip_next,
                          onPressed: _returnToLatestRevealed,
                        ),
                      ),
                    ),
                  // Inspecting a point must not rebuild widgets or lay out every
                  // ruler label on each pointer sample. Only this overlay repaints.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey('pine-witness-crosshair'),
                          painter: _Crosshair(
                            _inspection,
                            plotSize,
                            _viewport,
                            scale,
                            count,
                            colors.primary,
                            chrome: chrome,
                            colors: colors,
                            axisTimes: _axisTimes,
                            fitTimeRuler: _retainLeadingHistory,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_drawing && (_drawingKind.isFibResistance || _drawingKind == PineWitnessDrawingKind.positionScenario || _drawingKind.isWave || _drawingKind.isFreehand || _drawingKind.isPosition || _drawingKind.isHarmonic || _drawingKind.isOrientedShape || _drawingKind.isPriceAnnotation || _drawingKind.isCurved))
                    Positioned(
                      bottom: timeHeight + 6,
                      left: 8,
                      right: priceWidth + 8,
                      child: IgnorePointer(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Semantics(liveRegion: true, child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Text(_drawingKind.isPosition ? _positionPlacementInstruction() :
                                  _drawingKind.isOrientedShape ? _orientedPlacementInstruction() :
                                  _drawingKind.isFibResistance ? _fibResistancePlacementInstruction() :
                                  _drawingKind == PineWitnessDrawingKind.positionScenario ? _scenarioPlacementInstruction() :
                                  _drawingKind.isWave ? _wavePlacementInstruction() :
                                  _drawingKind.isFreehand ? previewLabel(context, 'اسحب للرسم ثم ارفع إصبعك', 'Drag to draw, then release') :
                                  _drawingKind.isPriceAnnotation ? _annotationPlacementInstruction() :
                                  _drawingKind.isCurved ? _curvePlacementInstruction() :
                                  previewLabel(context,
                                      'حدّد النقطة ${_drawingKind.patternLabels[_patternDraft.length]}',
                                      'Place point ${_drawingKind.patternLabels[_patternDraft.length]}'),
                                style: Theme.of(context).textTheme.labelMedium),
                            ),
                          )),
                        ),
                      ),
                    ),
                ],
              )),
            ),
          );
        },
      );
}

// Keep Price → Time → Crosshair stable when the plot and rulers overlap in
// reading order or move on screen. Scope the policy to the chart only.
Widget _chartKeyboardTraversal(Widget chart) => FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: chart,
    );

/// Focus and screen reader actions use the same inspection state, geometry
/// and revealed prefix as touch. No extra hit target or touch recognizer.
final class _ChartCrosshairActions extends StatelessWidget {
  const _ChartCrosshairActions({required this.step});
  final ValueChanged<int?> step;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: previewLabel(context, 'مؤشر الشارت المتقاطع', 'Chart crosshair'),
      hint: previewLabel(context, 'انتقل بين الشموع الظاهرة',
          'Move between visible candles'),
      onIncrease: () => step(1),
      onDecrease: () => step(-1),
      onTap: () => step(0),
      child: IgnorePointer(child: FocusableActionDetector(
        key: const ValueKey('chart-crosshair-keyboard'),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.arrowLeft): _InspectCandleIntent(-1),
          SingleActivator(LogicalKeyboardKey.arrowRight): _InspectCandleIntent(1),
          SingleActivator(LogicalKeyboardKey.enter): _InspectCandleIntent(0),
          SingleActivator(LogicalKeyboardKey.escape): _InspectCandleIntent(null),
        },
        actions: <Type, Action<Intent>>{
          _InspectCandleIntent: CallbackAction<_InspectCandleIntent>(
            onInvoke: (intent) { step(intent.direction); return null; },
          ),
        },
        child: const SizedBox.expand(),
      )),
    );
  }
}

final class _InspectCandleIntent extends Intent {
  const _InspectCandleIntent(this.direction);
  final int? direction;
}

// Action-only layer: it exposes separately focusable rulers without adding a
// competing hit target in the chart's existing touch gesture arena.
final class _CompactRulerActions extends StatefulWidget {
  const _CompactRulerActions({required this.price, required this.action});

  final bool price;
  final void Function(double?) action;

  @override
  State<_CompactRulerActions> createState() => _CompactRulerActionsState();
}

final class _CompactRulerActionsState extends State<_CompactRulerActions> {
  bool _highlight = false;

  @override
  Widget build(BuildContext context) {
    final price = widget.price;
    final label = price
        ? previewLabel(context, 'مقياس السعر', 'Price scale')
        : previewLabel(context, 'مقياس الزمن', 'Time scale');
    return Semantics(
      container: true,
      label: label,
      hint: previewLabel(context, 'اضغط لإعادة ضبط المقياس',
          'Activate to reset this scale'),
      onIncrease: () => widget.action(24),
      onDecrease: () => widget.action(-24),
      onTap: () => widget.action(null),
      child: FocusableActionDetector(
        onShowFocusHighlight: (value) => setState(() => _highlight = value),
        shortcuts: <ShortcutActivator, Intent>{
          SingleActivator(price
              ? LogicalKeyboardKey.arrowUp
              : LogicalKeyboardKey.arrowRight): const _CompactRulerIntent(24),
          SingleActivator(price
              ? LogicalKeyboardKey.arrowDown
              : LogicalKeyboardKey.arrowLeft): const _CompactRulerIntent(-24),
          const SingleActivator(LogicalKeyboardKey.home):
              const _CompactRulerIntent(null),
        },
        actions: <Type, Action<Intent>>{
          _CompactRulerIntent: CallbackAction<_CompactRulerIntent>(
            onInvoke: (intent) {
              widget.action(intent.change);
              return null;
            },
          ),
        },
        child: IgnorePointer(
          child: _highlight
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: Theme.of(context).colorScheme.secondary),
                  ),
                  child: const SizedBox.expand(),
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }
}

final class _CompactRulerIntent extends Intent {
  const _CompactRulerIntent(this.change);
  final double? change;
}

/// Tracks real horizontal separation (not Euclidean pinch scale). When the
/// touches are nearly vertically aligned, ignore tiny horizontal jitter and
/// rebase before zooming again. All distances are logical screen pixels.
final class PineWitnessHorizontalScale {
  static const minSpan = 24.0;
  final Map<int, double> _positions = {};
  double _scale = 1;
  double? _previousSpan;

  void track(int pointer, double x) {
    if (!_positions.containsKey(pointer)) _previousSpan = null;
    _positions[pointer] = x;
  }

  void release(int pointer) {
    if (_positions.remove(pointer) != null) _previousSpan = null;
  }

  void rebase() {
    _scale = 1;
    _previousSpan = null;
  }

  double update(int pointerCount, {double trackpadScale = 1}) {
    // Trackpad pan-zoom events have no raw touch positions. Flutter
    // already reports their horizontal scale as a normalized signal.
    if (_positions.isEmpty &&
        pointerCount > 1 &&
        trackpadScale.isFinite &&
        trackpadScale > 0) return trackpadScale;
    if (pointerCount < 2 ||
        _positions.length != pointerCount ||
        _positions.values.any((x) => !x.isFinite)) {
      _previousSpan = null;
      return _scale;
    }
    var low = double.infinity, high = -double.infinity;
    for (final x in _positions.values) {
      low = math.min(low, x);
      high = math.max(high, x);
    }
    final span = high - low;
    if (!span.isFinite || span < minSpan) {
      _previousSpan = null;
      return _scale;
    }
    final previous = _previousSpan;
    _previousSpan = span;
    if (previous != null) {
      final candidate = _scale * (span / previous);
      if (candidate.isFinite && candidate > 0) _scale = candidate;
    }
    return _scale;
  }
}

/// Narrow UTC labels for this isolated preview. Exchange calendar labels and
/// TradingView axes remain separate acceptance gates.
abstract final class PineWitnessTimeAxis {
  static List<int> validated(List<int> times, int candleCount) {
    if (times.length != candleCount || times.isEmpty) return const [];
    var previous = -1;
    for (final value in times) {
      // Reject malformed/out-of-order/unsupported dates, not silently resample.
      if (value <= previous || value > 253402300799999) return const [];
      previous = value;
    }
    return List<int>.unmodifiable(times);
  }

  /// Crosshair labels distinguish timestamps with the same time-of-day.
  static List<String> inspectionLabels(List<int> validatedTimes, int index) {
    if (index < 0 || index >= validatedTimes.length) return const [];
    final d = DateTime.fromMillisecondsSinceEpoch(validatedTimes[index], isUtc: true);
    String two(int n) => n.toString().padLeft(2, '0');
    final time = '${two(d.hour)}:${two(d.minute)}';
    final date = '${two(d.month)}-${two(d.day)}';
    return [
      '${d.year.toString().padLeft(4, '0')}-$date $time UTC',
      '$date ${time}Z',
      label(validatedTimes, index),
    ];
  }

  static String label(List<int> validatedTimes, int index) {
    if (index < 0 || index >= validatedTimes.length) return '#$index';
    final d = DateTime.fromMillisecondsSinceEpoch(
      validatedTimes[index],
      isUtc: true,
    );
    String two(int n) => n.toString().padLeft(2, '0');
    if (d.hour == 0 && d.minute == 0) return '${two(d.month)}/${two(d.day)}';
    return '${two(d.hour)}:${two(d.minute)}';
  }
}

/// Tick selection for the isolated preview. Index alignment keeps a label on
/// its actual candle as the plot pans; a gap never manufactures a timestamp.
abstract final class PineWitnessTicks {
  /// Translate both edges in screen space without changing price zoom.
  /// A logarithmic scale shifts its domain proportionally, not additively.
  static ChartPriceScale panPrice(ChartPriceScale scale, double dy) {
    if (!dy.isFinite ||
        dy == 0 ||
        !scale.height.isFinite ||
        scale.height <= 0 ||
        (scale.logarithmic && !scale.usesLogarithmic) ||
        scale.usesRelativeScale) {
      return scale;
    }
    final low = scale.translatedPrice(scale.minimum, -dy);
    final high = scale.translatedPrice(scale.maximum, -dy);
    if (low == null ||
        high == null ||
        high <= low ||
        (low == scale.minimum && high == scale.maximum)) {
      return scale;
    }
    return ChartPriceScale(
      low,
      high,
      scale.height,
      logarithmic: scale.usesLogarithmic,
      inverted: scale.inverted,
      referenceMode: scale.referenceMode,
      referencePrice: scale.referencePrice,
    );
  }

  static List<({int index, double x})> time(
    ChartViewport viewport,
    double width,
    int count,
  ) {
    if (!width.isFinite ||
        width <= 48 ||
        count <= 0 ||
        !viewport.barWidth.isFinite ||
        viewport.barWidth <= 0) {
      return const [];
    }
    final stride = (64 / viewport.barWidth).clamp(1, count).ceil();
    final (first, end) = viewport.visibleIndices(
      plotWidth: width,
      candleCount: count,
      overdraw: 0,
    );
    final aligned = ((first + stride - 1) ~/ stride) * stride;
    return [
      for (var i = aligned; i < end; i += stride)
        if (viewport.chartX(index: i, plotWidth: width, candleCount: count)
            case final x when x >= 23 && x <= width - 23)
          (index: i, x: x),
    ];
  }

  static List<({double price, double y, int digits})> price(
    ChartPriceScale scale,
    double height,
  ) {
    if (scale.usesRelativeScale) return relativePrice(scale, height);
    final span = scale.maximum - scale.minimum;
    if (!span.isFinite ||
        span <= 0 ||
        height < 28 ||
        !height.isFinite ||
        scale.usesLogarithmic) {
      return const [];
    }
    final rawStep = span / math.min(12, height / 28);
    if (!rawStep.isFinite || rawStep <= 0) return const [];
    final decade = math.pow(10, (math.log(rawStep) / math.ln10).floor());
    if (!decade.isFinite || decade <= 0) return const [];
    final unit = rawStep / decade;
    final mult = unit <= 1
        ? 1
        : unit <= 2
            ? 2
            : unit <= 5
                ? 5
                : 10;
    final step = math.max(.000000000001, decade * mult).toDouble();
    if (!step.isFinite) return const [];
    final digits = (-(math.log(step) / math.ln10 + 1e-10).floor()).clamp(2, 12);
    final head = (scale.minimum / step).ceil();
    return [
      for (var i = head; i < head + 14; i++)
        if (i * step case final price when price <= scale.maximum)
          if (scale.y(price) case final y when y >= 7 && y <= height - 7)
            (price: price, y: y, digits: digits),
    ];
  }

  static List<({double price, double y, int digits})> relativePrice(
    ChartPriceScale scale, double height,
  ) {
    if (!height.isFinite || height < 30 || !scale.usesRelativeScale) {
      return const [];
    }
    final intervals = (height / 30).floor().clamp(1, 12).toInt();
    final step = ChartAxisTicks.interval(
      scale.axisValue(scale.minimum), scale.axisValue(scale.maximum),
      desiredIntervals: intervals,
    );
    final digits = ChartAxisTicks.decimals(step);
    return [
      for (final price in ChartAxisTicks.forScale(scale,
          desiredIntervals: intervals))
        if (scale.y(price) case final y when y.isFinite && y >= 7 && y <= height - 7)
          (price: price, y: y, digits: digits),
    ];
  }
}

/// Select a predictable wall-clock UTC lattice on observed candle opens.
abstract final class PineWitnessCalendarGrid {
  static List<({int index, double x})> time(
    ChartViewport viewport,
    double width,
    List<int> times, {
    bool edgeLabels = false,
  }) {
    if (times.length < 2 ||
        width <= 48 ||
        !width.isFinite ||
        !viewport.barWidth.isFinite ||
        viewport.barWidth <= 0) return const [];
    final cadence = times[1] - times.first;
    if (cadence <= 0) return const [];
    final minMs = (64 / viewport.barWidth) * cadence;
    const units = [
      1,
      2,
      5,
      10,
      15,
      30,
      60,
      120,
      240,
      360,
      720,
      1440,
      2880,
      10080,
    ];
    final step = units.firstWhere(
      (minute) => minute * 60000 >= minMs && (minute * 60000) % cadence == 0,
      orElse: () => 0,
    );
    if (step == 0) return PineWitnessTicks.time(viewport, width, times.length);
    final period = step * 60000;
    final (first, end) = viewport.visibleIndices(
      plotWidth: width,
      candleCount: times.length,
      overdraw: 0,
    );
    return [
      for (var i = first; i < end; i++)
        if (times[i] % period == 0)
          if (viewport.chartX(
            index: i,
            plotWidth: width,
            candleCount: times.length,
          )
              case final x
              when x >= (edgeLabels ? 0 : 23) &&
                  x <= width - (edgeLabels ? 0 : 23))
            (index: i, x: x),
    ];
  }

  static List<({double price, double y, int digits})> price(
    ChartPriceScale scale,
    double height, {
    bool includeLogarithmic = false,
  }) {
    if (scale.usesRelativeScale) return PineWitnessTicks.relativePrice(scale, height);
    final span = scale.maximum - scale.minimum;
    if (!height.isFinite ||
        height < 30 ||
        !span.isFinite ||
        span <= 0 ||
        (scale.usesLogarithmic && !includeLogarithmic)) return const [];
    if (scale.usesLogarithmic) {
      final low = (math.log(scale.minimum) / math.ln10).floor();
      final high = (math.log(scale.maximum) / math.ln10).ceil();
      final stride = math.max(1, ((high - low) * 30 / height).ceil());
      final candidates = <({double price, double y, int digits})>[];
      for (var exp = low; exp <= high; exp += stride) {
        for (final mult in stride == 1 ? [1, 2, 5] : [1]) {
          final price = mult * math.pow(10, exp).toDouble();
          final y = scale.y(price);
          if (price.isFinite &&
              y >= 7 &&
              y <= height - 7 &&
              (candidates.isEmpty || (y - candidates.last.y).abs() >= 24)) {
            candidates.add((price: price, y: y, digits: (-exp).clamp(2, 12)));
          }
        }
      }
      if (candidates.length >= 2) return candidates;
      // A tight log window may contain no decade multiples; use the same
      // bounded nice market values as regular mode while preserving log Y.
    }
    final raw = span * 30 / height;
    final decade = math.pow(10, (math.log(raw) / math.ln10).floor());
    if (!decade.isFinite || decade <= 0) return const [];
    final step = [
          1.0,
          2.0,
          2.5,
          5.0,
          10.0,
        ].firstWhere((unit) => unit * decade >= raw, orElse: () => 10) *
        decade;
    final ratio = scale.minimum / step;
    if (!ratio.isFinite || ratio.abs() > 1e14) return const [];
    final head = ratio.ceil();
    final digits = (-(math.log(step) / math.ln10 + 1e-10).floor()).clamp(2, 12);
    return [
      for (var i = head; i < head + 64; i++)
        if (i * step case final price when price <= scale.maximum)
          if (scale.y(price) case final y when y >= 7 && y <= height - 7)
            (price: price.toDouble(), y: y, digits: digits),
    ];
  }
}

final class _CalendarGrid extends CustomPainter {
  const _CalendarGrid(this.horizontal, this.vertical, this.color);
  final List<({double price, double y, int digits})> horizontal;
  final List<({int index, double x})> vertical;
  final Color color;

  @override
  void paint(Canvas canvas, Size plot) {
    {
      final grid = Paint()
        ..color = color
        ..isAntiAlias = false;
      for (final tick in horizontal) {
        final y = tick.y.roundToDouble();
        for (var x = 0.0; x < plot.width; x += 4) {
          canvas.drawRect(Rect.fromLTWH(x, y, 1, 1), grid);
        }
      }
      for (final tick in vertical) {
        final x = tick.x.roundToDouble();
        for (var y = 0.0; y < plot.height; y += 4) {
          canvas.drawRect(Rect.fromLTWH(x, y, 1, 1), grid);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CalendarGrid old) =>
      color != old.color ||
      !listEquals(horizontal, old.horizontal) ||
      !listEquals(vertical, old.vertical);
}

/// Arbitration for the preview's two badge layers. Major grid lines are
/// painted separately and do not depend on the retained text labels.
abstract final class PineWitnessAxisBadges {
  /// Clamp the badge to the actual compact ruler, not a reference viewport.
  static Rect? crosshairTimeRect(double x, Size plot, Size chart,
      {double desiredWidth = 50}) {
    final ruler = chart.height - plot.height;
    if (!x.isFinite || !plot.isFinite || !chart.isFinite ||
        plot.width <= 0 || plot.width > chart.width ||
        plot.height < 0 || ruler < 12 ||
        !desiredWidth.isFinite || desiredWidth <= 0) return null;
    final width = math.min(plot.width, desiredWidth);
    return Rect.fromCenter(
      center: Offset(
        x.clamp(width / 2, plot.width - width / 2).toDouble(),
        plot.height + ruler / 2,
      ),
      width: width,
      height: math.min(18.0, ruler - 2),
    );
  }

  static const chipHeight = 16.0;
  static const _clearance = 18.0;

  static bool hasPriceChip(double y, double plotHeight) =>
      y.isFinite && y >= 9 && y <= plotHeight - 9;

  static bool obscuresTick(double chipY, double tickY) =>
      (chipY - tickY).abs() < _clearance;

  /// Returns the original volume y when clear; otherwise leaves the price
  /// axis intact and uses the bottom-right gutter, outside the clipped dates.
  /// A deliberately tiny gutter has no safe slot; the plot/legend still show
  /// the volume, and the badge is not drawn on top of another label.
  static ({double y, bool inGutter})? volumeSlot({
    required double volumeY,
    required double priceY,
    required double plotHeight,
    required double chartHeight,
    required Iterable<double> tickYs,
  }) {
    final hasPrice = hasPriceChip(priceY, plotHeight);
    if (hasPriceChip(volumeY, plotHeight) &&
        (!hasPrice || !obscuresTick(priceY.roundToDouble(), volumeY)) &&
        !tickYs.any(
          (tickY) =>
              (!hasPrice || !obscuresTick(priceY.roundToDouble(), tickY)) &&
              obscuresTick(volumeY, tickY),
        )) {
      return (y: volumeY, inGutter: false);
    }
    final gutter = chartHeight - plotHeight;
    return gutter >= chipHeight + 2
        ? (y: plotHeight + gutter / 2, inGutter: true)
        : null;
  }
}

final class _Rulers extends CustomPainter {
  const _Rulers(
    this.plot,
    this.viewport,
    this.scale,
    this.count,
    this.colors,
    this.axisTimes,
    this.labelStyle, {
    this.calendarGrid = false,
    this.avoidPriceLabelOverlap = false,
    this.chrome,
    required this.last,
    this.volumePainter,
  });
  final Size plot;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final int count;
  final ColorScheme colors;
  final List<int> axisTimes;
  final TextStyle? labelStyle;
  final bool calendarGrid, avoidPriceLabelOverlap;
  final PineViewportWitnessChrome? chrome;
  final TradeCandle last;
  final PineWitnessVolumePainter? volumePainter;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = colors.surfaceContainer;
    final line = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1;
    final horizontal = calendarGrid
        ? PineWitnessCalendarGrid.price(
            scale,
            plot.height,
            includeLogarithmic: true,
          )
        : PineWitnessTicks.price(scale, plot.height);
    final vertical = calendarGrid
        ? PineWitnessCalendarGrid.time(
            viewport,
            plot.width,
            axisTimes,
            edgeLabels: chrome != null,
          )
        : PineWitnessTicks.time(viewport, plot.width, count);
    canvas.drawRect(
      Rect.fromLTRB(plot.width, 0, size.width, plot.height),
      fill,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, plot.height, size.width, size.height),
      fill,
    );
    if (chrome == null) {
      canvas.drawLine(
        Offset(plot.width, 0),
        Offset(plot.width, plot.height),
        line,
      );
      canvas.drawLine(
        Offset(0, plot.height),
        Offset(plot.width, plot.height),
        line,
      );
    }
    void label(
      String text,
      Offset p,
      double maxWidth, {
      bool centered = false,
      bool strong = false,
      bool keepInPlot = false,
    }) {
      final painter = chrome?.text(
            text,
            colors.onSurface,
            strong: strong,
            width: maxWidth,
          ) ??
          (TextPainter(
            text: TextSpan(
              text: text,
              style: (labelStyle ?? const TextStyle()).copyWith(
                color: colors.onSurface,
                fontSize: 10,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: maxWidth));
      var left = centered ? p.dx - painter.width / 2 : p.dx;
      if (keepInPlot && plot.width > painter.width) {
        left = left.clamp(0.0, plot.width - painter.width).toDouble();
      }
      painter.paint(canvas, Offset(left, p.dy));
      painter.dispose();
    }

    final major = horizontal.length < 2
        ? 0.0
        : (horizontal[1].price - horizontal[0].price) * 2;
    final currentY = scale.y(last.close);
    for (final tick in horizontal) {
      if (avoidPriceLabelOverlap &&
          chrome != null &&
          PineWitnessAxisBadges.hasPriceChip(currentY, plot.height) &&
          PineWitnessAxisBadges.obscuresTick(
            currentY.roundToDouble(),
            tick.y,
          )) {
        continue;
      }
      if (chrome == null)
        canvas.drawLine(
          Offset(plot.width, tick.y),
          Offset(plot.width + 3, tick.y),
          line,
        );
      label(
        scale.axisLabel(tick.price, scale.usesRelativeScale ? tick.digits : chrome?.digits ?? tick.digits),
        chrome == null
            ? Offset(plot.width + 4, tick.y - 6)
            : Offset(plot.width + 7, tick.y - 9),
        size.width - plot.width - (chrome == null ? 6 : 8),
        strong: chrome != null &&
            major > 0 &&
            (tick.price / major - (tick.price / major).round()).abs() < 1e-8,
      );
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, plot.height, plot.width, size.height));
    for (final tick in vertical) {
      if (chrome == null)
        canvas.drawLine(
          Offset(tick.x, plot.height),
          Offset(tick.x, plot.height + 3),
          line,
        );
      label(
        PineWitnessTimeAxis.label(axisTimes, tick.index),
        Offset(tick.x, plot.height + (chrome == null ? 4 : 6)),
        46,
        centered: true,
        keepInPlot: avoidPriceLabelOverlap,
        strong: chrome != null && axisTimes[tick.index] % 3600000 == 0,
      );
    }
    canvas.restore();
    if (axisTimes.isNotEmpty && chrome == null) {
      label(
        'UTC',
        Offset(plot.width + 4, plot.height + 4),
        size.width - plot.width - 6,
      );
    }
    final style = chrome;
    if (style == null) return;
    final y = scale.y(last.close);
    final x = plot.width - 1;
    if (PineWitnessAxisBadges.hasPriceChip(y, plot.height)) {
      final ink = last.close >= last.open
          ? PineViewportWitnessChrome.up
          : PineViewportWitnessChrome.down;
      style.chip(
        canvas,
        Rect.fromLTWH(x, y.roundToDouble() - 8, size.width - x - 4, 16),
        scale.axisLabel(last.close, scale.usesRelativeScale ? 2 : style.digits),
        ink,
        colors.surfaceContainer,
      );
    }
    final volume = volumePainter;
    if (volume != null && volume.volumes.last > 0) {
      final height = PineWitnessVolumePainter.physicalHeight(
        volume.volumes.last,
        volume.maxVolume(plot),
        plot.height * volume.dpr,
      );
      final volumeY = plot.height - height / volume.dpr;
      final ink = last.close >= last.open
          ? PineViewportWitnessChrome.up
          : PineViewportWitnessChrome.down;
      final slot = avoidPriceLabelOverlap
          ? PineWitnessAxisBadges.volumeSlot(
              volumeY: volumeY,
              priceY: y,
              plotHeight: plot.height,
              chartHeight: size.height,
              tickYs: horizontal.map((tick) => tick.y),
            )
          : (y: volumeY, inGutter: false);
      if (slot != null) {
        final left = slot.inGutter ? plot.width + 1 : x;
        style.chip(
          canvas,
          Rect.fromLTWH(left, slot.y - 8, size.width - left - 4, 16),
          '${slot.inGutter ? 'V ' : ''}${style.volumeText(volume.volumes.last, legacyDigits: 0)}',
          ink,
          colors.surfaceContainer,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Rulers old) =>
      plot != old.plot ||
      viewport != old.viewport ||
      scale != old.scale ||
      count != old.count ||
      colors != old.colors ||
      labelStyle != old.labelStyle ||
      calendarGrid != old.calendarGrid ||
      avoidPriceLabelOverlap != old.avoidPriceLabelOverlap ||
      chrome != old.chrome ||
      !identical(last, old.last) ||
      (volumePainter == null) != (old.volumePainter == null) ||
      (volumePainter != null &&
          old.volumePainter != null &&
          volumePainter!.shouldRepaint(old.volumePainter!)) ||
      !identical(axisTimes, old.axisTimes);
}

final class _Crosshair extends CustomPainter {
  _Crosshair(
    this.inspection,
    this.plot,
    this.viewport,
    this.scale,
    this.count,
    this.color, {
    this.chrome,
    this.fitTimeRuler = false,
    required this.colors,
    required this.axisTimes,
  }) : super(repaint: inspection);

  final ValueListenable<({int index, double price})?> inspection;
  final Size plot;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final int count;
  final Color color;
  final ColorScheme colors;
  final PineViewportWitnessChrome? chrome;
  final List<int> axisTimes;
  final bool fitTimeRuler;

  @override
  void paint(Canvas canvas, Size size) {
    final target = inspection.value;
    if (target == null || target.index < 0 || target.index >= count) return;
    final x = viewport.chartX(
      index: target.index,
      candleCount: count,
      plotWidth: plot.width,
    );
    final y = scale.y(target.price);
    final bounds = Offset.zero & plot;
    if (!x.isFinite || x < 0 || x >= plot.width) return;
    final priceInView = bounds.contains(Offset(x, y));
    // When a manual/log axis hides the price, keep the time cursor usable.
    // Do not clamp to a fictitious in-view price or draw a misleading badge.
    if (!priceInView && !fitTimeRuler) return;
    final focus = Paint()
      ..color = color
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawLine(Offset(x, 0), Offset(x, plot.height), focus);
    if (priceInView) {
      canvas.drawLine(Offset(0, y), Offset(plot.width, y), focus);
    }
    canvas.restore();
    final style = chrome;
    if (style != null) {
      if (priceInView) {
        final px = plot.width - 1;
        style.chip(
          canvas,
          Rect.fromLTWH(px, y.clamp(8, plot.height - 8) - 8,
              size.width - px - 4, 16),
          scale.axisLabel(target.price, scale.usesRelativeScale ? 2 : style.digits),
          colors.onSurface,
          colors.surface,
          outline: false,
        );
      }
      if (target.index < axisTimes.length) {
        final half = math.min(plot.width / 2, 25.0);
        final center = x.clamp(half, plot.width - half);
        var label = PineWitnessTimeAxis.label(axisTimes, target.index);
        var wantedWidth = 50.0;
        if (fitTimeRuler) {
          for (final variant in
              PineWitnessTimeAxis.inspectionLabels(axisTimes, target.index)) {
            final probe = style.text(variant, colors.surface);
            final width = (probe.width + 8).ceilToDouble();
            probe.dispose();
            if (width <= plot.width) {
              label = variant;
              wantedWidth = width;
              break;
            }
          }
        }
        final rect = fitTimeRuler
            ? PineWitnessAxisBadges.crosshairTimeRect(
                x, plot, size, desiredWidth: wantedWidth)
            : Rect.fromCenter(
                center: Offset(center, plot.height + 14),
                width: math.min(plot.width, 50),
                height: 18,
              );
        if (rect == null) return;
        style.chip(
          canvas,
          rect,
          label,
          colors.onSurface,
          colors.surface,
          outline: false,
          centered: true,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Crosshair old) =>
      plot != old.plot ||
      viewport != old.viewport ||
      scale != old.scale ||
      count != old.count ||
      fitTimeRuler != old.fitTimeRuler ||
      color != old.color ||
      chrome != old.chrome ||
      colors != old.colors ||
      !identical(axisTimes, old.axisTimes) ||
      !identical(inspection, old.inspection);
}

/// Session-local annotation, based on the same transform used for candles.
typedef PineWitnessAnchor = ({int openUtcMs, double price});

enum _PreviewScaleAction { auto, regular, log, percent, indexed100, invert }

enum _PreviewDrawingCommand { cancel, style, delete, visibility, clear, save, restore, objects, rail, railSettings, inspectCandles, locateCandle }

enum PineWitnessDrawingKind {
  trend,
  horizontal,
  rectangle,
  fibonacci,
  measure,
  channel,
  vertical,
  horizontalRay,
  ray,
  extendedLine,
  crossLine,
  ellipse,
  triangle,
  priceRange,
  timeRange,
  priceChannel,
  regression,
  fibExtension,
  anchoredVwap,
  longPosition,
  shortPosition,
  arrow,
  trendAngle,
  disjointChannel,
  flatChannel,
  fibTimeZone,
  trendFibTime,
  gannBox,
  gannFan,
  abcd,
  xabcd,
  cypher,
  rotatedRectangle,
  circle,
  priceNote,
  callout,
  priceLabel,
  pin,
  path,
  polyline,
  curve,
  doubleCurve,
  chartText,
  signpost,
  anchoredText,
  brush,
  highlighter,
  elliottImpulse,
  elliottCorrection,
  elliottTriangle,
  elliottDoubleCombo,
  elliottTripleCombo,
  positionScenario,
  fibSpeedFan,
  fibSpeedArcs;

  bool get isFibResistance => this == fibSpeedFan || this == fibSpeedArcs;

  bool get hasExactSinglePoint =>
      this == priceLabel || this == pin || this == chartText ||
      this == horizontalRay || this == crossLine;

  bool get hasExactMarketCoordinates =>
      hasExactSinglePoint || hasExactLeaderPoints || this == signpost || isPosition || isChain ||
      this == trend || this == ray || this == extendedLine ||
      this == arrow || this == trendAngle || this == measure ||
      this == priceRange || this == timeRange || this == rectangle ||
      this == ellipse || this == circle || isFibResistance || isGann ||
      this == fibonacci || isFibTime || this == fibExtension || this == triangle ||
      this == rotatedRectangle || isRawChannel || isCurved;

  bool get hasExactLeaderPoints => this == priceNote || this == callout;

  bool get hasExactThirdPoint =>
      this == fibExtension || this == trendFibTime || this == triangle ||
      this == rotatedRectangle || isRawChannel || isCurved || isPosition;

  bool get hasExactFourthPoint => this == doubleCurve;

  String get waveLabels => switch (this) {
    elliottImpulse => '012345',
    elliottCorrection => '0ABC',
    elliottTriangle => '0ABCDE',
    elliottDoubleCombo => '0WXY',
    elliottTripleCombo => '0WXYXZ',
    _ => '',
  };

  bool get isWave => waveLabels.isNotEmpty;

  bool get isWaveCombo => this == elliottDoubleCombo || this == elliottTripleCombo;

  Iterable<PineWitnessDrawingKind> get compatibleWaveForms => !isWave
      ? const []
      : values.where((candidate) => candidate.isWave &&
          candidate.waveLabels.length == waveLabels.length);

  bool get isFreehand => this == brush || this == highlighter;

  bool get isCurved => this == curve || this == doubleCurve;
  bool get hasEndpointArrows => this == path || isCurved;

  bool get isChain => this == path || this == polyline;

  bool get requiresAnnotationText => this == callout || this == chartText || this == signpost || this == anchoredText;

  bool get hasPriceText => this == priceNote || this == priceLabel;

  bool get isPriceAnnotation => this == priceNote || this == priceLabel || this == pin || requiresAnnotationText;

  bool get isOrientedShape => this == rotatedRectangle || this == circle;

  String get patternLabels => this == abcd ? 'ABCD' :
      this == xabcd || this == cypher ? 'XABCD' : '';
  bool get isHarmonic => patternLabels.isNotEmpty;

  bool get isGann => this == gannBox || this == gannFan;

  bool get isFibTime => this == fibTimeZone || this == trendFibTime;

  bool get isRawChannel => this == priceChannel || this == disjointChannel || this == flatChannel;

  bool get isPosition => this == longPosition || this == shortPosition;

  bool get isFib => this == fibonacci || this == fibExtension || isFibTime;

  bool get isRange => this == priceRange || this == timeRange;

  bool get canFill => this == rectangle || this == ellipse ||
      this == triangle || this == channel || isRawChannel || this == regression || isFib || isRange || isPosition || isGann || this == xabcd || this == cypher || isOrientedShape || isPriceAnnotation || this == polyline || isCurved;

  bool get threeAnchors => this == channel || isRawChannel || this == triangle || this == fibExtension || this == trendFibTime || this == rotatedRectangle || this == curve || isPosition;

  bool get singleAnchor =>
      this == horizontal || this == vertical || this == horizontalRay ||
      this == crossLine || this == anchoredVwap || this == priceLabel || this == pin || this == chartText || this == anchoredText;

  bool get usesProjectedStroke =>
      this == ray || this == extendedLine || this == crossLine;
}

enum PineWitnessLinePattern { solid, dashed, dotted }

/// Seven bounded slots preserve the per-level mask and the existing defaults.
final class PineWitnessFibLevels {
  const PineWitnessFibLevels._(this.ratios, this.names);
  static const standard = PineWitnessFibLevels._(
      [0, .236, .382, .5, .618, .786, 1], ['', '', '', '', '', '', '']);
  static const extension = PineWitnessFibLevels._(
      [0, .618, 1, 1.618, 2, 2.618, 4.236], ['', '', '', '', '', '', '']);
  static const timeZone = PineWitnessFibLevels._(
      [0, 1, 2, 3, 5, 8, 13], ['', '', '', '', '', '', '']);
  static const trendTime = PineWitnessFibLevels._(
      [0, .382, .618, 1, 1.382, 1.618, 2], ['', '', '', '', '', '', '']);
  final List<double> ratios;
  final List<String> names;

  factory PineWitnessFibLevels(List<double> ratios, List<String> names,
      {bool timeAxis = false}) {
    if (ratios.length != standard.ratios.length ||
        names.length != ratios.length) {
      throw const FormatException('Invalid Fibonacci slot count');
    }
    for (var i = 0; i < ratios.length; i++) {
      final ratio = ratios[i];
      if (!ratio.isFinite ||
          ratio.abs() > (timeAxis ? 100 : 10) ||
          i > 0 && ratio <= ratios[i - 1] ||
          names[i].length > 24 ||
          names[i].codeUnits.any((unit) =>
              unit < 32 ||
              unit == 127 ||
              (unit >= 0x202a && unit <= 0x202e) ||
              (unit >= 0x2066 && unit <= 0x2069))) {
        throw const FormatException('Invalid Fibonacci slot');
      }
    }
    return PineWitnessFibLevels._(
        List.unmodifiable(ratios), List.unmodifiable(names));
  }
}

class _FibLevelEditor extends StatefulWidget {
  const _FibLevelEditor({required this.initial, required this.timeAxis});
  final bool timeAxis;
  final PineWitnessFibLevels initial;
  @override
  State<_FibLevelEditor> createState() => _FibLevelEditorState();
}

class _FibLevelEditorState extends State<_FibLevelEditor> {
  late final _paths = [
    for (final value in widget.initial.ratios)
      TextEditingController(text: (value * 100).toString()),
  ];
  late final _names = [
    for (final value in widget.initial.names)
      TextEditingController(text: value),
  ];
  bool _invalid = false;

  @override
  void dispose() {
    for (final controller in [..._paths, ..._names]) {
      controller.dispose();
    }
    super.dispose();
  }

  static String _normalizedPercent(String input) =>
      String.fromCharCodes(input.trim().runes.map((digit) => switch (digit) {
        >= 0x660 && <= 0x669 => digit - 0x630,
        >= 0x6f0 && <= 0x6f9 => digit - 0x6c0,
        0x66b || 0x2c => 0x2e,
        0x2212 => 0x2d,
        _ => digit,
      }));

  void _apply() {
    try {
      final value = PineWitnessFibLevels([
        for (final controller in _paths)
          double.parse(_normalizedPercent(controller.text)) / 100,
      ], [
        for (final controller in _names) controller.text.trim()
      ], timeAxis: widget.timeAxis);
      Navigator.pop(context, value);
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < _paths.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(
                    width: 94,
                    child: TextField(
                        key: ValueKey('fib-level-ratio-$i'),
                        controller: _paths[i],
                        maxLength: 14,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                        textDirection: TextDirection.ltr,
                        decoration: InputDecoration(
                            labelText:
                                previewLabel(context, 'النسبة %', 'Percent %'),
                            counterText: '',
                            isDense: true))),
                const SizedBox(width: 12),
                Expanded(
                    child: TextField(
                        key: ValueKey('fib-level-name-$i'),
                        controller: _names[i],
                        maxLength: 24,
                        decoration: InputDecoration(
                            labelText: previewLabel(
                                context, 'اسم المستوى', 'Level name'),
                            counterText: '',
                            isDense: true))),
              ]),
            ),
          if (_invalid)
            Text(previewLabel(
                context,
                widget.timeAxis ? 'رتّب النسب من −10000 إلى 10000 بلا تكرار.'
                    : 'رتّب النسب تصاعديًا من −1000 إلى 1000 بلا تكرار.',
                widget.timeAxis ? 'Use distinct ascending percentages between −10000 and 10000.'
                    : 'Use distinct ascending percentages between −1000 and 1000.')),
          PreviewAction(
              key: const ValueKey('fib-level-apply'),
              label: previewLabel(context, 'تطبيق المستويات', 'Apply levels'),
              showLabel: true,
              onPressed: _apply),
        ]),
      );
}

final class PineWitnessTrend {
  const PineWitnessTrend(
    this._first,
    this._last, {
    this.plotTextAnchor,
    this.scenarioTarget,
    this.resistance = ChartResistanceSettings.standard,
    this.freehandSamples = const [],
    this.kind = PineWitnessDrawingKind.trend,
    this.strokeWidth = 2,
    this.levelMask = 127,
    PineWitnessFibLevels? levels,
    this.channelAnchor,
    this.fourthAnchor,
    this.fifthAnchor,
    this.patternLabelsVisible = true,
    this.waveConnectorAccent = false,
    this.patternRatiosVisible = true,
    this.extraPathAnchors = const [],
    this.polyClosed = false,
    int? pathArrows,
    this.palette = 0,
    this.pattern = PineWitnessLinePattern.solid,
    this.positionLocked = false,
    this.fill = PineWitnessFill.original,
    this.note = '',
    this.objectName = '',
    this.groupName = '',
    this.hidden = false,
    this.channelMidline = true,
    this.channelExtendLeft = false,
    this.channelExtendRight = false,
    this.regressionSource = PineRegressionSource.close,
    this.regressionUpper = 2,
    this.regressionLower = 2,
    this.fibReverse = false,
    this.fibGuide = true,
    this.fibPrices = true,
    int? gannMask,
    this.anchoredVwapSource = PineAnchoredVwapSource.hlc3,
  }) : assert(kind == PineWitnessDrawingKind.anchoredText
          ? _first == null && _last == null && plotTextAnchor != null
          : _first != null && _last != null && plotTextAnchor == null),
       assert((kind == PineWitnessDrawingKind.positionScenario) == (scenarioTarget != null)),
       _gannMask = gannMask, _pathArrows = pathArrows,
       levels = levels ?? (kind == PineWitnessDrawingKind.fibTimeZone
        ? PineWitnessFibLevels.timeZone : kind == PineWitnessDrawingKind.trendFibTime
        ? PineWitnessFibLevels.trendTime : kind == PineWitnessDrawingKind.fibExtension
        ? PineWitnessFibLevels.extension : PineWitnessFibLevels.standard);
  final PineWitnessAnchor? _first, _last;
  // Existing market geometry uses non-null market endpoints. Screen text
  // branches before that machinery and deliberately has no market endpoints.
  PineWitnessAnchor get first => _first!;
  PineWitnessAnchor get last => _last!;
  final PinePlotTextAnchor? plotTextAnchor;
  final PineScenarioTarget? scenarioTarget;
  final ChartResistanceSettings resistance;
  final List<PineFreehandSample> freehandSamples;
  final PineWitnessDrawingKind kind;
  final double strokeWidth;
  final int levelMask, palette;
  final PineWitnessLinePattern pattern;
  final bool positionLocked;
  final PineWitnessFill fill;
  final String note;
  // Local metadata only. A group is the exact, non-empty name within
  // this symbol and interval. Neither value changes chart annotations.
  final String objectName, groupName;
  static const maxNameLength = 48;
  static bool validName(String value) =>
      value.trim() == value && value.length <= maxNameLength && validNote(value) &&
      !RegExp(r'[\u061c\u200b\u200e\u200f\ufeff]').hasMatch(value);
  final bool hidden;
  final bool channelMidline, channelExtendLeft, channelExtendRight;
  final PineRegressionSource regressionSource;
  final int regressionUpper, regressionLower;
  final bool fibReverse, fibGuide, fibPrices;
  final int? _gannMask;
  int get gannMask => _gannMask ?? PineGannGeometry.defaultMask(kind);
  final PineAnchoredVwapSource anchoredVwapSource;
  static const maxNoteLength = 96;
  static bool validNote(String text) => text.length <= maxNoteLength &&
      !RegExp(r'[\u0000-\u001f\u007f\u2028\u2029\u202a-\u202e\u2066-\u2069]')
          .hasMatch(text);
  bool get fillEnabled => fill != PineWitnessFill.none;
  int fillAlpha(int original) => switch (fill) {
    PineWitnessFill.original => original,
    PineWitnessFill.none => 0,
    PineWitnessFill.strong => math.min(255, original * 2 + 20),
  };
  final PineWitnessFibLevels levels;
  final PineWitnessAnchor? channelAnchor, fourthAnchor, fifthAnchor;
  final bool patternLabelsVisible, patternRatiosVisible, waveConnectorAccent;
  final List<PineWitnessAnchor> extraPathAnchors;
  final bool polyClosed;
  final int? _pathArrows;
  int get pathArrows => _pathArrows ?? (kind == PineWitnessDrawingKind.path ? PinePolylineGeometry.endArrow : 0);
  static const colors = <Color?>[
    null,
    Color(0xff407cec),
    Color(0xff2a986f),
    Color(0xffbf761a)
  ];
  Color paintColor(Color base) => palette >= 0 && palette < colors.length
      ? (colors[palette] ?? base)
      : base;

  PinePositionDistances? get positionDistances {
    final target = channelAnchor;
    if (!kind.isPosition || target == null ||
        (first.openUtcMs == last.openUtcMs && first.openUtcMs == target.openUtcMs)) {
      return null;
    }
    return PinePositionDistances.validate(kind, first.price, last.price, target.price);
  }

  bool hasLevel(int index) => levelMask & (1 << index) != 0;

  bool sameAnchorsAndStyle(PineWitnessTrend other) =>
      scenarioTarget == other.scenarioTarget &&
      PineFibResistanceGeometry.same(resistance, other.resistance) &&
      listEquals(freehandSamples, other.freehandSamples) &&
      _first == other._first &&
      _last == other._last &&
      plotTextAnchor?.fraction == other.plotTextAnchor?.fraction &&
      plotTextAnchor?.availableFromUtcMs == other.plotTextAnchor?.availableFromUtcMs &&
      channelAnchor == other.channelAnchor &&
      fourthAnchor == other.fourthAnchor && fifthAnchor == other.fifthAnchor &&
      patternLabelsVisible == other.patternLabelsVisible &&
      waveConnectorAccent == other.waveConnectorAccent &&
      patternRatiosVisible == other.patternRatiosVisible &&
      polyClosed == other.polyClosed && pathArrows == other.pathArrows &&
      listEquals(extraPathAnchors, other.extraPathAnchors) &&
      kind == other.kind &&
      strokeWidth == other.strokeWidth &&
      levelMask == other.levelMask &&
      identical(levels, other.levels) &&
      palette == other.palette &&
      positionLocked == other.positionLocked &&
      channelMidline == other.channelMidline &&
      channelExtendLeft == other.channelExtendLeft &&
      channelExtendRight == other.channelExtendRight &&
      regressionSource == other.regressionSource &&
      regressionUpper == other.regressionUpper && regressionLower == other.regressionLower &&
      anchoredVwapSource == other.anchoredVwapSource &&
      gannMask == other.gannMask &&
      fibReverse == other.fibReverse && fibGuide == other.fibGuide && fibPrices == other.fibPrices &&
      fill == other.fill && note == other.note && hidden == other.hidden &&
      objectName == other.objectName && groupName == other.groupName &&
      pattern == other.pattern;

  PineWitnessTrend copyWith({
    PineWitnessAnchor? first,
    PineWitnessAnchor? last,
    PinePlotTextAnchor? plotTextAnchor,
    PineScenarioTarget? scenarioTarget,
    ChartResistanceSettings? resistance,
    List<PineFreehandSample>? freehandSamples,
    double? strokeWidth,
    int? levelMask,
    PineWitnessFibLevels? levels,
    int? palette,
    PineWitnessLinePattern? pattern,
    bool? positionLocked,
    PineWitnessFill? fill,
    String? note,
    String? objectName,
    String? groupName,
    bool? hidden,
    bool? channelMidline,
    bool? channelExtendLeft,
    bool? channelExtendRight,
    PineRegressionSource? regressionSource,
    int? regressionUpper,
    int? regressionLower,
    bool? fibReverse,
    bool? fibGuide,
    bool? fibPrices,
    int? gannMask,
    PineAnchoredVwapSource? anchoredVwapSource,
    PineWitnessAnchor? channelAnchor,
    PineWitnessAnchor? fourthAnchor,
    PineWitnessAnchor? fifthAnchor,
    bool? patternLabelsVisible,
    bool? patternRatiosVisible,
    bool? waveConnectorAccent,
    PineWitnessDrawingKind? waveForm,
    List<PineWitnessAnchor>? extraPathAnchors,
    bool? polyClosed,
    int? pathArrows,
  }) {
    final form = waveForm ?? kind;
    if (form != kind && !kind.compatibleWaveForms.contains(form)) {
      throw ArgumentError.value(form, 'waveForm', 'Incompatible wave form');
    }
    return PineWitnessTrend(
        first ?? _first,
        last ?? _last,
        plotTextAnchor: plotTextAnchor ?? this.plotTextAnchor,
        scenarioTarget: scenarioTarget ?? this.scenarioTarget,
        resistance: resistance ?? this.resistance,
        freehandSamples: freehandSamples == null ? this.freehandSamples : List.unmodifiable(freehandSamples),
        kind: form,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        levelMask: levelMask ?? this.levelMask,
        levels: levels ?? this.levels,
        palette: palette ?? this.palette,
        pattern: pattern ?? this.pattern,
        positionLocked: positionLocked ?? this.positionLocked,
        fill: fill ?? this.fill,
        note: note ?? this.note,
        objectName: objectName ?? this.objectName,
        groupName: groupName ?? this.groupName,
        hidden: hidden ?? this.hidden,
        channelMidline: channelMidline ?? this.channelMidline,
        channelExtendLeft: channelExtendLeft ?? this.channelExtendLeft,
        channelExtendRight: channelExtendRight ?? this.channelExtendRight,
        regressionSource: regressionSource ?? this.regressionSource,
        regressionUpper: regressionUpper ?? this.regressionUpper,
        regressionLower: regressionLower ?? this.regressionLower,
        fibReverse: fibReverse ?? this.fibReverse,
        fibGuide: fibGuide ?? this.fibGuide,
        fibPrices: fibPrices ?? this.fibPrices,
        gannMask: gannMask ?? this.gannMask,
        anchoredVwapSource: anchoredVwapSource ?? this.anchoredVwapSource,
        channelAnchor: channelAnchor ?? this.channelAnchor,
        fourthAnchor: fourthAnchor ?? this.fourthAnchor,
        fifthAnchor: fifthAnchor ?? this.fifthAnchor,
        patternLabelsVisible: patternLabelsVisible ?? this.patternLabelsVisible,
        waveConnectorAccent: form.isWaveCombo &&
            (waveConnectorAccent ?? this.waveConnectorAccent),
        patternRatiosVisible: patternRatiosVisible ?? this.patternRatiosVisible,
        extraPathAnchors: extraPathAnchors == null ? this.extraPathAnchors : List.unmodifiable(extraPathAnchors),
        polyClosed: polyClosed ?? this.polyClosed, pathArrows: pathArrows ?? this.pathArrows,
      );
  }

  static bool hasArea(
    PineWitnessDrawingKind kind,
    PineWitnessAnchor first,
    PineWitnessAnchor last,
  ) =>
      switch (kind) {
        PineWitnessDrawingKind.horizontal => true,
        PineWitnessDrawingKind.positionScenario => first == last,
        PineWitnessDrawingKind.anchoredText => false,
        PineWitnessDrawingKind.brush || PineWitnessDrawingKind.highlighter => true,
        PineWitnessDrawingKind.elliottImpulse ||
        PineWitnessDrawingKind.elliottCorrection ||
        PineWitnessDrawingKind.elliottTriangle ||
        PineWitnessDrawingKind.elliottDoubleCombo ||
        PineWitnessDrawingKind.elliottTripleCombo => first.openUtcMs < last.openUtcMs,
        PineWitnessDrawingKind.longPosition => first.price > last.price,
        PineWitnessDrawingKind.shortPosition => first.price < last.price,
        PineWitnessDrawingKind.vertical ||
        PineWitnessDrawingKind.horizontalRay ||
        PineWitnessDrawingKind.crossLine ||
        PineWitnessDrawingKind.anchoredVwap ||
        PineWitnessDrawingKind.priceLabel ||
        PineWitnessDrawingKind.chartText ||
        PineWitnessDrawingKind.pin =>
          first == last,
        PineWitnessDrawingKind.channel ||
        PineWitnessDrawingKind.priceChannel ||
        PineWitnessDrawingKind.disjointChannel ||
        PineWitnessDrawingKind.flatChannel ||
        PineWitnessDrawingKind.regression ||
        PineWitnessDrawingKind.fibTimeZone ||
        PineWitnessDrawingKind.trendFibTime ||
        PineWitnessDrawingKind.timeRange => first.openUtcMs != last.openUtcMs,
        PineWitnessDrawingKind.priceRange => first.price != last.price,
        PineWitnessDrawingKind.signpost =>
          first.openUtcMs == last.openUtcMs && first.price != last.price,
        PineWitnessDrawingKind.rectangle ||
        PineWitnessDrawingKind.fibSpeedFan ||
        PineWitnessDrawingKind.fibSpeedArcs ||
        PineWitnessDrawingKind.ellipse ||
        PineWitnessDrawingKind.gannBox ||
        PineWitnessDrawingKind.gannFan ||
        PineWitnessDrawingKind.abcd ||
        PineWitnessDrawingKind.xabcd ||
        PineWitnessDrawingKind.cypher ||
        PineWitnessDrawingKind.fibExtension ||
        PineWitnessDrawingKind.fibonacci =>
          first.openUtcMs != last.openUtcMs && first.price != last.price,
        PineWitnessDrawingKind.trend ||
        PineWitnessDrawingKind.path ||
        PineWitnessDrawingKind.polyline ||
        PineWitnessDrawingKind.curve ||
        PineWitnessDrawingKind.doubleCurve ||
        PineWitnessDrawingKind.circle ||
        PineWitnessDrawingKind.priceNote ||
        PineWitnessDrawingKind.callout ||
        PineWitnessDrawingKind.rotatedRectangle ||
        PineWitnessDrawingKind.arrow ||
        PineWitnessDrawingKind.trendAngle ||
        PineWitnessDrawingKind.ray ||
        PineWitnessDrawingKind.triangle ||
        PineWitnessDrawingKind.extendedLine ||
        PineWitnessDrawingKind.measure =>
          first != last,
      };

  static const retracementLevels = <double>[0, .236, .382, .5, .618, .786, 1];

  // Compute in market-price space, then apply the actual scale transform.
  // Interpolating screen heights would silently change levels on a log axis.
  Iterable<({double ratio, double price, String name, Offset from, Offset to})>
      fibonacci(
    Offset a,
    Offset b,
    ChartPriceScale scale,
  ) sync* {
    for (var index = 0; index < levels.ratios.length; index++) {
      if (!hasLevel(index)) continue;
      final ratio = levels.ratios[index];
      final start = fibReverse ? last.price : first.price;
      final end = fibReverse ? first.price : last.price;
      final price = ratio == 0
          ? start
          : ratio == 1
              ? end
              : start * (1 - ratio) + end * ratio;
      final y = scale.y(price);
      if (y.isFinite) {
        yield (
          ratio: ratio,
          price: price,
          name: levels.names[index],
          from: Offset(math.min(a.dx, b.dx), y),
          to: Offset(math.max(a.dx, b.dx), y),
        );
      }
    }
  }

  double distanceTo(Offset p, Offset a, Offset b, {ChartPriceScale? scale}) {
    if (kind == PineWitnessDrawingKind.fibonacci && scale != null) {
      return fibonacci(a, b, scale).fold(
        double.infinity,
        (distance, level) =>
            math.min(distance, distanceToSegment(p, level.from, level.to)),
      );
    }
    if (kind != PineWitnessDrawingKind.rectangle) {
      return distanceToSegment(p, a, b);
    }
    final r = Rect.fromPoints(a, b);
    return [
      distanceToSegment(p, r.topLeft, r.topRight),
      distanceToSegment(p, r.topRight, r.bottomRight),
      distanceToSegment(p, r.bottomRight, r.bottomLeft),
      distanceToSegment(p, r.bottomLeft, r.topLeft),
    ].reduce(math.min);
  }

  /// Hit the drawn fill as well as visible edges. Interpolate the channel
  /// vertically in viewport space: its two projected rails are parallel
  /// even when the displayed price scale is logarithmic or inverted.
  bool hitBody(
    Offset p,
    Offset a,
    Offset b,
    ChartPriceScale scale, {
    ({Offset from, Offset to, Offset control})? parallel,
  }) {
    if (kind == PineWitnessDrawingKind.channel && parallel == null)
      return false;
    if (distanceTo(p, a, b, scale: scale) <= 10) return true;
    if (kind == PineWitnessDrawingKind.arrow &&
        pineArrowWings(a, b, strokeWidth).any(
          (wing) => distanceToSegment(p, wing.$1, wing.$2) <= 10,
        )) return true;
    if (kind == PineWitnessDrawingKind.rectangle && fillEnabled) {
      final box = Rect.fromPoints(a, b);
      return p.dx >= box.left &&
          p.dx <= box.right &&
          p.dy >= box.top &&
          p.dy <= box.bottom;
    }
    if (parallel != null) {
      if (distanceToSegment(p, parallel.from, parallel.to) <= 10) return true;
      if (!fillEnabled) return false;
      final dx = b.dx - a.dx;
      if (dx == 0) return false;
      final t = (p.dx - a.dx) / dx;
      if (t < 0 || t > 1) return false;
      final firstY = a.dy + t * (b.dy - a.dy);
      final offsetY = parallel.from.dy - a.dy;
      return p.dy >= firstY + math.min(0.0, offsetY) &&
          p.dy <= firstY + math.max(0.0, offsetY);
    }
    if (kind == PineWitnessDrawingKind.fibonacci && fillEnabled &&
        p.dx >= math.min(a.dx, b.dx) &&
        p.dx <= math.max(a.dx, b.dx)) {
      var low = double.infinity;
      var high = double.negativeInfinity;
      for (final level in fibonacci(a, b, scale)) {
        low = math.min(low, level.from.dy);
        high = math.max(high, level.from.dy);
      }
      return p.dy >= low && p.dy <= high;
    }
    return false;
  }

  List<Offset> controlPoints(Offset a, Offset b, Size plot, Offset? parallel) =>
      switch (kind) {
        PineWitnessDrawingKind.horizontal => [Offset(plot.width / 2, a.dy)],
        PineWitnessDrawingKind.vertical => [Offset(a.dx, plot.height / 2)],
        PineWitnessDrawingKind.horizontalRay ||
        PineWitnessDrawingKind.crossLine ||
        PineWitnessDrawingKind.anchoredVwap ||
        PineWitnessDrawingKind.priceLabel ||
        PineWitnessDrawingKind.pin ||
        PineWitnessDrawingKind.anchoredText => [a],
        _ => [a, b, if (parallel != null) parallel],
      };

  static ({int index, Offset position})? nearestVisibleHandle(
    Offset p,
    Size plot,
    List<Offset> controls,
  ) {
    final bounds = Offset.zero & plot;
    if (!bounds.contains(p)) return null;
    ({int index, Offset position})? result;
    var limit = 12.0 * 12.0;
    for (var index = 0; index < controls.length; index++) {
      final handle = controls[index];
      // Allow handles centered precisely on the painter's clip boundary.
      if (!handle.isFinite ||
          handle.dx < 0 ||
          handle.dy < 0 ||
          handle.dx > plot.width ||
          handle.dy > plot.height) continue;
      final distance = (handle - p).distanceSquared;
      if (distance > limit || distance == limit && result != null) continue;
      result = (index: index, position: handle);
      limit = distance;
    }
    return result;
  }

  static Offset draggedHandle(Offset handle, Offset origin, Offset focal) =>
      handle + (focal - origin);

  static double distanceToSegment(Offset p, Offset a, Offset b) {
    final d = b - a;
    final q = p - a;
    final norm = d.distanceSquared;
    if (norm == 0) return q.distance;
    final t = ((q.dx * d.dx + q.dy * d.dy) / norm).clamp(0.0, 1.0);
    return (p - (a + d * t)).distance;
  }

  static PineWitnessAnchor? pick(
    Offset point,
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot,
  ) {
    if (times.isEmpty ||
        !point.isFinite ||
        !(Offset.zero & plot).contains(point)) return null;
    final index = viewport.indexAt(
      x: point.dx,
      plotWidth: plot.width,
      candleCount: times.length,
    );
    final price = scale.price(point.dy);
    return index == null || !price.isFinite
        ? null
        : (openUtcMs: times[index], price: price);
  }

  static int? _indexOfTime(List<int> times, int openUtcMs) {
    int lo = 0, hi = times.length;
    while (lo < hi) {
      final m = (lo + hi) ~/ 2;
      if (times[m] < openUtcMs) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    return lo < times.length && times[lo] == openUtcMs ? lo : null;
  }

  /// Reports source price, elapsed UTC time, and revealed candle steps
  /// independently: a missing candle or market closure is not another bar.
  ({double delta, double? percent, int milliseconds, int bars})? measurement(
    List<int> revealedTimes,
  ) {
    if ((!kind.isRange && kind != PineWitnessDrawingKind.measure) ||
        !hasArea(kind, first, last)) return null;
    final from = _indexOfTime(revealedTimes, first.openUtcMs);
    final to = _indexOfTime(revealedTimes, last.openUtcMs);
    if (from == null || to == null) return null;
    final delta = last.price - first.price;
    if (!delta.isFinite) return null;
    final ratio = first.price == 0 ? null : delta / first.price.abs() * 100;
    return (
      delta: delta,
      percent: ratio?.isFinite == true ? ratio : null,
      milliseconds: last.openUtcMs - first.openUtcMs,
      bars: to - from,
    );
  }

  /// Range tool labels use only the original anchors and revealed UTC grid.
  String? rangeLabel(List<int> revealedTimes, {required bool arabic}) {
    if (!kind.isRange) return null;
    final data = measurement(revealedTimes);
    if (data == null) return null;
    String signed(String text, bool positive) => positive ? '+$text' : text;
    if (kind == PineWitnessDrawingKind.priceRange) {
      final price = signed(data.delta.toStringAsPrecision(6), data.delta > 0);
      final ratio = data.percent;
      if (ratio == null) return 'Δ $price';
      final pct = signed(ratio.toStringAsFixed(2), ratio > 0);
      return 'Δ $price ($pct%)';
    }
    final bars = signed(data.bars.toString(), data.bars > 0);
    final ms = data.milliseconds;
    final minutes = (ms / 60000).toStringAsFixed(1);
    final duration = ms % 60000 == 0
        ? signed(minutes, ms > 0)
        : signed((ms / 1000).toStringAsFixed(ms % 1000 == 0 ? 0 : 3), ms > 0);
    final unit = ms % 60000 == 0 ? (arabic ? 'د' : 'min') : (arabic ? 'ث' : 's');
    final candle = arabic ? 'شمعة' : (data.bars.abs() == 1 ? 'bar' : 'bars');
    return '$bars $candle · $duration $unit';
  }

  /// Shift every anchor by the same revealed bar count and screen Y delta.
  /// Using the inverse price scale preserves the shape on a logarithmic axis.
  PineWitnessTrend? translated(
    List<int> times,
    ChartPriceScale scale, {
    required int barDelta,
    required double verticalPixels,
  }) {
    if (!verticalPixels.isFinite) return null;
    if (kind.isFreehand) {
      final samples = PineFreehandGeometry.moved(
          freehandSamples, times, scale, barDelta.toDouble(), verticalPixels);
      return samples == null ? null : copyWith(first: samples.first.anchor,
          last: samples.last.anchor, freehandSamples: samples);
    }
    final shift = kind == PineWitnessDrawingKind.horizontal ? 0 : barDelta;
    PineWitnessAnchor? move(PineWitnessAnchor anchor) {
      final i = _indexOfTime(times, anchor.openUtcMs);
      if (i == null || i + shift < 0 || i + shift >= times.length) return null;
      if (kind == PineWitnessDrawingKind.vertical || kind == PineWitnessDrawingKind.regression ||
          kind == PineWitnessDrawingKind.anchoredVwap) {
        return (openUtcMs: times[i + shift], price: anchor.price);
      }
      final y = scale.y(anchor.price);
      final price =
          verticalPixels == 0 ? anchor.price : scale.price(y + verticalPixels);
      return y.isFinite && price.isFinite
          ? (openUtcMs: times[i + shift], price: price)
          : null;
    }

    final a = move(first);
    if (kind == PineWitnessDrawingKind.positionScenario) {
      final target = scenarioTarget;
      if (a == null || target == null) return null;
      final price = verticalPixels == 0 ? target.price :
          scale.price(scale.y(target.price) + verticalPixels);
      final shifted = (slots: target.slots, price: price);
      return PinePositionScenario.valid(shifted)
          ? copyWith(first: a, last: a, scenarioTarget: shifted) : null;
    }
    final b = move(last);
    final original = channelAnchor;
    final c = original == null ? null : move(original);
    final d = fourthAnchor == null ? null : move(fourthAnchor!);
    final e = fifthAnchor == null ? null : move(fifthAnchor!);
    if (a == null ||
        b == null ||
        (original != null && c == null) ||
        (fourthAnchor != null && d == null) ||
        (fifthAnchor != null && e == null) ||
        !hasArea(kind, a, b)) return null;
    final extra = <PineWitnessAnchor>[];
    for (final vertex in extraPathAnchors) {
      final moved = move(vertex);
      if (moved == null) return null;
      extra.add(moved);
    }
    final moved = copyWith(first: a, last: b, channelAnchor: c, fourthAnchor: d, fifthAnchor: e,
        extraPathAnchors: extra);
    if (kind.isChain && !PinePolylineGeometry.valid(kind, PinePolylineGeometry.anchors(moved),
        closed: moved.polyClosed, arrows: moved.pathArrows)) return null;
    if (kind.isWave && !PineWaveGeometry.valid(kind, PineWaveGeometry.anchors(moved))) return null;
    return kind.isHarmonic && !PineHarmonicGeometry.valid(kind, PineHarmonicGeometry.anchors(moved))
        ? null : moved;
  }

  static Offset? project(
    PineWitnessAnchor anchor,
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot,
  ) {
    final index = _indexOfTime(times, anchor.openUtcMs);
    if (index == null) return null;
    final point = Offset(
      viewport.chartX(
        index: index,
        plotWidth: plot.width,
        candleCount: times.length,
      ),
      scale.y(anchor.price),
    );
    return point.isFinite ? point : null;
  }

  /// Offset is measured in chart coordinates so the two rails are parallel
  /// on either scale. Every participating time must be inside the revealed feed.
  ({Offset from, Offset to, Offset control})? channelProjection(
    List<int> times,
    ChartViewport view,
    ChartPriceScale scale,
    Size plot,
  ) {
    final anchor = channelAnchor;
    if (kind != PineWitnessDrawingKind.channel || anchor == null) return null;
    final a = project(first, times, view, scale, plot);
    final b = project(last, times, view, scale, plot);
    final c = project(anchor, times, view, scale, plot);
    if (a == null || b == null || c == null || a.dx == b.dx) return null;
    return _channelRails(a, b, c);
  }

  static PineWitnessChannelRails? _channelRails(Offset a, Offset b, Offset c) {
    if (a.dx == b.dx) return null;
    final offset =
        c.dy - (a.dy + (b.dy - a.dy) * (c.dx - a.dx) / (b.dx - a.dx));
    if (!offset.isFinite || offset.abs() < 0.5) return null;
    return (
      from: a.translate(0, offset),
      to: b.translate(0, offset),
      control: c
    );
  }

  (Offset, Offset)? _singleAnchorSegment(
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot,
  ) {
    if (first != last &&
        (kind != PineWitnessDrawingKind.horizontal ||
            project(last, times, viewport, scale, plot) == null)) return null;
    if (kind == PineWitnessDrawingKind.vertical) {
      final index = _indexOfTime(times, first.openUtcMs);
      if (index == null) return null;
      final x = viewport.chartX(
          index: index, plotWidth: plot.width, candleCount: times.length);
      if (!x.isFinite || x < 0 || x >= plot.width) return null;
      return (Offset(x, 0), Offset(x, plot.height));
    }
    final a = project(first, times, viewport, scale, plot);
    if (a == null) return null;
    if (kind == PineWitnessDrawingKind.crossLine) return (a, a);
    if (kind == PineWitnessDrawingKind.horizontalRay) {
      if (a.dx >= plot.width || a.dy < 0 || a.dy >= plot.height) return null;
      return (a, Offset(plot.width, a.dy));
    }
    return (Offset(0, a.dy), Offset(plot.width, a.dy));
  }

  (Offset, Offset)? endpoints(
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot, {
    List<TradeCandle>? rawCandles,
  }) {
    if (kind == PineWitnessDrawingKind.triangle ||
        kind.isCurved ||
        kind.isFreehand ||
        kind.isWave ||
        kind == PineWitnessDrawingKind.positionScenario ||
        kind.isFibResistance ||
        kind.isChain ||
        kind.isPriceAnnotation ||
        kind.isOrientedShape ||
        kind.isHarmonic ||
        kind.isGann ||
        kind.isFibTime ||
        kind == PineWitnessDrawingKind.fibExtension ||
        kind == PineWitnessDrawingKind.anchoredVwap || kind.isPosition ||
        kind.isRawChannel ||
        kind == PineWitnessDrawingKind.regression) {
      final shape = PineWitnessDrawingProjection.project(
          this, times, viewport, scale, plot, rawCandles: rawCandles);
      return shape == null ? null : (shape.first, shape.last);
    }
    if (kind.singleAnchor) {
      return _singleAnchorSegment(times, viewport, scale, plot);
    }
    final a = project(first, times, viewport, scale, plot);
    final b = project(last, times, viewport, scale, plot);
    // Hide the whole annotation if either endpoint is not in the revealed
    // history. Never substitute the last bar or extrapolate a future endpoint.
    if (a == null ||
        b == null ||
        (kind == PineWitnessDrawingKind.channel &&
            channelProjection(times, viewport, scale, plot) == null))
      return null;
    return (a, b);
  }
}

typedef PineWitnessChannelRails = ({Offset from, Offset to, Offset control});

/// The same positions drive painting, hit testing and controls. Resolve
/// channel anchors once rather than projecting the first two a second time.
final class PineWitnessDrawingProjection {
  const PineWitnessDrawingProjection._(this.first, this.last, this.parallel,
      {this.vertex, this.priceChannel, this.regression, this.fibExtension,
       this.vwapFit, this.anchoredVwap, this.position, this.fibTime, this.gann, this.harmonic, this.orientedShape, this.annotation, this.chain, this.curved, this.freehand, this.wave, this.scenario, this.resistance});

  final Offset first, last;
  final PineWitnessChannelRails? parallel;
  final Offset? vertex;
  final PinePriceChannelGeometry? priceChannel;
  final PineRegressionTrendFit? regression;
  final PineFibExtensionGeometry? fibExtension;
  final PineFibTimeGeometry? fibTime;
  final PineGannGeometry? gann;
  final PineHarmonicGeometry? harmonic;
  final PineOrientedShape? orientedShape;
  final PinePriceAnnotationGeometry? annotation;
  final PinePolylineGeometry? chain;
  final PineCurvedGeometry? curved;
  final PineFreehandGeometry? freehand;
  final PineWaveGeometry? wave;
  final PinePositionScenario? scenario;
  final PineFibResistanceGeometry? resistance;
  final PineAnchoredVwapFit? vwapFit;
  final PineAnchoredVwapGeometry? anchoredVwap;
  final PinePositionGeometry? position;
  Offset? get control => vertex ?? parallel?.control;
  Rect get ellipseBounds => Rect.fromPoints(first, last);

  /// The secondary dimension is only a display gutter, not a new anchor.
  Rect rangeBounds(PineWitnessDrawingKind kind) {
    final box = Rect.fromPoints(first, last);
    if (kind == PineWitnessDrawingKind.priceRange && box.width < 24) {
      return Rect.fromCenter(center: box.center, width: 24, height: box.height);
    }
    if (kind == PineWitnessDrawingKind.timeRange && box.height < 24) {
      return Rect.fromCenter(center: box.center, width: box.width, height: 24);
    }
    return box;
  }

  (Offset, Offset) rangeArrow(PineWitnessDrawingKind kind) {
    final box = rangeBounds(kind);
    if (kind == PineWitnessDrawingKind.priceRange) {
      return (Offset(box.center.dx, first.dy), Offset(box.center.dx, last.dy));
    }
    return (Offset(first.dx, box.center.dy), Offset(last.dx, box.center.dy));
  }

  bool hitRange(PineWitnessDrawingKind kind, Offset point, bool interior) {
    final box = rangeBounds(kind);
    final (a, b) = rangeArrow(kind);
    if (PineWitnessTrend.distanceToSegment(point, a, b) <= 4) return true;
    return box.inflate(4).contains(point) &&
        (interior || box.width <= 8 || box.height <= 8 ||
            !box.deflate(4).contains(point));
  }

  static double _side(Offset a, Offset b, Offset p) {
    final edge = b - a;
    final point = p - a;
    return edge.dx * point.dy - edge.dy * point.dx;
  }

  bool hitFilledShape(PineWitnessDrawingKind kind, Offset point, {bool interior = true}) {
    if (kind == PineWitnessDrawingKind.ellipse) {
      final bounds = ellipseBounds;
      if (bounds.isEmpty) return false;
      final d = point - bounds.center;
      final x = d.dx / (bounds.width / 2 + 4);
      final y = d.dy / (bounds.height / 2 + 4);
      if (x * x + y * y > 1) return false;
      if (interior || bounds.width <= 8 || bounds.height <= 8) return true;
      final innerX = d.dx / (bounds.width / 2 - 4);
      final innerY = d.dy / (bounds.height / 2 - 4);
      return innerX * innerX + innerY * innerY >= 1;
    }
    if (kind != PineWitnessDrawingKind.triangle || vertex == null) return false;
    final c = vertex!;
    final a = _side(first, last, point);
    final b = _side(last, c, point);
    final d = _side(c, first, point);
    if (interior && ((a >= 0 && b >= 0 && d >= 0) ||
        (a <= 0 && b <= 0 && d <= 0))) return true;
    return PineWitnessTrend.distanceToSegment(point, first, last) <= 4 ||
        PineWitnessTrend.distanceToSegment(point, last, c) <= 4 ||
        PineWitnessTrend.distanceToSegment(point, c, first) <= 4;
  }

  /// Labels may be edge-clamped only while their geometry touches the plot.
  /// Otherwise an offscreen drawing leaves a phantom label at the clip edge.
  /// Visible finite strokes for the three construction-line tools. The
  /// original anchors stay separate so clipping cannot invent edit handles.
  Iterable<(Offset, Offset)> strokes(
      PineWitnessDrawingKind kind, Size plot) sync* {
    if (!kind.usesProjectedStroke ||
        !plot.isFinite || plot.width <= 0 || plot.height <= 0) return;
    if (kind == PineWitnessDrawingKind.crossLine) {
      if (first.dy >= 0 && first.dy < plot.height) {
        yield (Offset(0, first.dy), Offset(plot.width, first.dy));
      }
      if (first.dx >= 0 && first.dx < plot.width) {
        yield (Offset(first.dx, 0), Offset(first.dx, plot.height));
      }
      return;
    }
    final delta = last - first;
    if (!delta.isFinite || delta == Offset.zero) return;
    var low = kind == PineWitnessDrawingKind.ray ? 0.0 : double.negativeInfinity;
    var high = double.infinity;
    bool clip(double start, double step, double size) {
      if (step == 0) return start >= 0 && start < size;
      final near = -start / step;
      final far = (size - start) / step;
      low = math.max(low, math.min(near, far));
      high = math.min(high, math.max(near, far));
      return low < high;
    }

    if (!clip(first.dx, delta.dx, plot.width) ||
        !clip(first.dy, delta.dy, plot.height) ||
        !low.isFinite || !high.isFinite) return;
    final a = first + delta * low;
    final b = first + delta * high;
    if (a.isFinite && b.isFinite && a != b) yield (a, b);
  }

  static bool hasVisibleExtent(Offset a, Offset b, Size plot) =>
      a.isFinite &&
      b.isFinite &&
      math.max(a.dx, b.dx) >= 0 &&
      math.min(a.dx, b.dx) < plot.width &&
      math.max(a.dy, b.dy) >= 0 &&
      math.min(a.dy, b.dy) < plot.height;

  static PineWitnessDrawingProjection? _legacy(
    PineWitnessTrend drawing,
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot, {
    List<TradeCandle>? rawCandles,
    int? vwapIntervalMs,
  }) {
    if (drawing.kind == PineWitnessDrawingKind.triangle ||
        drawing.kind.isCurved ||
        drawing.kind.isFreehand ||
        drawing.kind.isWave ||
        drawing.kind == PineWitnessDrawingKind.positionScenario ||
        drawing.kind.isFibResistance ||
        drawing.kind.isChain ||
        drawing.kind.isPriceAnnotation ||
        drawing.kind.isOrientedShape ||
        drawing.kind.isHarmonic ||
        drawing.kind.isGann ||
        drawing.kind.isFibTime ||
        drawing.kind == PineWitnessDrawingKind.fibExtension ||
        drawing.kind == PineWitnessDrawingKind.anchoredVwap || drawing.kind.isPosition ||
        drawing.kind.isRawChannel ||
        drawing.kind == PineWitnessDrawingKind.regression) {
      return project(drawing, times, viewport, scale, plot,
          rawCandles: rawCandles, vwapIntervalMs: vwapIntervalMs);
    }
    final endpoints = drawing.endpoints(times, viewport, scale, plot);
    if (endpoints == null) return null;
    return PineWitnessDrawingProjection._(endpoints.$1, endpoints.$2,
        drawing.channelProjection(times, viewport, scale, plot));
  }

  static PineWitnessDrawingProjection? project(
    PineWitnessTrend drawing,
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot, {
    List<TradeCandle>? rawCandles,
    PineRegressionTrendFit? fit,
    PineAnchoredVwapFit? anchoredFit,
    int? vwapIntervalMs,
  }) {
    if (drawing.kind.isFibResistance) {
      final model = PineFibResistanceGeometry.project(drawing, times, viewport, scale, plot);
      final a = PineWitnessTrend.project(drawing.first, times, viewport, scale, plot);
      final b = PineWitnessTrend.project(drawing.last, times, viewport, scale, plot);
      return model == null || a == null || b == null ? null :
          PineWitnessDrawingProjection._(a, b, null, resistance: model);
    }
    if (drawing.kind == PineWitnessDrawingKind.positionScenario) {
      final scenario = PinePositionScenario.project(drawing, times, viewport, scale, plot);
      return scenario == null ? null : PineWitnessDrawingProjection._(
          scenario.source, scenario.destination, null, scenario: scenario);
    }
    if (drawing.kind.isWave) {
      final wave = PineWaveGeometry.project(drawing, times, viewport, scale, plot);
      return wave == null ? null : PineWitnessDrawingProjection._(
          wave.points.first, wave.points.last, null, wave: wave);
    }
    if (drawing.kind.isFreehand) {
      final stroke = PineFreehandGeometry.project(
          drawing.freehandSamples, times, viewport, scale, plot);
      return stroke == null ? null : PineWitnessDrawingProjection._(
          stroke.points.first, stroke.points.last, null, freehand: stroke);
    }
    if (drawing.kind == PineWitnessDrawingKind.anchoredText) {
      final anchor = drawing.plotTextAnchor;
      if (anchor == null || !anchor.revealed(times) || plot.isEmpty || !plot.isFinite) return null;
      final at = anchor.project(plot);
      return PineWitnessDrawingProjection._(at, at, null,
          annotation: PinePriceAnnotationGeometry(at, at, Offset.zero & plot, hasLeader: false));
    }
    if (drawing.kind == PineWitnessDrawingKind.anchoredVwap) {
      final model = anchoredFit ?? (rawCandles == null ? null :
          PineAnchoredVwapFit.compute(drawing, times, rawCandles,
              intervalMs: vwapIntervalMs));
      if (model == null || model.value == null) return null;
      final control = Offset(viewport.chartX(index: model.anchor, plotWidth: plot.width,
          candleCount: times.length), scale.y(model.anchorPrice));
      if (!control.isFinite) return null;
      final geometry = model.geometry(viewport, times.length, scale, plot);
      return PineWitnessDrawingProjection._(control, control, null,
          vwapFit: model, anchoredVwap: geometry);
    }
    if (drawing.kind == PineWitnessDrawingKind.regression) {
      final model = fit ?? (rawCandles == null ? null :
          PineRegressionTrendFit.compute(drawing, times, rawCandles));
      if (model == null) return null;
      final old = PineWitnessTrend._indexOfTime(times, drawing.first.openUtcMs);
      final newer = PineWitnessTrend._indexOfTime(times, drawing.last.openUtcMs);
      if (old == null || newer == null || old == newer ||
          math.min(old, newer) != model.startIndex ||
          math.max(old, newer) != model.endIndex) return null;
      Offset at(int i) => Offset(viewport.chartX(index: i, plotWidth: plot.width,
          candleCount: times.length), scale.y(model.priceAt(i.toDouble())));
      final a = at(old), b = at(newer);
      if (!a.isFinite || !b.isFinite) return null;
      return PineWitnessDrawingProjection._(a, b, null, regression: model,
        priceChannel: model.geometry(drawing, a, b, scale, plot));
    }
    if (drawing.kind.singleAnchor && !drawing.kind.isPriceAnnotation) {
      final segment = drawing._singleAnchorSegment(times, viewport, scale, plot);
      return segment == null
          ? null
          : PineWitnessDrawingProjection._(segment.$1, segment.$2, null);
    }
    Offset? point(PineWitnessAnchor anchor) =>
        PineWitnessTrend.project(anchor, times, viewport, scale, plot);
    final a = point(drawing.first);
    if (a == null) return null;
    final b = drawing.last == drawing.first ? a : point(drawing.last);
    if (b == null) return null;
    if (drawing.kind.isPosition) {
      final target = drawing.channelAnchor;
      final distances = drawing.positionDistances;
      if (target == null || distances == null ||
          (scale.usesLogarithmic &&
            [distances.entry, distances.stop, distances.target].any((price) => price <= 0))) {
        return null;
      }
      final c = point(target);
      if (c == null) return null;
      return PineWitnessDrawingProjection._(a, b, null, vertex: c,
          position: PinePositionGeometry(distances, a, b, c));
    }
    if (drawing.kind.isCurved) {
      final value = PineCurvedGeometry.project(drawing, times, viewport, scale, plot);
      return value == null ? null : PineWitnessDrawingProjection._(a, b, null, curved: value);
    }
    if (drawing.kind.isChain) {
      final value = PinePolylineGeometry.project(drawing, times, viewport, scale, plot);
      return value == null ? null : PineWitnessDrawingProjection._(a, b, null, chain: value);
    }
    if (drawing.kind.isPriceAnnotation) {
      final firstX = viewport.chartX(index: 0, candleCount: times.length, plotWidth: plot.width);
      final lastX = viewport.chartX(index: times.length - 1,
          candleCount: times.length, plotWidth: plot.width);
      final clip = (Offset.zero & plot).intersect(Rect.fromLTRB(firstX, 0, lastX, plot.height));
      if (drawing.kind == PineWitnessDrawingKind.signpost &&
          !PineWitnessTrend.hasArea(drawing.kind, drawing.first, drawing.last)) return null;
      final annotation = drawing.kind == PineWitnessDrawingKind.chartText
          ? PinePriceAnnotationGeometry(a, a, clip, hasLeader: false)
          : drawing.kind.singleAnchor
          ? PinePriceAnnotationGeometry.atPoint(a, clip)
          : PinePriceAnnotationGeometry(a, b, clip);
      return annotation == null ? null :
          PineWitnessDrawingProjection._(a, b, null, annotation: annotation);
    }
    if (drawing.kind.isOrientedShape) {
      final firstX = viewport.chartX(index: 0, candleCount: times.length, plotWidth: plot.width);
      final lastX = viewport.chartX(index: times.length - 1,
          candleCount: times.length, plotWidth: plot.width);
      final clip = (Offset.zero & plot).intersect(Rect.fromLTRB(firstX, 0, lastX, plot.height));
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      final value = drawing.kind == PineWitnessDrawingKind.circle
          ? PineOrientedShape.circle(a, b, clip)
          : c == null ? null : PineOrientedShape.rectangle(a, b, c, clip);
      return value == null ? null : PineWitnessDrawingProjection._(
          a, b, null, vertex: c, orientedShape: value);
    }
    if (drawing.kind.isHarmonic) {
      final value = PineHarmonicGeometry.project(drawing, times, viewport, scale, plot);
      return value == null ? null : PineWitnessDrawingProjection._(a, b, null, harmonic: value);
    }
    if (drawing.kind.isGann) {
      final geometry = PineGannGeometry.project(drawing, a, b, times, viewport, scale, plot);
      return geometry == null ? null : PineWitnessDrawingProjection._(a, b, null, gann: geometry);
    }
    if (drawing.kind.isFibTime) {
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      if (drawing.kind == PineWitnessDrawingKind.trendFibTime && c == null) return null;
      final model = PineFibTimeGeometry.project(drawing, a, b, times, viewport, plot);
      return model == null ? null : PineWitnessDrawingProjection._(
          a, b, null, vertex: c, fibTime: model);
    }
    if (drawing.kind == PineWitnessDrawingKind.fibExtension) {
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      if (c == null || !PineWitnessTrend.hasArea(drawing.kind, drawing.first, drawing.last)) return null;
      final right = viewport.chartX(
          index: times.length - 1, plotWidth: plot.width, candleCount: times.length);
      return PineWitnessDrawingProjection._(a, b, null, vertex: c,
          fibExtension: PineFibExtensionGeometry.project(drawing, a, b, c, right, scale));
    }
    if (drawing.kind == PineWitnessDrawingKind.triangle) {
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      if (c == null) return null;
      final area = _side(a, b, c).abs();
      if (!area.isFinite || area < 0.01) return null;
      return PineWitnessDrawingProjection._(a, b, null, vertex: c);
    }
    if (drawing.kind.isRawChannel) {
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      if (c == null || times.isEmpty) return null;
      final raw = PinePriceChannelGeometry.project(drawing, a, b, c,
        viewport.chartX(index: 0, plotWidth: plot.width, candleCount: times.length),
        viewport.chartX(index: times.length - 1, plotWidth: plot.width,
            candleCount: times.length),
        scale, plot);
      return raw == null ? null : PineWitnessDrawingProjection._(a, b, null,
          vertex: c, priceChannel: raw);
    }
    if (drawing.kind == PineWitnessDrawingKind.channel) {
      final anchor = drawing.channelAnchor;
      final c = anchor == null ? null : point(anchor);
      final rails = c == null ? null : PineWitnessTrend._channelRails(a, b, c);
      if (rails == null) return null;
      return PineWitnessDrawingProjection._(a, b, rails);
    }
    return PineWitnessDrawingProjection._(a, b, null);
  }
}

/// One immutable Preview layout; never caches across a change in revealed
/// candles, viewport, scale or dimensions. Old edits not in the current
/// drawing list are not retained. A null projection is also cached, so
/// unavailable/future anchors cannot be substituted at a later hit test.
final class PineWitnessDrawingLayout {
  PineWitnessDrawingLayout._(
      this._drawings, this._times, this._viewport, this._scale, this._size,
      this._rawCandles, this._allowVwap, this._vwapIntervalMs) {
    _geometry = Map<PineWitnessTrend, PineWitnessDrawingProjection?>.identity();
  }

  final List<PineWitnessTrend> _drawings;
  final List<int> _times;
  final ChartViewport _viewport;
  final ChartPriceScale _scale;
  final Size _size;
  final List<TradeCandle>? _rawCandles;
  final bool _allowVwap;
  final int? _vwapIntervalMs;
  final _vwap = <(int, PineAnchoredVwapSource), PineAnchoredVwapFit?>{};
  PineAnchoredVwapFit? anchoredVwapFor(PineWitnessTrend drawing) =>
      _vwap[(drawing.first.openUtcMs, drawing.anchoredVwapSource)];
  final _fit = <(int, int, PineRegressionSource), PineRegressionTrendFit?>{};
  late final Map<PineWitnessTrend, PineWitnessDrawingProjection?> _geometry;

  bool matches(List<int> times, ChartViewport viewport, ChartPriceScale scale,
          Size size) =>
      identical(times, _times) &&
      viewport == _viewport &&
      scale == _scale &&
      size == _size;

  bool contains(PineWitnessTrend drawing) => _geometry.containsKey(drawing);

  PineWitnessDrawingProjection? forDrawing(PineWitnessTrend drawing) =>
      _geometry[drawing];

  static PineWitnessDrawingLayout build(
      List<PineWitnessTrend> drawings, List<int> times, ChartViewport viewport,
      ChartPriceScale scale, Size size,
      {PineWitnessDrawingLayout? previous, List<TradeCandle>? rawCandles,
       bool allowVwap = false, int? vwapIntervalMs}) {
    final prior = previous?._allowVwap == allowVwap &&
        previous?._vwapIntervalMs == vwapIntervalMs &&
        identical(previous?._rawCandles, rawCandles) &&
        previous?.matches(times, viewport, scale, size) == true
        ? previous
        : null;
    if (prior != null && identical(prior._drawings, drawings)) return prior;
    final result = PineWitnessDrawingLayout._(
        drawings, times, viewport, scale, size, rawCandles, allowVwap,
        vwapIntervalMs);
    final reuseFits = identical(previous?._times, times) &&
        identical(previous?._rawCandles, rawCandles);
    for (final drawing in drawings) {
      if (drawing.hidden) continue;
      if (drawing.kind == PineWitnessDrawingKind.anchoredVwap) {
        if (!allowVwap || rawCandles == null) continue;
        final key = (drawing.first.openUtcMs, drawing.anchoredVwapSource);
        final model = result._vwap.putIfAbsent(key, () =>
            reuseFits && previous!._vwapIntervalMs == vwapIntervalMs &&
                previous._vwap.containsKey(key) ? previous._vwap[key]
            : PineAnchoredVwapFit.compute(drawing, times, rawCandles,
              intervalMs: vwapIntervalMs));
        result._geometry[drawing] = model?.value == null ? null
            : PineWitnessDrawingProjection.project(drawing, times, viewport, scale, size,
                anchoredFit: model);
      } else if (drawing.kind == PineWitnessDrawingKind.regression && rawCandles != null) {
        final access = (drawing.first.openUtcMs, drawing.last.openUtcMs,
            drawing.regressionSource);
        final model = result._fit.putIfAbsent(access, () =>
          reuseFits && previous!._fit.containsKey(access) ? previous._fit[access]
              : PineRegressionTrendFit.compute(drawing, times, rawCandles));
        result._geometry[drawing] = model == null ? null
            : PineWitnessDrawingProjection.project(drawing, times, viewport, scale, size,
                fit: model);
      } else {
        result._geometry[drawing] = prior?.contains(drawing) == true
            ? prior!.forDrawing(drawing)
            : PineWitnessDrawingProjection.project(drawing, times, viewport, scale, size);
      }
    }
    return result;
  }
}

final class _TrendPainter extends CustomPainter {
  const _TrendPainter(
    this.lines,
    this.pending,
    this.times,
    this.viewport,
    this.scale,
    this.plot,
    this.color, {
    this.pendingSecond,
    this.pendingPattern = const [],
    this.freehandDraft = const [],
    this.freehandKind = PineWitnessDrawingKind.brush,
    this.noteDirection = TextDirection.ltr,
    this.noteStyle,
    this.annotationDigits,
    this.legendBand = 0,
    this.openPin,
    this.onPinAction,
    this.selected,
    this.layout,
  });
  final PineWitnessDrawingLayout? layout;
  final List<PineWitnessTrend> lines;
  final PineWitnessAnchor? pending, pendingSecond;
  final List<PineWitnessAnchor> pendingPattern;
  final List<PineFreehandSample> freehandDraft;
  final PineWitnessDrawingKind freehandKind;
  final List<int> times;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final Size plot;
  final Color color;
  final int? selected;
  final TextDirection noteDirection;
  final TextStyle? noteStyle;
  final int? annotationDigits;
  final double legendBand;
  final PineWitnessTrend? openPin;
  final ValueChanged<PineWitnessTrend>? onPinAction;

  void _label(Canvas canvas, String text, Offset place, {int lines = 1, TextDirection direction = TextDirection.ltr,
        TextStyle? baseStyle, List<Rect>? occupied, Rect? drawingClip}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: (baseStyle ?? const TextStyle()).copyWith(color: color, fontSize: 10),
      ),
      textDirection: direction,
      maxLines: lines,
      ellipsis: legendBand > 0 || lines > 1 ? '…' : null,
    )..layout(maxWidth: legendBand > 0
        ? math.max(0.0, (drawingClip?.width ?? plot.width) - 2) : plot.width);
    try {
      final Offset origin;
      if (legendBand > 0) {
        final limits = (Offset.zero & plot).intersect(drawingClip ?? (Offset.zero & plot));
        final placed = PineDrawingLabelPlacement.place(
            preferred: place - const Offset(1, 1),
            measured: Size(painter.width + 2, painter.height + 2),
            clip: limits, legendBand: legendBand, occupied: occupied ?? const []);
        if (placed == null) return;
        occupied?.add(placed);
        origin = placed.topLeft + const Offset(1, 1);
      } else {
        final x = place.dx.clamp(0.0, math.max(0.0, plot.width - painter.width));
        final y = place.dy.clamp(0.0, math.max(0.0, plot.height - painter.height));
        origin = Offset(x.toDouble(), y.toDouble());
      }
      canvas.drawRect(
        (origin & painter.size).inflate(1),
        Paint()
          ..color = Color.alphaBlend(
            color.withAlpha(20),
            color.computeLuminance() > .32
                ? const Color(0xff141821)
                : const Color(0xfffafafa),
          ),
      );
      painter.paint(canvas, origin);
    } finally {
      painter.dispose();
    }
  }

  void _stroke(Canvas canvas, Offset a, Offset b, Paint ink,
      PineWitnessLinePattern pattern, {double phase = 0}) {
    if (pattern == PineWitnessLinePattern.solid) {
      canvas.drawLine(a, b, ink);
      return;
    }
    final d = b - a;
    final length = d.distance;
    if (!length.isFinite || length == 0) return;
    final unit = d / length;
    // Clip the sampling interval, not just the canvas. Long off-screen lines
    // should cost at most one viewport's worth of dashes.
    var begin = 0.0, end = length;
    bool clip(double start, double direction, double limit) {
      final low = -ink.strokeWidth, high = limit + ink.strokeWidth;
      if (direction == 0) return start >= low && start <= high;
      final p = (low - start) / direction;
      final q = (high - start) / direction;
      begin = math.max(begin, math.min(p, q));
      end = math.min(end, math.max(p, q));
      return begin <= end;
    }

    if (!clip(a.dx, unit.dx, plot.width) || !clip(a.dy, unit.dy, plot.height))
      return;
    final dotted = pattern == PineWitnessLinePattern.dotted;
    final step = dotted ? 6.0 : 11.0;
    if (!begin.isFinite || !end.isFinite) return;
    final start = ((begin + phase) / step).floorToDouble() * step - phase;
    // Bounded even if huge offscreen coordinates round adjacent dash positions
    // to the same floating-point value.
    final limit =
        ((plot.longestSide * 2 + ink.strokeWidth * 4) / step).ceil() + 2;
    for (var i = 0; i < limit; i++) {
      final at = start + i * step;
      if (at > end) break;
      if (dotted) {
        if (at >= begin) {
          canvas.drawCircle(a + unit * at, ink.strokeWidth / 2, ink);
        }
      } else {
        final lead = math.max(at, begin), tail = math.min(at + 7, end);
        if (lead < tail) canvas.drawLine(a + unit * lead, a + unit * tail, ink);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final occupied = <Rect>[];
    final queued = <({String text, Offset anchor, int lines,
        TextDirection direction, TextStyle? style, Rect? clip})>[];
    void labelAt(String text, Offset anchor, {int lines = 1,
        TextDirection direction = TextDirection.ltr, TextStyle? baseStyle, Rect? clip}) {
      if (legendBand > 0) {
        // Paint text only after all interactive card geometry is known.
        // Cards must keep the same paint, selection and accessibility rects.
        queued.add((text: text, anchor: anchor, lines: lines,
            direction: direction, style: baseStyle, clip: clip));
      } else {
        _label(canvas, text, anchor, lines: lines, direction: direction,
            baseStyle: baseStyle);
      }
    }
    canvas.save();
    canvas.clipRect(Offset.zero & plot);
    final ink = Paint()
      ..color = color
      ..strokeWidth = 2;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.hidden) continue;
      final projected = layout == null
          ? PineWitnessDrawingProjection._legacy(line, times, viewport, scale, plot)
          : layout!.forDrawing(line);
      if (projected != null) {
        final a = projected.first;
        final b = projected.last;
        final drawingColor = lines[i].paintColor(color);
        ink
          ..strokeWidth = lines[i].strokeWidth
          ..color = drawingColor;
        final parallel = projected.parallel;
        if (projected.resistance case final resistance?) {
          if (resistance.strokes.isEmpty) continue;
          canvas.save();
          canvas.clipRect(resistance.clip);
          final travelled = <(PineResistanceBand, double), double>{};
          final labelOrigins = <(String, Offset)>[];
          final labelled = <(PineResistanceBand, double)>{};
          final ar = noteDirection == TextDirection.rtl;
          for (final stroke in resistance.strokes) {
            final band = stroke.band;
            final key = (band, stroke.ratio);
            final phase = travelled[key] ?? 0;
            _stroke(canvas, stroke.start, stroke.end, ink, line.pattern, phase: phase);
            travelled[key] = phase + (stroke.end - stroke.start).distance;
            if (band == PineResistanceBand.guide || labelled.contains(key)) continue;
            // Search a visible point along each family; skip labels that
            // would collide at dense zoom instead of covering candle data.
            final at = Offset(
              (stroke.end.dx - 48).clamp(resistance.clip.left, math.max(resistance.clip.left, resistance.clip.right - 54)),
              (stroke.end.dy - 13).clamp(resistance.clip.top, math.max(resistance.clip.top, resistance.clip.bottom - 14)),
            );
            if (legendBand == 0 && labelOrigins.any((p) => (p.$2.dx - at.dx).abs() < 48 && (p.$2.dy - at.dy).abs() < 14)) continue;
            final ratio = (100 * stroke.ratio).toStringAsFixed(1);
            final tag = switch (band) {
              PineResistanceBand.price => ar ? 'سعر' : 'Price',
              PineResistanceBand.time => ar ? 'زمن' : 'Time',
              _ => '',
            };
            labelOrigins.add((tag.isEmpty ? '$ratio%' :
                ar ? '$tag \u2066$ratio%\u2069' : '$tag $ratio%', at));
            labelled.add(key);
          }
          for (final (label, at) in labelOrigins) {
            labelAt(label, at, direction: noteDirection, baseStyle: noteStyle, clip: resistance.clip);
          }
          canvas.restore();
        } else if (projected.scenario case final scenario?) {
          if (!scenario.visible) continue;
          _stroke(canvas, scenario.source, scenario.destination, ink, line.pattern);
          final ar = noteDirection == TextDirection.rtl;
          final rawSource = PinePriceAnnotationGeometry.formattedPrice(line.first.price, annotationDigits);
          final rawTarget = PinePriceAnnotationGeometry.formattedPrice(scenario.target.price, annotationDigits);
          final length = scenario.target.slots;
          for (final (point, text) in [
            (scenario.source, ar ? 'مصدر: \u2066$rawSource\u2069' : 'Source: $rawSource'),
            (scenario.destination, ar
                ? 'هدف يدوي: \u2066$rawTarget · +$length\u2069 خانات'
                : 'Manual target: $rawTarget · +$length slots'),
          ]) {
            if (!scenario.clip.contains(point)) continue;
            canvas.drawCircle(point, 4, ink);
            labelAt(text, point.translate(7, -19),
                direction: noteDirection, baseStyle: noteStyle);
          }
        } else if (projected.wave case final wave?) {
          if (!wave.visible) continue;
          canvas.save();
          canvas.clipRect(wave.clip);
          for (final (leg, (from, to)) in wave.legs.indexed) {
            final isConnector = wave.isConnector(leg + 1);
            _stroke(canvas, from, to, ink, isConnector && line.waveConnectorAccent
                ? PineWitnessLinePattern.dashed : line.pattern);
          }
          for (final (j, point) in wave.points.indexed) {
            if (!wave.clip.contains(point)) continue;
            if (selected == i && !line.positionLocked) {
              canvas.drawCircle(point, 4, ink);
            }
            if (line.patternLabelsVisible) {
              labelAt(wave.labels[j], wave.labelOrigin(j),
                  direction: TextDirection.ltr, baseStyle: noteStyle, clip: wave.clip);
            }
          }
          canvas.restore();
        } else if (projected.freehand case final stroke?) {
          stroke.paint(canvas, drawingColor, line.kind, line.strokeWidth);
          if (selected == i && !line.positionLocked) {
            for (final p in [stroke.points.first, stroke.points.last]) {
              canvas.drawCircle(p, 4, ink);
            }
          }
          continue;
        } else if (line.kind == PineWitnessDrawingKind.ellipse) {
          final bounds = projected.ellipseBounds;
          if (bounds.isEmpty) continue;
          canvas.drawOval(bounds, Paint()..color = drawingColor.withAlpha(line.fillAlpha(40)));
          if (line.pattern == PineWitnessLinePattern.solid) {
            canvas.drawOval(bounds, Paint()
              ..color = drawingColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = ink.strokeWidth);
          } else {
            // Bound sampling independently of off-screen anchor distances.
            final center = bounds.center;
            Offset sample(int i) {
              final angle = 2 * math.pi * i / 64;
              return center.translate(
                bounds.width / 2 * math.cos(angle),
                bounds.height / 2 * math.sin(angle),
              );
            }
            var last = sample(0);
            var traveled = 0.0;
            for (var j = 1; j <= 64; j++) {
              final next = sample(j);
              final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
              _stroke(canvas, last, next, ink, line.pattern, phase: traveled % step);
              traveled += (next - last).distance;
              last = next;
            }
          }
        } else if (line.kind == PineWitnessDrawingKind.triangle) {
          final c = projected.vertex!;
          canvas.drawPath(Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(c.dx, c.dy)
            ..close(), Paint()..color = drawingColor.withAlpha(line.fillAlpha(40)));
          _stroke(canvas, a, b, ink, line.pattern);
          _stroke(canvas, b, c, ink, line.pattern);
          _stroke(canvas, c, a, ink, line.pattern);
        } else if (lines[i].kind == PineWitnessDrawingKind.rectangle) {
          final rect = Rect.fromPoints(a, b);
          canvas.drawRect(rect, Paint()..color = drawingColor.withAlpha(line.fillAlpha(40)));
          if (lines[i].pattern == PineWitnessLinePattern.solid) {
            canvas.drawRect(
              rect,
              Paint()
                ..color = drawingColor
                ..strokeWidth = lines[i].strokeWidth
                ..style = PaintingStyle.stroke,
            );
          } else {
            _stroke(canvas, rect.topLeft, rect.topRight, ink, lines[i].pattern);
            _stroke(
                canvas, rect.topRight, rect.bottomRight, ink, lines[i].pattern);
            _stroke(canvas, rect.bottomRight, rect.bottomLeft, ink,
                lines[i].pattern);
            _stroke(
                canvas, rect.bottomLeft, rect.topLeft, ink, lines[i].pattern);
          }
        } else if (projected.priceChannel case final channel?) {
          // Keep outlines on the curves rather than on synthetic clip edges.
          if (line.fillEnabled) {
            final fillPath = Path();
            for (final section in channel.sections) {
              if (section.band.isNotEmpty) fillPath.addPolygon(section.band, true);
            }
            canvas.drawPath(fillPath, Paint()
              ..color = drawingColor.withAlpha(line.fillAlpha(25)));
          }
          final mid = Paint()
            ..color = drawingColor.withAlpha(165)
            ..strokeWidth = math.max(1.0, ink.strokeWidth * .75);
          for (var rail = 0; rail < 3; rail++) {
            var distance = 0.0;
            final pattern = rail == 2 ? PineWitnessLinePattern.dashed : line.pattern;
            for (final section in channel.sections) {
              final segment = switch (rail) {
                0 => section.base,
                1 => section.parallel,
                _ => section.midline,
              };
              if (segment == null) continue;
              final step = pattern == PineWitnessLinePattern.dotted ? 6 : 11;
              _stroke(canvas, segment.$1, segment.$2, rail == 2 ? mid : ink,
                pattern, phase: distance % step);
              distance += (segment.$2 - segment.$1).distance;
            }
          }
          final control = projected.control;
          if (selected == i && channel.visible && control != null &&
              (Offset.zero & plot).contains(control)) {
            labelAt(channel.offsetLabel, control.translate(7, -17),
                baseStyle: noteStyle);
          } else if (selected == i && channel.visible &&
              projected.regression != null && (Offset.zero & plot).contains(a)) {
            labelAt(projected.regression!.summary(arabic: noteDirection == TextDirection.rtl),
                a.translate(7, -17), direction: noteDirection, baseStyle: noteStyle);
          }
        } else if (parallel != null) {
          final area = Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(parallel.to.dx, parallel.to.dy)
            ..lineTo(parallel.from.dx, parallel.from.dy)
            ..close();
          canvas.drawPath(area, Paint()..color = drawingColor.withAlpha(line.fillAlpha(25)));
          _stroke(canvas, a, b, ink, lines[i].pattern);
          _stroke(canvas, parallel.from, parallel.to, ink, lines[i].pattern);
        } else if (projected.position case final position?) {
          if (!position.bounds.overlaps(Offset.zero & plot)) continue;
          final riskColor = const Color(0xffce5669);
          final rewardColor = const Color(0xff26a688);
          if (line.fillEnabled) {
            canvas.drawRect(position.risk, Paint()..color = riskColor.withAlpha(line.fillAlpha(45)));
            canvas.drawRect(position.reward, Paint()..color = rewardColor.withAlpha(line.fillAlpha(50)));
          }
          void rail(Offset at, Color color) {
            _stroke(canvas, Offset(position.left, at.dy), Offset(position.right, at.dy),
                Paint()..color = color..strokeWidth = ink.strokeWidth, line.pattern);
          }
          rail(position.stop, riskColor);
          rail(position.target, rewardColor);
          rail(position.entry, drawingColor);
          for (final x in [position.left, position.right]) {
            _stroke(canvas, Offset(x, position.bounds.top), Offset(x, position.bounds.bottom),
                ink, line.pattern);
          }
          final d = position.distances;
          final arabic = noteDirection == TextDirection.rtl;
          final near = position.left + 4;
          final tagY = position.entry.dy - 17;
          if (selected == i) {
            for (final (at, label, rawPrice, distance) in [
              (position.stop, arabic ? 'الوقف' : 'Stop', d.stop, d.risk),
              (position.target, arabic ? 'الهدف' : 'Target', d.target, d.reward),
            ]) {
              if (at.dy >= 0 && at.dy < plot.height && (at.dy - position.entry.dy).abs() >= 18) {
                labelAt('$label ${rawPrice.toStringAsPrecision(6)} · Δ ${distance.toStringAsPrecision(4)}',
                    Offset(near, at.dy - 15), direction: noteDirection, baseStyle: noteStyle);
              }
            }
          }
          if (position.entry.dy >= 0 && position.entry.dy < plot.height) {
            final summary = d.summary(arabic: arabic);
            final tag = selected == i
                ? '$summary\n${arabic ? 'الدخول' : 'Entry'} ${d.entry.toStringAsPrecision(6)}'
                : summary;
            labelAt(tag, Offset(near, selected == i ? tagY - 12 : tagY),
                lines: selected == i ? 2 : 1,
                direction: noteDirection, baseStyle: noteStyle);
          }
        } else if (projected.anchoredVwap case final curve?) {
          for (final path in curve.paths) {
            if (path.length == 1) canvas.drawCircle(path.single, 2.5, ink);
            var length = 0.0;
            for (var j = 1; j < path.length; j++) {
              final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
              _stroke(canvas, path[j - 1], path[j], ink, line.pattern, phase: length % step);
              length += (path[j] - path[j - 1]).distance;
            }
          }
          final fit = projected.vwapFit!;
          final tip = curve.endPoint;
          if ((selected == i || fit.status != PineAnchoredVwapStatus.complete) &&
              tip != null && (Offset.zero & plot).contains(tip)) {
            final value = fit.value!.toStringAsPrecision(6);
            final suffix = fit.status == PineAnchoredVwapStatus.complete ? '' :
                ' · ${_vwapStatusLabel(fit.status, noteDirection == TextDirection.rtl)}';
            labelAt('AVWAP $value$suffix', tip.translate(6, -17),
                direction: noteDirection, baseStyle: noteStyle);
          }
        } else if (projected.curved case final curve?) {
          if (line.fillEnabled) canvas.drawPath(curve.band,
              Paint()..color = drawingColor.withAlpha(line.fillAlpha(40)));
          var traveled = 0.0;
          final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
          for (final (from, to) in curve.segments) {
            _stroke(canvas, from, to, ink, line.pattern, phase: traveled % step);
            traveled += (to - from).distance;
          }
          for (final (from, to) in curve.tips(line.strokeWidth)) {
            canvas.drawLine(from, to, ink);
          }
          if (selected == i) {
            final guide = Paint()..color = drawingColor.withAlpha(130)..strokeWidth = 1;
            _stroke(canvas, a, curve.controls[2], guide, PineWitnessLinePattern.dotted);
            _stroke(canvas, curve.controls.last, b, guide, PineWitnessLinePattern.dotted);
          }
        } else if (projected.chain case final chain?) {
          if (chain.closed && line.fillEnabled) {
            canvas.drawPath(chain.fillPath, Paint()..color = drawingColor.withAlpha(line.fillAlpha(42)));
          }
          var traveled = 0.0;
          final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
          for (final (from, to) in chain.segments) {
            _stroke(canvas, from, to, ink, line.pattern, phase: traveled % step);
            traveled += (to - from).distance;
          }
          for (final (from, to) in chain.tips(line.strokeWidth)) {
            canvas.drawLine(from, to, ink);
          }
        } else if (projected.annotation case final annotation?) {
          final isPin = line.kind == PineWitnessDrawingKind.pin;
          if (isPin) {
            final head = annotation.point.translate(0, -8);
            canvas.save();
            canvas.clipRect(annotation.clip);
            canvas.drawPath(Path()
              ..addOval(Rect.fromCircle(center: head, radius: 5.5))
              ..moveTo(head.dx - 4.4, head.dy + 2)
              ..lineTo(annotation.point.dx, annotation.point.dy + 1)
              ..lineTo(head.dx + 4.4, head.dy + 2)
              ..close(), Paint()..color = drawingColor);
            canvas.drawCircle(head, 1.5, Paint()..color = const Color(0xff181a21));
            if (selected == i && !line.positionLocked) {
              canvas.drawCircle(annotation.point, 4, Paint()
                ..color = drawingColor..style = PaintingStyle.stroke..strokeWidth = 1);
            }
            canvas.restore();
            if (!identical(openPin, line) || line.note.isEmpty) continue;
          }
          final foreground = noteStyle?.color ?? const Color(0xffeeeeee);
          final card = annotation.layout(line,
              (noteStyle ?? const TextStyle(fontSize: 11)).copyWith(color: foreground),
              noteDirection, priceDigits: annotationDigits, legendBand: legendBand);
          if (card == null) continue;
          try {
            if (legendBand > 0) occupied.add(card.box.inflate(1));
            canvas.save();
            canvas.clipRect(annotation.clip);
            if (annotation.hasLeader) {
              _stroke(canvas, annotation.point, card.leaderEnd, ink, line.pattern);
              if (!isPin) canvas.drawCircle(annotation.point, 3.2, ink);
            }
            final box = RRect.fromRectAndRadius(card.box, const Radius.circular(6));
            if (line.fillEnabled) {
              final neutral = foreground.computeLuminance() >= .4
                  ? const Color(0xff181a21) : const Color(0xfff8f9fc);
              canvas.drawRRect(box, Paint()..color = Color.alphaBlend(
                  drawingColor.withAlpha(line.fillAlpha(34)), neutral));
            }
            if (annotation.hasLeader || line.fillEnabled) {
              canvas.drawRRect(box, Paint()..color = drawingColor
                  ..strokeWidth = ink.strokeWidth..style = PaintingStyle.stroke);
            }
            card.text.paint(canvas, card.box.topLeft.translate(8, 6));
            canvas.restore();
          } finally {
            card.dispose();
          }
        } else if (projected.orientedShape case final shape?) {
          if (!shape.visible(fill: line.fillEnabled)) continue;
          canvas.save();
          canvas.clipRect(shape.clip);
          final fill = Paint()..color = drawingColor.withAlpha(line.fillAlpha(40));
          if (shape.radius case final radius?) {
            if (line.fillEnabled) canvas.drawCircle(a, radius, fill);
            if (line.pattern == PineWitnessLinePattern.solid) {
              canvas.drawCircle(a, radius, Paint()..color = drawingColor
                ..strokeWidth = ink.strokeWidth..style = PaintingStyle.stroke);
            } else {
              var traveled = 0.0;
              final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
              for (final (from, to) in shape.visibleArcSegments) {
                _stroke(canvas, from, to, ink, line.pattern, phase: traveled % step);
                traveled += (to - from).distance;
              }
            }
            if (selected == i) {
              _stroke(canvas, a, b, Paint()..color = drawingColor.withAlpha(130)
                ..strokeWidth = 1, PineWitnessLinePattern.dotted);
            }
          } else {
            if (line.fillEnabled) canvas.drawPath(Path()..addPolygon(shape.corners, true), fill);
            for (final (from, to) in shape.edges) {
              _stroke(canvas, from, to, ink, line.pattern);
            }
            if (selected == i) {
              final c = shape.controls[2];
              final guide = Paint()..color = drawingColor.withAlpha(130)..strokeWidth = 1;
              final edge = shape.corners[3];
              final direction = shape.corners[2] - edge;
              final t = (((c - edge).dx * direction.dx + (c - edge).dy * direction.dy) /
                  direction.distanceSquared).clamp(0.0, 1.0);
              _stroke(canvas, c, edge + direction * t, guide, PineWitnessLinePattern.dotted);
            }
          }
          canvas.restore();
        } else if (projected.harmonic case final harmonic?) {
          if (line.fillEnabled) {
            final fill = Paint()..color = drawingColor.withAlpha(line.fillAlpha(48));
            for (final triangle in harmonic.triangles) {
              canvas.drawPath(Path()..addPolygon(triangle, true), fill);
            }
          }
          for (final (from, to) in harmonic.legs) {
            _stroke(canvas, from, to, ink, line.pattern);
          }
          for (final (j, point) in harmonic.points.indexed) {
            if (!(Offset.zero & plot).contains(point)) continue;
            canvas.drawCircle(point, 3, ink);
            if (line.patternLabelsVisible) {
              labelAt(harmonic.labels[j], point.translate(5, -16), baseStyle: noteStyle);
            }
          }
          if (line.patternRatiosVisible && harmonic.visible(plot)) {
            final xs = harmonic.points.map((point) => point.dx);
            final ys = harmonic.points.map((point) => point.dy);
            final textX = xs.reduce(math.min).clamp(3.0, math.max(3.0, plot.width - 95));
            final textY = (ys.reduce(math.max) + 8).clamp(1.0, math.max(1.0, plot.height - 32));
            final measures = [
              for (final ratio in harmonic.ratios)
                '${ratio.name} ${ratio.value.toStringAsFixed(3)}',
            ];
            final visual = [
              for (var k = 0; k < measures.length; k += 2)
                measures.skip(k).take(2).join(' · '),
            ].join('\n');
            labelAt(visual, Offset(textX.toDouble(), textY.toDouble()), lines: 2, baseStyle: noteStyle);
          }
        } else if (projected.gann case final gann?) {
          if (gann.bands.isNotEmpty) {
            canvas.drawPath(gann.fillPath(),
                Paint()..color = drawingColor.withAlpha(line.fillAlpha(25)));
          }
          final placedTags = <Offset>[];
          for (final path in gann.paths) {
            var distance = 0.0;
            final step = line.pattern == PineWitnessLinePattern.dotted ? 6 : 11;
            for (final (from, to) in path.strokes) {
              _stroke(canvas, from, to, ink, line.pattern, phase: distance % step);
              distance += (to - from).distance;
            }
            if (path.label.isEmpty || (line.gannMask & PineGannGeometry.labels) == 0 ||
                path.strokes.isEmpty) continue;
            final tip = path.strokes.last.$2;
            final tag = Offset(tip.dx.clamp(2.0, math.max(2.0, plot.width - 43)),
                (tip.dy - 12).clamp(0.0, math.max(0.0, plot.height - 16)));
            if (placedTags.any((prior) =>
                (prior.dx - tag.dx).abs() < 40 && (prior.dy - tag.dy).abs() < 12)) continue;
            placedTags.add(tag);
            labelAt(path.label, tag, baseStyle: noteStyle);
          }
        } else if (projected.fibTime case final time?) {
          if (line.fibGuide) _stroke(canvas, a, b, ink, line.pattern);
          final marks = time.marks;
          for (var j = 1; line.fillEnabled && j < marks.length; j++) {
            final left = marks[j - 1], right = marks[j];
            if (!left.outsideTape && !right.outsideTape) {
              canvas.drawRect(Rect.fromLTRB(left.x, 0, right.x, plot.height),
                  Paint()..color = drawingColor.withAlpha(line.fillAlpha(j.isOdd ? 12 : 22)));
            }
          }
          var previousTag = double.negativeInfinity;
          var previousProjectionTag = double.negativeInfinity;
          for (final mark in marks) {
            final low = Offset(mark.x, 0);
            final high = Offset(mark.x, plot.height);
            _stroke(canvas, low, high,
                mark.outsideTape ? (Paint()
                    ..color = drawingColor.withAlpha(170)
                    ..strokeWidth = ink.strokeWidth) : ink,
                mark.outsideTape ? PineWitnessLinePattern.dashed : line.pattern);
          }
          for (final mark in marks) {
            final previous = mark.outsideTape ? previousProjectionTag : previousTag;
            if ((line.fibPrices || mark.outsideTape) &&
                (mark.x - previous >= (mark.outsideTape ? 85 : 30))) {
              labelAt(PineFibTimeGeometry.label(mark,
                      arabic: noteDirection == TextDirection.rtl),
                  Offset(math.min(mark.x + 3, math.max(2, plot.width - (mark.outsideTape ? 117 : 28))),
                      math.max(0, plot.height - (mark.outsideTape ? 36 : 18))),
                  direction: noteDirection, baseStyle: noteStyle);
              if (mark.outsideTape) {
                previousProjectionTag = mark.x;
              } else {
                previousTag = mark.x;
              }
            }
          }
        } else if (projected.fibExtension case final extension?) {
          if (line.fibGuide) {
            final guide = Paint()
              ..strokeWidth = math.max(1.0, ink.strokeWidth * .75)
              ..color = drawingColor.withAlpha(150);
            _stroke(canvas, a, b, guide, PineWitnessLinePattern.dashed);
            _stroke(canvas, b, extension.basis, guide, PineWitnessLinePattern.dashed);
          }
          final levels = extension.levels;
          if (line.fillEnabled) {
            for (var j = 1; j < levels.length; j++) {
              canvas.drawRect(Rect.fromPoints(levels[j - 1].from, levels[j].to),
                  Paint()..color = drawingColor.withAlpha(line.fillAlpha(j.isOdd ? 18 : 30)));
            }
          }
          for (final level in levels) {
            _stroke(canvas, level.from, level.to, ink, line.pattern);
          }
          for (final level in extension.labeledLevels(plot)) {
            labelAt(PineFibExtensionGeometry.label(level, prices: line.fibPrices),
                level.from.translate(4, -14), direction: noteDirection, baseStyle: noteStyle);
          }
        } else if (lines[i].kind == PineWitnessDrawingKind.fibonacci) {
          final levels =
              lines[i].fibonacci(a, b, scale).toList(growable: false);
          for (var j = 1; j < levels.length; j++) {
            final previous = levels[j - 1];
            final level = levels[j];
            canvas.drawRect(
              Rect.fromPoints(previous.from, level.to),
              Paint()..color = drawingColor.withAlpha(line.fillAlpha(j.isOdd ? 18 : 30)),
            );
          }
          for (final level in levels) {
            _stroke(canvas, level.from, level.to, ink, lines[i].pattern);
            if (level.from.dy >= 0 &&
                level.from.dy < plot.height &&
                (layout == null ||
                    PineWitnessDrawingProjection.hasVisibleExtent(
                        level.from, level.to, plot))) {
              labelAt(
                '${(level.ratio * 100).toStringAsFixed(1)}%${level.name.isEmpty ? '' : ' · ${level.name}'}',
                level.from.translate(3, -12),
              );
            }
          }
        } else if (line.kind.isRange) {
          final box = projected.rangeBounds(line.kind);
          if (!(Offset.zero & plot).overlaps(box)) continue;
          if (line.fillEnabled) {
            canvas.drawRect(box, Paint()..color = drawingColor.withAlpha(line.fillAlpha(32)));
          }
          for (final (from, to) in [
            (box.topLeft, box.topRight), (box.topRight, box.bottomRight),
            (box.bottomRight, box.bottomLeft), (box.bottomLeft, box.topLeft),
          ]) {
            _stroke(canvas, from, to, ink, line.pattern);
          }
          final (from, to) = projected.rangeArrow(line.kind);
          final d = to - from;
          final length = d.distance;
          if (length.isFinite && length >= 4) {
            final unit = d / length;
            final normal = Offset(-unit.dy, unit.dx);
            final tip = math.min(7.0, length / 2);
            canvas.drawLine(from, to, ink);
            canvas.drawLine(to, to - unit * tip + normal * (tip / 2), ink);
            canvas.drawLine(to, to - unit * tip - normal * (tip / 2), ink);
          }
          final arabic = noteDirection == TextDirection.rtl;
          final label = line.rangeLabel(times, arabic: arabic);
          if (label != null) {
            // Isolate generated signed numbers in RTL, so a leftward
            // duration shows "-12", not the visually reordered "12-".
            final rtl = arabic && line.kind == PineWitnessDrawingKind.timeRange;
            final visual = rtl
                ? label.replaceAllMapped(RegExp(r'[+-]?[0-9]+(?:\.[0-9]+)?'),
                    (match) => '\u2066${match[0]}\u2069')
                : label;
            labelAt(visual, box.topLeft.translate(4, -18),
                direction: rtl ? TextDirection.rtl : TextDirection.ltr,
                baseStyle: noteStyle);
          }
        } else if (line.kind.usesProjectedStroke) {
          for (final (from, to) in projected.strokes(line.kind, plot)) {
            _stroke(canvas, from, to, ink, line.pattern);
          }
        } else {
          _stroke(canvas, a, b, ink, lines[i].pattern);
          if (line.kind == PineWitnessDrawingKind.arrow) {
            for (final (from, to) in pineArrowWings(a, b, line.strokeWidth)) {
              canvas.drawLine(from, to, ink);
            }
          } else if (line.kind == PineWitnessDrawingKind.trendAngle &&
              (Offset.zero & plot).contains(a)) {
            final angle = pineProjectedTrendAngle(a, b);
            if (angle != null) {
              final radius = math.min(27.0, (b - a).distance / 2);
              if (radius >= 5) {
                final guide = Paint()
                  ..color = drawingColor.withAlpha(165)
                  ..strokeWidth = 1
                  ..style = PaintingStyle.stroke;
                canvas.drawLine(a, a.translate(radius + 5, 0), guide);
                canvas.drawArc(Rect.fromCircle(center: a, radius: radius),
                    0, -angle * math.pi / 180, false, guide);
              }
              labelAt(_projectedAngleLabel(angle,
                      arabic: noteDirection == TextDirection.rtl),
                  a.translate(5, 6), direction: noteDirection, baseStyle: noteStyle);
            }
          }
          if (line.measurement(times) case final measure?
              when PineWitnessDrawingProjection.hasVisibleExtent(a, b, plot)) {
            final value = measure.delta.toStringAsPrecision(6);
            final percent = measure.percent;
            final pct = percent == null ? '' : ' (${percent.toStringAsFixed(2)}%)';
            final minutes = (measure.milliseconds / 60000).toStringAsFixed(1);
            final unit = measure.bars.abs() == 1 ? 'bar' : 'bars';
            labelAt(
              '$value$pct\n${measure.bars} $unit · $minutes min',
              Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2).translate(5, -22),
              lines: 2,
            );
          }
        }
        if (selected == i && line.note.isNotEmpty && !line.kind.isPriceAnnotation &&
            (Offset.zero & plot).contains(a)) {
          labelAt(line.note, a.translate(8, -22),
              lines: 2, direction: noteDirection, baseStyle: noteStyle);
        }
        if (selected == i && !line.positionLocked && !line.kind.isWave) {
          for (final handle
              in (projected.curved?.controls ?? projected.chain?.vertices ?? projected.orientedShape?.controls ?? projected.harmonic?.points ?? lines[i].controlPoints(a, b, plot, projected.control))) {
            canvas.drawCircle(handle, 4, ink);
          }
        }
      }
    }
    for (final label in queued) {
      _label(canvas, label.text, label.anchor, lines: label.lines,
          direction: label.direction, baseStyle: label.style,
          occupied: occupied, drawingClip: label.clip);
    }
    if (freehandDraft.isNotEmpty) {
      PineFreehandGeometry.project(freehandDraft, times, viewport, scale, plot)
          ?.paint(canvas, freehandKind == PineWitnessDrawingKind.highlighter
              ? PineWitnessTrend.colors[3]! : color, freehandKind, 2);
    }
    if (pendingPattern.isNotEmpty) {
      Offset? prior;
      for (final anchor in pendingPattern) {
        final point = PineWitnessTrend.project(anchor, times, viewport, scale, plot);
        if (point == null) break;
        final draft = Paint()..color = color..strokeWidth = 1.5;
        if (prior != null) canvas.drawLine(prior, point, draft);
        canvas.drawCircle(point, 3, draft);
        prior = point;
      }
    } else if (pending case final anchor?) {
      final p = PineWitnessTrend.project(anchor, times, viewport, scale, plot);
      if (p != null) {
        final draft = Paint()..color = color;
        canvas.drawCircle(p, 3, draft);
        if (pendingSecond case final second?) {
          final q = PineWitnessTrend.project(second, times, viewport, scale, plot);
          if (q != null) {
            canvas.drawLine(p, q, Paint()
              ..color = color.withAlpha(150)
              ..strokeWidth = 1.5);
            canvas.drawCircle(q, 3, draft);
          }
        }
      }
    }
    canvas.restore();
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final pins = <CustomPainterSemantics>[];
    for (final line in lines) {
      if (line.hidden || (line.kind != PineWitnessDrawingKind.pin &&
          line.kind != PineWitnessDrawingKind.priceLabel)) continue;
      final model = layout?.forDrawing(line);
      final note = model?.annotation;
      if (note == null || !note.visiblePoint) continue;
      if (line.kind == PineWitnessDrawingKind.priceLabel) {
        final card = note.layout(line, noteStyle, noteDirection, priceDigits: annotationDigits,
            legendBand: legendBand);
        if (card != null) {
          pins.add(CustomPainterSemantics(
            rect: card.box,
            properties: SemanticsProperties(
              label: PinePriceAnnotationGeometry.content(line, arabic: noteDirection == TextDirection.rtl),
              textDirection: noteDirection,
            ),
          ));
          card.dispose();
        }
        continue;
      }
      if (note.pinHitBounds.isEmpty) continue;
      final expanded = identical(openPin, line);
      final rtl = noteDirection == TextDirection.rtl;
      pins.add(CustomPainterSemantics(rect: note.pinHitBounds,
        properties: SemanticsProperties(
          label: expanded ? (rtl ? 'أخفِ ملاحظة الدبوس' : 'Hide pin note')
              : (rtl ? 'افتح ملاحظة الدبوس' : 'Open pin note'),
          button: true,
          onTap: onPinAction == null ? null : () => onPinAction!(line),
          textDirection: noteDirection,
        ),
      ));
    }
    final index = selected;
    if (index == null || index >= lines.length || lines[index].hidden ||
        (!lines[index].kind.isRange &&
         !lines[index].kind.isRawChannel &&
         lines[index].kind != PineWitnessDrawingKind.regression &&
         !lines[index].kind.isCurved &&
         !lines[index].kind.isChain &&
         !lines[index].kind.isPriceAnnotation &&
         !lines[index].kind.isOrientedShape &&
         !lines[index].kind.isHarmonic &&
         !lines[index].kind.isWave &&
         lines[index].kind != PineWitnessDrawingKind.positionScenario &&
         !lines[index].kind.isFibResistance &&
         !lines[index].kind.isGann &&
         !lines[index].kind.isFibTime &&
         lines[index].kind != PineWitnessDrawingKind.fibExtension &&
         lines[index].kind != PineWitnessDrawingKind.anchoredVwap &&
         !lines[index].kind.isPosition &&
         lines[index].kind != PineWitnessDrawingKind.trendAngle &&
         lines[index].note.isEmpty)) {
      return pins;
    }
    final line = lines[index];
    final projected = layout == null
        ? PineWitnessDrawingProjection._legacy(line, times, viewport, scale, plot)
        : layout!.forDrawing(line);
    final bounds = Offset.zero & plot;
    if (projected == null) return pins;
    final noteVisible = bounds.contains(projected.first) && line.note.isNotEmpty && !line.kind.isPriceAnnotation;
    final range = line.kind.isRange
        ? projected.rangeBounds(line.kind).intersect(bounds) : Rect.zero;
    final control = projected.control;
    final raw = projected.priceChannel;
    final channelVisible = raw != null && raw.visible && control != null &&
        bounds.contains(control);
    final fit = projected.regression;
    final fitVisible = fit != null && raw?.visible == true &&
        bounds.contains(projected.first);
    final result = fitVisible ? fit.summary(arabic: noteDirection == TextDirection.rtl)
        : channelVisible ? raw.offsetLabel : range.isEmpty ? null
        : line.rangeLabel(times, arabic: noteDirection == TextDirection.rtl);
    final extension = projected.fibExtension;
    final vwap = projected.vwapFit;
    final vwapEnd = projected.anchoredVwap?.endPoint;
    final position = projected.position;
    final arabic = noteDirection == TextDirection.rtl;
    final angle = line.kind == PineWitnessDrawingKind.trendAngle &&
            bounds.contains(projected.first)
        ? pineProjectedTrendAngle(projected.first, projected.last) : null;
    Rect? annotationRect;
    if (projected.annotation case final annotation?
        when line.kind != PineWitnessDrawingKind.priceLabel &&
            (line.kind != PineWitnessDrawingKind.pin || identical(openPin, line))) {
      final card = annotation.layout(line, noteStyle, noteDirection, priceDigits: annotationDigits,
          legendBand: legendBand);
      if (card != null) {
        annotationRect = card.box;
        card.dispose();
      }
    }
    return [
      ...pins,
      if (projected.resistance case final resistance?)
        for (final (i, point) in [projected.first, projected.last].indexed)
          if (resistance.clip.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 28, height: 28).intersect(resistance.clip),
              properties: SemanticsProperties(
                label: i == 0
                    ? (arabic ? 'بداية مرجع فيبوناتشي' : 'Fibonacci guide start')
                    : (arabic ? 'نهاية مرجع فيبوناتشي' : 'Fibonacci guide end'),
                textDirection: noteDirection,
              ),
            ),
      if (projected.scenario case final scenario?)
        for (final (point, label) in [
          (scenario.source, arabic ? 'سعر المصدر ${line.first.price}' : 'Source price ${line.first.price}'),
          (scenario.destination, arabic
              ? 'هدف يدوي ${scenario.target.price} بعد ${scenario.target.slots} خانات'
              : 'Manual target ${scenario.target.price} after ${scenario.target.slots} slots'),
        ])
          if (scenario.clip.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 44, height: 44)
                  .intersect(scenario.clip),
              properties: SemanticsProperties(label: label, textDirection: noteDirection),
            ),
      if (projected.wave case final wave?)
        for (final (j, point) in wave.points.indexed)
          if (wave.clip.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 20, height: 20).intersect(wave.clip),
              properties: SemanticsProperties(
                label: wave.semanticPoint(j, arabic: arabic),
                textDirection: noteDirection,
              ),
            ),
      if (projected.curved case final curve?)
        for (final (j, point) in curve.controls.indexed)
          if (bounds.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 20, height: 20).intersect(bounds),
              properties: SemanticsProperties(
                label: j == 0 ? (arabic ? 'بداية المنحنى' : 'Curve start')
                    : j == 1 ? (arabic ? 'نهاية المنحنى' : 'Curve end')
                    : (arabic ? 'مقبض انحناء ${j - 1}' : 'Bend handle ${j - 1}'),
                textDirection: noteDirection,
              ),
            ),
      if (projected.chain case final chain?)
        for (final (j, point) in chain.vertices.indexed)
          if (bounds.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 20, height: 20).intersect(bounds),
              properties: SemanticsProperties(
                label: arabic ? 'نقطة ${j + 1} من ${chain.vertices.length}'
                    : 'Point ${j + 1} of ${chain.vertices.length}',
                textDirection: noteDirection,
              ),
            ),
      if (annotationRect != null)
        CustomPainterSemantics(
          rect: annotationRect,
          properties: SemanticsProperties(
            label: PinePriceAnnotationGeometry.content(line, arabic: arabic),
            textDirection: noteDirection,
          ),
        ),
      if (projected.orientedShape case final shape? when shape.visible(fill: line.fillEnabled))
        for (final (j, point) in shape.controls.indexed)
          if (bounds.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 22, height: 22).intersect(bounds),
              properties: SemanticsProperties(
                label: line.kind == PineWitnessDrawingKind.circle
                    ? (j == 0 ? (arabic ? 'مركز الدائرة' : 'Circle center')
                        : (arabic ? 'نقطة نصف القطر' : 'Radius point'))
                    : (j == 2 ? (arabic ? 'مقبض عرض المستطيل' : 'Rectangle width handle')
                        : (arabic ? 'زاوية المستطيل ${j + 1}' : 'Rectangle corner ${j + 1}')),
                textDirection: noteDirection,
              ),
            ),
      if (projected.harmonic case final shape?)
        for (final (j, point) in shape.points.indexed)
          if (bounds.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 20, height: 20).intersect(bounds),
              properties: SemanticsProperties(
                label: '${shape.labels[j]}: ${PineHarmonicGeometry.anchors(line)[j].price.toStringAsPrecision(6)}',
                textDirection: noteDirection,
              ),
            ),
      if (projected.harmonic case final shape? when line.patternRatiosVisible && shape.visible(plot))
        CustomPainterSemantics(
          rect: Rect.fromLTWH(0, math.max(0, plot.height - 30), plot.width, 30).intersect(bounds),
          properties: SemanticsProperties(label: shape.summary, textDirection: TextDirection.ltr),
        ),
      if (projected.gann case final gann? when gann.visible)
        CustomPainterSemantics(
          rect: Rect.fromPoints(projected.first, projected.last).intersect(bounds),
          properties: SemanticsProperties(
            label: '${line.kind == PineWitnessDrawingKind.gannBox
                ? (arabic ? 'صندوق غان' : 'Gann box')
                : (arabic ? 'مروحة غان' : 'Gann fan')} · \u2066${gann.pricePerBar.toStringAsPrecision(4)}\u2069 '
                '${arabic ? 'سعر لكل شمعة' : 'price per candle'}',
            textDirection: noteDirection,
          ),
        ),
      if (projected.fibTime case final time?)
        for (final mark in time.marks)
          CustomPainterSemantics(
            rect: Rect.fromLTWH(mark.x - 6, math.max(0, bounds.bottom - 26), 12, 26)
                .intersect(bounds),
            properties: SemanticsProperties(
              label: PineFibTimeGeometry.label(mark, arabic: arabic),
              textDirection: noteDirection,
            ),
          ),
      if (angle != null)
        CustomPainterSemantics(
          rect: Rect.fromLTWH(projected.first.dx, projected.first.dy, 120, 26)
              .intersect(bounds),
          properties: SemanticsProperties(
            label: _projectedAngleLabel(angle, arabic: arabic),
            textDirection: noteDirection,
          ),
        ),
      if (position != null && position.bounds.overlaps(bounds))
        CustomPainterSemantics(
          rect: position.bounds.intersect(bounds),
          properties: SemanticsProperties(
            label: position.distances.summary(arabic: arabic),
            textDirection: noteDirection,
          ),
        ),
      if (position != null)
        for (final (point, label, value) in [
          (position.entry, arabic ? 'الدخول' : 'Entry', position.distances.entry),
          (position.stop, arabic ? 'الوقف' : 'Stop', position.distances.stop),
          (position.target, arabic ? 'الهدف' : 'Target', position.distances.target),
        ])
          if (bounds.contains(point))
            CustomPainterSemantics(
              rect: Rect.fromCenter(center: point, width: 18, height: 18).intersect(bounds),
              properties: SemanticsProperties(label: '$label ${value.toStringAsPrecision(6)}',
                  textDirection: noteDirection),
            ),
      if (vwap?.value != null && vwapEnd != null && bounds.contains(vwapEnd))
        CustomPainterSemantics(
          rect: Rect.fromCenter(center: vwapEnd, width: 24, height: 20).intersect(bounds),
          properties: SemanticsProperties(
            label: 'AVWAP ${vwap!.value!.toStringAsPrecision(6)} · '
              '${_vwapStatusLabel(vwap.status, noteDirection == TextDirection.rtl)}',
            textDirection: noteDirection,
          ),
        ),
      if (extension != null)
        for (final level in extension.labeledLevels(plot))
          CustomPainterSemantics(
            rect: Rect.fromLTWH(
              level.from.dx.clamp(0.0, math.max(0.0, plot.width - 96)).toDouble(),
              math.max(0.0, level.from.dy - 14), 96, 12,
            ).intersect(bounds),
            properties: SemanticsProperties(
              label: PineFibExtensionGeometry.label(level, prices: line.fibPrices),
              textDirection: noteDirection,
            ),
          ),
      if (noteVisible || result != null) CustomPainterSemantics(
        rect: channelVisible ? Rect.fromCenter(
          center: control, width: 20, height: 20,
        ).intersect(bounds) : result != null && !fitVisible ? range : Rect.fromCenter(
          center: projected.first, width: 20, height: 20,
        ).intersect(bounds),
        properties: SemanticsProperties(
          label: [if (result != null) result, if (noteVisible) line.note].join(' · '),
          textDirection: noteDirection,
        ),
      ),
    ];
  };

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      !identical(lines, old.lines) ||
      pending != old.pending ||
      pendingSecond != old.pendingSecond ||
      !listEquals(pendingPattern, old.pendingPattern) ||
      !listEquals(freehandDraft, old.freehandDraft) ||
      freehandKind != old.freehandKind ||
      noteDirection != old.noteDirection || noteStyle != old.noteStyle ||
      annotationDigits != old.annotationDigits || legendBand != old.legendBand ||
      !identical(openPin, old.openPin) ||
      selected != old.selected ||
      !identical(times, old.times) ||
      viewport != old.viewport ||
      scale != old.scale ||
      plot != old.plot ||
      color != old.color;
}
