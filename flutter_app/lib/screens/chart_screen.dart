import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chart/chart_annotations.dart';
import '../chart/chart_bar_close_clock.dart';
import '../chart/chart_drawing_coordinates.dart';
import '../chart/chart_fib_settings_dialog.dart';
import '../chart/chart_pitchfork_settings_dialog.dart';
import '../chart/chart_channel_settings_dialog.dart';
import '../chart/chart_timezone_settings_dialog.dart';
import '../chart/chart_resistance_settings_dialog.dart';
import '../chart/chart_drawing_workspace.dart';
import '../chart/chart_layout_library.dart';
import '../chart/chart_line_geometry.dart';
import '../chart/chart_short_position.dart';
import '../chart/chart_price_rectangle.dart';
import '../chart/chart_type_sheet.dart';
import '../chart/chart_symbol_picker.dart';
import '../chart/chart_navigation.dart';
import '../chart/chart_closed_refresh.dart';
import '../chart/chart_comparison_page.dart';
import '../chart/chart_price_alerts.dart';
import '../chart/chart_price_alerts_page.dart';
import '../chart/chart_timeframe_sheet.dart';
import '../data/watchlist_controller.dart';
import '../chart/chart_series_renderer.dart';
import '../chart/chart_candle_readout.dart';
import '../chart/chart_data_window.dart';
import '../chart/chart_data_window_page.dart';
import '../chart/chart_bookmarks.dart';
import '../chart/chart_bookmarks_page.dart';
import '../chart/analysis_hub_sheet.dart';
import '../chart/drawing_tools_sheet.dart';
import '../chart/chart_viewport.dart';
import '../chart/chart_volume_layout.dart';
import '../chart/chart_revealed_cache.dart';
import '../chart/chart_replay_study.dart';
import '../chart/chart_heikin_ashi_cache.dart';
import '../chart/chart_price_label_layout.dart';
import '../chart/chart_drawing_drag.dart';
import '../chart/chart_indicator_preferences.dart';
import '../chart/chart_supertrend.dart';
import '../chart/chart_bollinger.dart';
import '../chart/chart_price_text_formatter.dart';
import '../chart/chart_study_engine.dart';
import '../chart/chart_study_appearance.dart';
import '../chart/chart_overlay_appearance.dart';
import '../chart/chart_overlay_legend.dart';
import '../chart/chart_overlay_style_dialog.dart';
import '../chart/chart_study_catalog.dart';
import '../chart/chart_study_pane.dart';
import '../chart/chart_source_time_grid.dart';
import '../chart/chart_time_ruler.dart';
import '../chart/chart_time_axis_gesture.dart';
import '../chart/chart_price_axis_gesture.dart';
import '../chart/chart_frame_profiler.dart';
import '../chart/chart_panel_settings.dart';
import '../chart/chart_panel_settings_page.dart';
import '../chart/chart_scale_settings.dart';
import '../chart/chart_scale_settings_page.dart';
import '../chart/chart_symbol_settings.dart';
import '../chart/chart_symbol_settings_page.dart';
import '../chart/chart_axis_source_labels.dart';
import '../chart/chart_axis_ticks.dart';
import '../chart/candle_prefix.dart';
import '../replay/replay_playback_speed.dart';
import '../replay/replay_checkpoint.dart';
import '../replay/replay_frame_boundary.dart';
import '../chart/chart_time_gap.dart';
import '../replay/replay_intrabar_window.dart';
import '../replay/replay_training_session.dart';
import '../replay/replay_training_order_dialog.dart';
import '../replay/replay_training_archive.dart';
import '../data/range_bar_timeline.dart';
import '../data/range_startup_loader.dart';
import '../data/range_older_page.dart';
import '../data/range_tick_store.dart';
import '../data/tradelab_data.dart';
import '../data/market_api.dart';
import '../data/market_candle_store.dart';
import '../data/market_controller.dart';
import '../paper/paper_journal_controller.dart';
import '../paper/paper_ledger.dart';
import '../paper/paper_order_sheet.dart';
import '../paper/paper_trade_service.dart';
import '../theme/tradelab_theme.dart';
import '../widgets/trade_components.dart';

enum ChartMode {
  candles,
  heikinAshi,
  range;

  // Time candles and Heikin Ashi use the same source and timestamps.
  // Range bars use BID ticks, different indices and a separate history.
  bool requiresHistoryReload(ChartMode next) =>
      (this == ChartMode.range) != (next == ChartMode.range);
}

typedef _DrawingSnapshot = ChartDrawingSnapshot;

class ChartScreen extends StatefulWidget {
  const ChartScreen({required this.controller, this.journal,
    this.onOpenAccount, this.watchlist, this.symbolRequest, this.active = true,
    this.chartFocused = false, this.onToggleChartFocus, super.key});
  final MarketController controller;
  final bool active;
  final bool chartFocused;
  final VoidCallback? onToggleChartFocus;
  final PaperJournalController? journal;
  final VoidCallback? onOpenAccount;
  final WatchlistController? watchlist;
  final ValueNotifier<TradeSymbol?>? symbolRequest;

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Session-only BID tick cache: switching Range size rebuilds locally.
  // Scoped by account and symbol; not a substitute for persistent history.
  final _rangeBidCache = <String, List<double>>{};
  final _rangePointCache = <String, double>{};
  final _rangeBidCachedAt = <String, DateTime>{};
  List<MarketBar> _actualBars = [];
  List<TradeCandle> _actualCandles = [];
  Object _rawGeneration=Object(),_heikinGeneration=Object();
  void _replaceActualCandles(List<TradeCandle> next){
    _actualCandles=next;
    _rawGeneration=Object();_heikinGeneration=Object();
  }
  List<int> _actualTimestamps = [];
  List<TradeCandle> _actualRange = [];
  int _closedRangeBarCount = 0;
  // Ordered provider ticks backing Range mode. Keep their timestamps so older
  // pages can be requested without using a guessed time boundary.
  List<MarketTick> _rangeHistoryTicks = [];
  int _rangeFirstTickIndex = 0;
  RangeBarTimeline? _rangeTimeline;
  int? _rangeVerifiedThroughMs;
  bool _refreshingRange = false;
  // A brief Replay session or background/foreground round trip can return
  // to the same symbol and account before an old request completes.
  int _marketRefreshEpoch = 0;
  static const _rangeHistoryLag = Duration(seconds: 5);
  static const _rangeMaximumRefreshSpan = Duration(hours: 6);
  List<int> _rangeBarEndTickIndices = [];
  List<int> _rangeBarTimestamps = [];
  int? _rangeOlderCursorMs;
  int _loadRevision = 0;
  bool _loading = false;
  bool _olderLoading = false;
  bool _historyExhausted = false;
  int? _olderCursorMs;
  String? _olderLoadError;
  String? _loadError;
  final _heikinCache=ChartHeikinAshiCache();
  bool _linkedBefore = false;
  int? _ctraderScopeBefore;
  String _symbol = 'XAUUSD';
  String _timeframe = '1m';
  int _replayFrameRequest = 0;
  String? _pendingReplayFrame;
  String? _pendingAutoRangeFrame;
  int _autoRangeRequest = 0;
  (MarketBar, String, int)? _replayFrameAnchor;
  List<String> _favoriteTimeframes = List.of(ChartNavigation.defaults);
  int _timeframeFavoritesRevision = 0;
  Future<void> _timeframeWrites = Future.value();
  static const _timeframeFavoritesKey = 'tradelab-timeframe-favorites-v1';
  ChartMode _mode = ChartMode.candles;
  ChartKind _chartKind = ChartKind.candles;
  int _rangeTicks = 1000;
  bool _replay = false;
  ReplayIntrabarWindow? _replayIntrabarWindow;
  List<TradeCandle>? _replayIntrabarDisplay;
  int _replayIntrabarSteps = 0;
  int _replayIntrabarRevision = 0;
  bool _replayIntrabarLoading = false;
  String? _replayUpdateInterval;
  bool get _hasReplayIntrabarInterval => _replayUpdateInterval != null;
  List<String> get _replayUpdateOptions => _mode == ChartMode.candles
      ? ReplayIntrabarWindow.intervalsFor(_selectedSymbol, _timeframe) : const [];

  ReplayIntrabarWindow? get _activeIntrabarWindow {
    final window = _replayIntrabarWindow;
    return _replay && _mode == ChartMode.candles && window != null &&
        window.interval == _replayUpdateInterval && _visibleThrough < _actualBars.length &&
        identical(_actualBars[_visibleThrough], window.parent) ? window : null;
  }

  int get _replayDisplayedCount => _visibleThrough +
      (_activeIntrabarWindow != null && _replayIntrabarDisplay != null ? 1 : 0);

  // Changing the update interval can remove a preview without seeking or
  // resetting the chart. Keep the inspected bar anchored across that removal.
  void _cancelReplayPreview({bool keepMode = false}) {
    _viewport = _viewport.afterReplaySeek(oldCount: _replayDisplayedCount,
      newCount: _visibleThrough, plotWidth: _momentumPlotWidth);
    _clearReplayIntrabarWindow(keepMode: keepMode);
  }

  void _clearReplayIntrabarWindow({bool keepMode = false}) {
    _replayFrameAnchor = null;
    _pendingReplayFrame = null;
    _replayFrameRequest++;
    if (!keepMode) {
      if (_hasReplayIntrabarInterval) _stopPlayback();
      _replayUpdateInterval = null;
    }
    _replayIntrabarRevision++;
    _replayIntrabarWindow = null;
    _replayIntrabarDisplay = null;
    _replayIntrabarSteps = 0;
    _replayIntrabarLoading = false;
  }
  (int, ChartMode, bool)? _replayAnchorScope;
  String? _replayAnchorWarning;
  final _replayAnchorPointer = ValueNotifier<Offset?>(null);
  bool get _canChooseReplayAnchor => !_loading && _totalBars > 1 &&
    !_hasReplayIntrabarInterval &&
    (!_replay || _visibleThrough > 1);
  bool get _choosingReplayAnchor => _canChooseReplayAnchor &&
    _replayAnchorScope == (_loadRevision, _mode, _replay);
  bool _drawing = false;
  bool _drawingsVisible = true;
  bool _drawingsLocked = false;
  bool _eraserMode = false;
  bool _rulerMode = false;
  bool _continueDrawing = true;
  ChartAnchor? _measureStart;
  ChartDrawingTool _drawingTool = ChartDrawingTool.horizontal;
  // The catalog owns visual selection; chart coordinates and history do not
  // change until the user deliberately chooses an implemented tool.
  final Set<DrawingCatalogKind> _favoriteDrawingTools = {
    DrawingCatalogKind.fibonacciRetracement,
    DrawingCatalogKind.trendLine,
    DrawingCatalogKind.horizontal,
    DrawingCatalogKind.horizontalRay,
    DrawingCatalogKind.verticalLine,
    DrawingCatalogKind.shortPosition,
    DrawingCatalogKind.longPosition,
    DrawingCatalogKind.fixedVolumeProfile,
    DrawingCatalogKind.ellipse,
    DrawingCatalogKind.priceRectangle,
  };
  static const _drawingFavoritesKey = 'tradelab-drawing-favorites-v1';
  static const _drawingFavoritesVisibleKey =
      'tradelab-drawing-favorites-visible-v1';
  final _drawingFavoritesStorage = const FlutterSecureStorage();
  bool _showFavoriteShortcuts = true;
  bool _placingShort = false;
  bool _placingLongPosition = false;
  bool _placingRectangle = false;
  ChartAnchor? _rectangleFirstCorner;
  final List<ChartPriceRectangle> _rectangles = [];
  List<ChartPriceRectangle> _analysisRectangles = [];
  int? _selectedRectangle;
  bool _draggingRectangle = false;
  PriceRectangleHandle? _rectangleDragHandle;
  ChartPriceRectangle? _rectangleAtDragStart;
  ChartAnchor? _shortEntryAnchor;
  double? _shortStopPrice;
  final List<ChartShortPosition> _shortPositions = [];
  List<ChartShortPosition> _analysisShortPositions = [];
  int? _selectedShort;
  ShortPositionHandle? _draggingShortHandle;
  ChartShortPosition? _shortAtDragStart;
  static const _magnetModeKey = 'tradelab-drawing-magnet-v1';
  ChartMagnetMode _magnetMode = ChartMagnetMode.off;
  var _magnetRevision = 0;
  Future<void> _magnetWrites = Future<void>.value();
  bool _showIndicators = false;
  bool _showVolume = false;
  bool get _volumeVisible => _showVolume && _mode != ChartMode.range;
  String get _volumeTitle => _selectedSymbol.source == TradeSource.ctrader
      ? 'عدد تحديثات السعر' : 'حجم التداول';
  bool _showEma = false;
  bool _showSupertrend = false;
  bool _showBollinger = false;
  ChartOverlayAppearance _overlayAppearance=ChartOverlayAppearance.standard;
  int _bollingerLength = 20;
  double _bollingerFactor = 2;
  int _smaLength = 12, _emaLength = 14, _trendLength = 10;
  double _trendFactor = 3;
  final ChartIndicatorPreferenceWriter _indicatorWriter = ChartIndicatorPreferenceWriter();
  int _indicatorRevision = 0;
  final List<ChartStudy> _activeStudies = [];
  double? _studyFraction;
  double _studyResizeExtent = 1;
  bool _resizingStudies = false;
  double get _effectiveStudyFraction => _studyFraction ?? (_visibleStudies.length <= 1 ? .2 : 1 / 3);
  final Set<ChartStudy> _hiddenStudies = {};
  final Map<ChartStudy,StudyAppearance> _studyAppearance = {};
  final Set<ChartStudy> _studyFavorites = {};
  Future<void> _studyFavoriteWrites=Future.value();
  int _studyFavoriteRevision=0;
  static const _studyFavoritesKey='tradelab-study-favorites-v1';
  List<ChartStudy> get _visibleStudies =>
    _activeStudies.where((study) => !_hiddenStudies.contains(study)).toList(growable: false);
  final Map<ChartStudy, ChartStudyParameters> _studyParameters = {};
  final Map<ChartStudy, ChartStudyScaleTransform> _studyVerticalZoom = {};
  final Map<ChartStudy, double> _studyPaneHeights = {};
  ChartStudyParameters _parametersFor(ChartStudy study) =>
      _studyParameters[study] ?? study.defaults;
  List<TradeCandle>? _displayPrefixSource;
  int? _displayPrefixThrough;
  CandlePrefix? _displayPrefix;

  List<TradeCandle> _stableDisplayPrefix(List<TradeCandle> source) {
    if (!identical(source, _displayPrefixSource) ||
        _displayPrefixThrough != _visibleThrough) {
      _displayPrefixSource = source;
      _displayPrefixThrough = _visibleThrough;
      _displayPrefix = CandlePrefix(source, _visibleThrough);
    }
    return _displayPrefix!;
  }

  final _liveSma=ChartReplayMovingAverage(exponential:false);
  final _liveEma=ChartReplayMovingAverage(exponential:true);
  final _liveTrend=ChartReplaySupertrend();
  final _liveBands=ChartReplayBollinger();
  final _liveStudies=<ChartStudy,ChartReplayStudy>{};

  // Raw and synthetic transforms use distinct generations. Range history
  // is regenerated as a whole and must retain its own list identity.
  Object _liveIndicatorSource(List<TradeCandle> candles){
    if(_mode==ChartMode.range||!_liveRequested)return candles;
    return _mode==ChartMode.heikinAshi?_heikinGeneration:_rawGeneration;
  }

  final _replaySma = ChartReplayMovingAverage(exponential: false);
  final _replayEma = ChartReplayMovingAverage(exponential: true);
  final _replayTrend = ChartReplaySupertrend();
  final _replayBands = ChartReplayBollinger();
  final _replayStudies = <ChartStudy,ChartReplayStudy>{};
  Object _indicatorSource(List<TradeCandle> candles) =>
    identical(candles, _displayPrefix) ? _displayPrefixSource! : candles;

  List<double?>? _smaFor(List<TradeCandle> candles) => !_showIndicators ? null :
    _replay ? _replaySma.valuesFor(candles, _indicatorSource(candles), _smaLength)
      : _liveSma.valuesFor(candles,_liveIndicatorSource(candles),_smaLength);
  List<double?>? _emaFor(List<TradeCandle> candles) => !_showEma ? null :
    _replay ? _replayEma.valuesFor(candles, _indicatorSource(candles), _emaLength)
      : _liveEma.valuesFor(candles,_liveIndicatorSource(candles),_emaLength);
  ChartSupertrendValues? _supertrendFor(List<TradeCandle> candles) =>
    !_showSupertrend ? null : _replay ? _replayTrend.valuesFor(
      candles, _indicatorSource(candles), _trendLength, _trendFactor)
      : _liveTrend.valuesFor(candles,_liveIndicatorSource(candles),_trendLength,_trendFactor);
  ChartBollingerValues? _bollingerFor(List<TradeCandle> candles) =>
    !_showBollinger ? null : _replay ? _replayBands.valuesFor(
      candles, _indicatorSource(candles), _bollingerLength, _bollingerFactor)
      : _liveBands.valuesFor(candles,_liveIndicatorSource(candles),_bollingerLength,_bollingerFactor);

  List<ChartStudyLine> _studyValues(List<TradeCandle> candles, ChartStudy study,
      ChartStudyParameters parameters) {
    if (!_replay) return _liveStudies.putIfAbsent(study,ChartReplayStudy.new)
      .valuesFor(candles,_liveIndicatorSource(candles),study,parameters);
    return _replayStudies.putIfAbsent(study,ChartReplayStudy.new)
      .valuesFor(candles,_indicatorSource(candles),study,parameters);
  }
  bool _showShortLabels = true;
  int _visibleThrough = 60;
  ChartViewport _viewport = const ChartViewport(
    barWidth: 5.5, scrollBars: -5, rightMarginBars: 10);
  ChartPanelSettings _panelSettings = ChartPanelSettings.mobileCompact;
  static const _drawingRailWidth = 48.0;
  static const _drawingRailExpandedKey = 'tradelab-drawing-rail-expanded-v1';
  bool _drawingRailExpanded = true;
  var _drawingRailRevision = 0;
  Future<void> _drawingRailWrites = Future<void>.value();
  bool _panelSettingsOpen = false;
  bool _scaleSettingsOpen = false;
  ChartScaleSettings _scaleSettings = const ChartScaleSettings();
  ChartPriceScale? _manualPriceScale;
  bool _symbolSettingsOpen = false;
  ChartSymbolSettings _symbolSettings = const ChartSymbolSettings();
  bool _panelChartTouched = false;
  static const _panelSettingsKey = 'tradelab-chart-panel-settings-v1';
  static const _scaleSettingsKey = 'tradelab-chart-scale-settings-v1';
  static const _symbolSettingsKey = 'tradelab-chart-symbol-settings-v1';
  static const _indicatorSettingsKey = 'tradelab-chart-indicator-settings-v1';
  final _panelSettingsStorage = const FlutterSecureStorage();
  final _priceScaleMemo=ChartPriceScaleMemo();
  final _bookmarkMemo=ChartBookmarkMemo();
  ChartBookmarkBook? _bookmarks;
  bool _bookmarkLoading=false;
  late final Future<void> _bookmarkRestore;
  Future<void> _restoreBookmarks()async{
    try{
      final book=ChartBookmarkBook.decode(await _panelSettingsStorage.read(key:ChartBookmarkBook.storageKey));
      if(mounted)setState(()=>_bookmarks=book);
    }catch(_){
      // A failed or corrupt read must not be replaced by an empty book.
    }
  }
  ChartTouchGesture _touchGesture = ChartTouchGesture();
  late final AnimationController _momentum;
  double _previousMomentumX = 0;
  double _momentumPlotWidth = 1;
  double _gestureFocalX = 0;
  Offset? _crosshair;
  double? _studyCrosshairX;
  double? get _sharedCrosshairX => _crosshair?.dx ?? _studyCrosshairX;

  void _resizePlot(double width, int candleCount) {
    final oldWidth = _momentumPlotWidth;
    if (width == oldWidth || !width.isFinite || width <= 0) return;
    _momentum.stop();
    if (oldWidth > 1) {
      final previous = _viewport;
      final touch = _sharedCrosshairX;
      final inspection = touch == null ? null : ChartCrosshairSnap.resolve(
        viewport: previous, touchX: touch, plotWidth: oldWidth,
        candleCount: candleCount).index;
      _viewport = previous.resized(oldWidth: oldWidth, newWidth: width,
        candleCount: candleCount, inspectedIndex: inspection);
      _remapInspection(previous, _viewport, oldWidth, width, candleCount);
    }
    _momentumPlotWidth = width;
  }

  void _remapInspection(ChartViewport previous,ChartViewport next,
      double oldWidth,double newWidth,int count){
    final x=_sharedCrosshairX;
    if(x==null)return;
    final mapped=ChartCrosshairSnap.remap(previous:previous,next:next,
      touchX:x,oldWidth:oldWidth,newWidth:newWidth,candleCount:count);
    if(mapped==null){
      _crosshair=null;_studyCrosshairX=null;
    }else if(_crosshair case final point?){
      _crosshair=Offset(mapped,point.dy);
    }else{
      _studyCrosshairX=mapped;
    }
  }
  Timer? _replayTimer;
  ReplayPlaybackSpeed _replaySpeed = ReplayPlaybackSpeed.normal;
  final ReplayTrainingSession _training = ReplayTrainingSession();
  final ChartFrameProfiler _frameProfiler = ChartFrameProfiler();
  String _trainingSessionId = '';
  String _trainingSourceKey = '';
  bool _trainingEverTraded = false;
  Future<ReplayCheckpoint?>? _previousReplayCheckpoint;
  String? _replayCheckpointScopeAtStart;
  static const _replayCheckpointKey = 'tradelab-replay-checkpoint-v1';
  Future<void> _replayCheckpointWrites = Future<void>.value();
  Timer? _trainingSaveDebounce;
  Future<void> _trainingSaveQueue = Future<void>.value();
  Timer? _closedCandleTimer;
  bool _refreshingClosedCandles = false;
  final _refreshState = ChartRefreshState();
  late final _barCloseClock = ChartBarCloseClock(
    () => widget.controller.marketNowUtc().millisecondsSinceEpoch,
  );

  ChartBarCloseWindow? _barCloseWindow() {
    final verified = _refreshState.verifiedAt;
    if (!widget.active || !_alertForeground || _replay ||
        _mode != ChartMode.candles ||
        _selectedSymbol.source != TradeSource.binance ||
        !_scaleSettings.countdown ||
        _scaleSettings.symbolLabel == ChartPriceLabelMode.hidden ||
        _viewport.scrollBars > 1 ||
        _loading || _loadError != null || _refreshState.message != null ||
        verified == null || _actualBars.isEmpty) return null;
    return ChartBarCloseWindow.binance(
      timeframe: _timeframe,
      lastClosedOpenMs: _actualBars.last.timestamp,
      verifiedMs: verified.millisecondsSinceEpoch,
    );
  }
  late final ChartAlertBook _priceAlerts = ChartAlertBook(
    read: () => _panelSettingsStorage.read(key: 'tradelab-price-alerts-v1'),
    write: (value) => _panelSettingsStorage.write(key: 'tradelab-price-alerts-v1', value: value));
  String get _alertScope => '${_selectedSymbol.source.name}:${_selectedSymbol.source == TradeSource.ctrader ? widget.controller.accountId : "public"}:$_symbol:$_timeframe';
  bool _playing = false;
  final List<ChartHorizontalLevel> _levels = [];
  final List<ChartPattern> _patterns = [];
  final List<_DrawingSnapshot> _lineUndo = [];
  final List<_DrawingSnapshot> _lineRedo = [];
  List<ChartHorizontalLevel> _analysisLevels = [];
  List<ChartPattern> _analysisPatterns = [];
  ChartAnchor? _pendingAnchor;
  ChartAnchor? _secondChannelAnchor;
  int? _selectedLine;
  int? _selectedPattern;
  bool _draggingLine = false;
  double? _lineAtDragStart;
  bool get _editingDrawing => _draggingLine || _draggingPattern ||
      _draggingRectangle || _draggingShortHandle != null;

  final Map<int, Offset> _chartPointerOrigins = {};

  void _finishDrawingDrag() {
    _draggingLine = false;
    _lineAtDragStart = null;
    _draggingPattern = false;
    _patternAtDragStart = null;
    _draggedEndpoint = null;
    _draggingShortHandle = null;
    _shortAtDragStart = null;
    _draggingRectangle = false;
    _rectangleDragHandle = null;
    _rectangleAtDragStart = null;
  }
  bool _draggingPattern = false;
  ChartPattern? _patternAtDragStart;
  ChartAnchorEndpoint? _draggedEndpoint;
  double _gestureFocalY = 0;

  TradeSymbol get _selectedSymbol => tradeSymbols.firstWhere((s) => s.code == _symbol);
  bool get _liveRequested => _selectedSymbol.source == TradeSource.binance ||
      widget.controller.ctraderConnected;
  bool get _rangeSourceSupported => _selectedSymbol.source == TradeSource.ctrader;

  CTraderAccount? get _selectedBrokerAccount {
    final accountId = widget.controller.accountId;
    if (accountId == null) return null;
    for (final account in widget.controller.accounts) {
      if (account.id == accountId) return account;
    }
    return null;
  }

  String _utcMinuteLabel(int timestampMs) {
    final date = DateTime.fromMillisecondsSinceEpoch(
        timestampMs, isUtc: true);
    return '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')} UTC';
  }

  /// A read-only OAuth session is NOT proof the market feed is current.
  /// Never display a green "real data" badge for a historical M1 chart
  /// that stopped advancing hours ago.
  bool get _ctraderTimeCandlesStale {
    if (_selectedSymbol.source != TradeSource.ctrader ||
        _mode == ChartMode.range || _actualTimestamps.isEmpty) return false;
    final last = _actualTimestamps.last;
    final interval = switch (_timeframe) {
      '1m' => 1, '2m' => 2, '3m' => 3, '5m' => 5,
      '15m' => 15, '30m' => 30, '1h' => 60,
      '4h' => 240, '1D' => 1440, '1W' => 10080,
      '1M' => 43200, _ => 1,
    };
    final lag = DateTime.now().toUtc().millisecondsSinceEpoch - last;
    return lag > math.max(interval * 3, 10) * 60000;
  }

  String get _marketEvidenceLabel {
    if (!_liveRequested) return 'اربط حساب cTrader لعرض شموع الذهب والفوركس الحقيقية';
    if (_loading) return 'جار تحميل الأسعار من المصدر';
    if (_loadError != null) return 'تعذر التحقق من مصدر الأسعار';
    if (_refreshState.message != null) return 'عرض آخر تاريخ موثق · ${_refreshState.message}';
    if (_selectedSymbol.source == TradeSource.ctrader) {
      final account = _selectedBrokerAccount;
      final broker = account?.broker.isNotEmpty == true
          ? account!.broker : 'الوسيط المرتبط';
      final mode = account?.isLive == true ? 'حقيقي' : 'تجريبي';
      if (_mode == ChartMode.range && _rangeHistoryTicks.isNotEmpty) {
        return 'BID cTrader · $broker ($mode) · آخر تيك '
            '${_utcMinuteLabel(_rangeHistoryTicks.last.timestamp)}';
      }
      if (_actualTimestamps.isNotEmpty) {
        return 'شموع cTrader · $broker ($mode) · آخر شمعة '
            '${_utcMinuteLabel(_actualTimestamps.last)}'
            '${_ctraderTimeCandlesStale ? ' · بيانات متأخرة' : ''}';
      }
      return 'لم تصل شموع موثقة من cTrader لهذا الرمز';
    }
    return _actualTimestamps.isEmpty ? 'لم تصل شموع موثقة من Binance' :
      'شموع Binance · آخر شمعة ${_utcMinuteLabel(_actualTimestamps.last)}';
  }
  int? get _rangeProjectionIndex =>
      _mode == ChartMode.range && !_replay &&
          _actualRange.length == _closedRangeBarCount + 1
      ? _closedRangeBarCount : null;

  int get _totalBars {
    if (!_liveRequested) return 0;
    // Replay counts completed Range bars only; an optional forming candle
    // remains visible on the live chart, never in the training ledger.
    return _mode == ChartMode.range
        ? _closedRangeBarCount
        : _actualBars.length;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _frameProfiler.attach();
    _priceAlerts.addListener(_onAlertBookChanged);
    unawaited(_priceAlerts.restore());
    _bookmarkRestore=_restoreBookmarks();
    unawaited(_loadDrawingFavorites());
    unawaited(_loadDrawingRailExpanded());
    unawaited(_loadMagnetMode());
    unawaited(_loadPanelSettings());
    unawaited(_loadScaleSettings());
    unawaited(_loadSymbolSettings());
    unawaited(_loadIndicatorSettings());
    unawaited(_loadStudyFavorites());
    unawaited(_loadTimeframeFavorites());
    _momentum = AnimationController.unbounded(vsync: this)
      ..addListener(_tickMomentum);
    _linkedBefore = widget.controller.ctraderConnected;
    _ctraderScopeBefore = widget.controller.ctraderScope;
    widget.controller.addListener(_onMarketUpdate);
    widget.symbolRequest?.addListener(_onSymbolRequest);
    // Poll verified market data only on the active chart outside Replay.
    _closedCandleTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshMarketData()),
    );
    // Binance does not require a cTrader session. Load its chart immediately
    // when selected, even on a device that has never linked a broker.
    if (_liveRequested) Future.microtask(_loadRealHistory);
  }

  Future<void> _loadDrawingFavorites() async {
    try {
      final stored = await _drawingFavoritesStorage.read(
          key: _drawingFavoritesKey);
      final savedVisibility = await _drawingFavoritesStorage.read(
          key: _drawingFavoritesVisibleKey);
      if (!mounted) return;
      setState(() {
        if (stored != null) {
          _favoriteDrawingTools
            ..clear()
            ..addAll(DrawingFavoritesCodec.decode(stored));
        }
        if (savedVisibility != null) {
          _showFavoriteShortcuts = savedVisibility == 'true';
        }
      });
    } catch (_) {
      // Drawing access must remain usable on devices without a secure store.
    }
  }

  Future<void> _persistDrawingFavorites() async {
    try {
      await _drawingFavoritesStorage.write(
        key: _drawingFavoritesKey,
        value: DrawingFavoritesCodec.encode(_favoriteDrawingTools),
      );
    } catch (_) {
      // A storage error must not interrupt chart gestures or drawing selection.
    }
  }

  Future<void> _persistDrawingFavoriteVisibility() async {
    try {
      await _drawingFavoritesStorage.write(
        key: _drawingFavoritesVisibleKey,
        value: _showFavoriteShortcuts.toString(),
      );
    } catch (_) {
      // The visible state remains effective for the active chart session.
    }
  }

  Future<void> _loadPanelSettings() async {
    try {
      final saved = await _panelSettingsStorage.read(key: _panelSettingsKey);
      if (saved == null || !mounted) return;
      final loaded = ChartPanelSettings.decode(saved);
      setState(() {
        _panelSettings = loaded;
        _viewport = _viewport.withRightMarginBars(loaded.rightMarginBars.toDouble());
      });
    } catch (_) {
      // Keep readable defaults when secure storage is unavailable.
    }
  }

  Future<void> _savePanelSettings(ChartPanelSettings settings) async {
    try {
      await _panelSettingsStorage.write(
        key: _panelSettingsKey, value: settings.encode());
    } catch (_) {
      // The chart still uses the committed settings for this session.
    }
  }

  Future<void> _loadScaleSettings() async {
    try {
      final stored = await _panelSettingsStorage.read(key: _scaleSettingsKey);
      if (stored != null && mounted) {
        setState(() {
          _scaleSettings = ChartScaleSettings.decode(stored);
          _manualPriceScale = null;
        });
      }
    } catch (_) {
      // Invalid/older local preferences must never block a real chart.
    }
  }

  Future<void> _saveScaleSettings(ChartScaleSettings settings) async {
    try {
      await _panelSettingsStorage.write(
        key: _scaleSettingsKey, value: settings.encode());
    } catch (_) {
      // Keep committed in-memory preferences if the device store is locked.
    }
  }

  Future<void> _loadSymbolSettings() async {
    final initial = _symbolSettings;
    try {
      final stored = await _panelSettingsStorage.read(key: _symbolSettingsKey);
      if (stored != null && mounted && identical(initial, _symbolSettings)) {
        setState(() => _symbolSettings = ChartSymbolSettings.decode(stored));
      }
    } catch (_) {
      // Preserve a functioning chart if local device storage is unavailable.
    }
  }

  Future<void> _saveSymbolSettings(ChartSymbolSettings settings) async {
    try {
      await _panelSettingsStorage.write(
        key: _symbolSettingsKey, value: settings.encode());
    } catch (_) {
      // A committed in-memory setting remains valid for this chart session.
    }
  }

  Future<void> _loadStudyFavorites() async {
    final revision=_studyFavoriteRevision;
    try{
      final raw=await _panelSettingsStorage.read(key:_studyFavoritesKey);
      if(raw==null||!mounted||revision!=_studyFavoriteRevision)return;
      final decoded=jsonDecode(raw);
      if(decoded is! List)return;
      setState(()=>_studyFavorites.addAll(ChartStudy.values.where((s)=>decoded.contains(s.name))));
    }catch(_){}
  }

  void _toggleStudyFavorite(ChartStudy study){
    _studyFavoriteRevision++;
    setState((){if(!_studyFavorites.add(study))_studyFavorites.remove(study);});
    final snapshot=jsonEncode(ChartStudy.values.where(_studyFavorites.contains).map((s)=>s.name).toList());
    _studyFavoriteWrites=_studyFavoriteWrites.then((_)async{
      try{await _panelSettingsStorage.write(key:_studyFavoritesKey,value:snapshot);}catch(_){}
    });
  }

  Future<void> _loadIndicatorSettings() async {
    final revision = _indicatorRevision;
    try {
      final stored = await _panelSettingsStorage.read(key: _indicatorSettingsKey);
      if (stored == null || !mounted || revision != _indicatorRevision) return;
      final settings = ChartIndicatorPreferences.decode(stored);
      setState(() => _applyIndicatorPreferences(settings));
    } catch (_) {
      // Keep the current session usable when local storage is unavailable.
    }
  }

  void _applyIndicatorPreferences(ChartIndicatorPreferences settings) {
    _showIndicators = settings.sma;
    _showVolume = settings.volume;
    _showEma = settings.ema;
    _showSupertrend = settings.supertrend;
    _showBollinger = settings.bollinger;
    _overlayAppearance=settings.overlayAppearance;
    _bollingerLength = settings.bollingerLength;
    _bollingerFactor = settings.bollingerFactor;
    _studyFraction = settings.studyFraction;
    _smaLength = settings.smaLength;
    _emaLength = settings.emaLength;
    _trendLength = settings.trendLength;
    _trendFactor = settings.trendFactor;
    _activeStudies
      ..clear()
      ..addAll(settings.active);
    _studyParameters
      ..clear()
      ..addAll(settings.parameters);
    _studyPaneHeights
      ..clear()
      ..addAll(settings.paneHeights);
    _hiddenStudies
      ..clear()
      ..addAll(settings.hiddenStudies);
    _studyAppearance
      ..clear()
      ..addAll(settings.appearance);
    _studyVerticalZoom.clear();
  }

  ChartIndicatorPreferences _captureIndicatorPreferences() => ChartIndicatorPreferences(
      sma: _showIndicators, ema: _showEma, supertrend: _showSupertrend,
      volume: _showVolume,
      bollinger: _showBollinger, bollingerLength: _bollingerLength,
      bollingerFactor: _bollingerFactor,
      smaLength: _smaLength, emaLength: _emaLength,
      trendLength: _trendLength, trendFactor: _trendFactor,
      active: _activeStudies, parameters: _studyParameters,
      studyFraction: _studyFraction, paneHeights: _studyPaneHeights,
      hiddenStudies: _hiddenStudies, appearance:_studyAppearance,
      overlayAppearance:_overlayAppearance,
    );

  void _indicatorChanged(VoidCallback change) {
    _indicatorRevision++;
    setState(change);
    _persistIndicators();
  }

  void _persistIndicators() {
    unawaited(_indicatorWriter.save(_captureIndicatorPreferences(), (encoded) =>
      _panelSettingsStorage.write(key: _indicatorSettingsKey, value: encoded)));
  }

  Widget _studyResizeHandle() {
    final colors = Theme.of(context).colorScheme;
    void finish() {
      if (!_resizingStudies) return;
      setState(() => _resizingStudies = false);
      _persistIndicators();
    }
    return Semantics(
      label: 'تغيير ارتفاع لوحات المؤشرات',
      hint: 'اسحب للأعلى أو الأسفل، أو انقر مرتين لإعادة الحجم',
      onIncrease: () => _indicatorChanged(() => _studyFraction =
        (_effectiveStudyFraction + .05).clamp(.15, .5).toDouble()),
      onDecrease: () => _indicatorChanged(() => _studyFraction =
        (_effectiveStudyFraction - .05).clamp(.15, .5).toDouble()),
      child: GestureDetector(
        key: const Key('chart-study-resize-handle'),
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) {
          _momentum.stop();
          _indicatorRevision++;
          setState(() {
            _resizingStudies = true;
            _crosshair = null;
            _studyCrosshairX = null;
          });
        },
        onVerticalDragUpdate: (details) {
          if (!details.delta.dy.isFinite || _studyResizeExtent <= 1) return;
          final next = (_effectiveStudyFraction -
            details.delta.dy / _studyResizeExtent).clamp(.15, .5).toDouble();
          if (next != _effectiveStudyFraction) {
            setState(() => _studyFraction = next);
          }
        },
        onVerticalDragEnd: (_) => finish(),
        onVerticalDragCancel: finish,
        onDoubleTap: () => _indicatorChanged(() => _studyFraction = null),
        child: Container(height: 14, width: double.infinity,
          decoration: BoxDecoration(color: colors.surface,
            border: Border(top: BorderSide(color: colors.outlineVariant))),
          alignment: Alignment.center,
          child: Container(width: 36, height: 3,
            decoration: BoxDecoration(
              color: _resizingStudies ? TradeColors.blue : colors.onSurfaceVariant,
              borderRadius: BorderRadius.circular(3)))),
      ),
    );
  }

  void _changeStudyVisibility(VoidCallback change) {
    _momentum.stop();
    _indicatorChanged(() {
      change();
      _crosshair = null;
      _studyCrosshairX = null;
    });
  }

  double _paneHeightFactor(ChartStudy study) => _studyPaneHeights[study] ?? 1;

  void _setPaneHeight(ChartStudy study, double value) {
    if (!_activeStudies.contains(study) || !value.isFinite) return;
    final factor = value.clamp(ChartIndicatorPreferences.minPaneHeight,
      ChartIndicatorPreferences.maxPaneHeight).toDouble();
    if ((factor - 1).abs() < .001) {
      _studyPaneHeights.remove(study);
    } else {
      _studyPaneHeights[study] = factor;
    }
  }

  Widget _individualStudyHandle(ChartStudy study, double baseHeight) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'ارتفاع ${study.title}',
      hint: 'اسحب رأسيًا أو انقر مرتين لإعادة الحجم',
      onIncrease: () => _indicatorChanged(() =>
        _setPaneHeight(study, _paneHeightFactor(study) + .15)),
      onDecrease: () => _indicatorChanged(() =>
        _setPaneHeight(study, _paneHeightFactor(study) - .15)),
      child: GestureDetector(
        key: Key('study-pane-resize-${study.name}'),
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) {
          _momentum.stop();
          _indicatorRevision++;
          setState(() { _crosshair = null; _studyCrosshairX = null; });
        },
        onVerticalDragUpdate: (d) {
          if (!d.delta.dy.isFinite || baseHeight <= 0) return;
          setState(() => _setPaneHeight(study,
            _paneHeightFactor(study) + d.delta.dy / baseHeight));
        },
        onVerticalDragEnd: (_) => _persistIndicators(),
        onVerticalDragCancel: _persistIndicators,
        onDoubleTap: () => _indicatorChanged(() => _studyPaneHeights.remove(study)),
        child: SizedBox(height: 14, width: 72,
          child: Center(child: Container(width: 28, height: 3,
            decoration: BoxDecoration(color: colors.onSurfaceVariant.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(3))))),
      ),
    );
  }

  ChartViewport _freshViewport() {
    _manualPriceScale = null;
    return ChartViewport(rightMarginBars: _panelSettings.rightMarginBars.toDouble());
  }

  // Pause animation and training playback when the chart becomes inactive.
  // Resume only closed-bar synchronization, never unattended Replay.
  void _pauseChartActivity(){
    _barCloseClock.configure(null);
    _marketRefreshEpoch++;
    _pendingAutoRangeFrame = null;
    _autoRangeRequest++;
    _pendingReplayFrame = null;
    _replayFrameRequest++;
    _momentum.stop();
    if (_playing) _stopPlayback();
    if (_replay) _recordTraining();
  }

  void _scheduleForegroundRefresh(){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted&&widget.active&&_alertForeground){
        unawaited(_refreshMarketData());
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChartScreen oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.active&&!widget.active){
      _pauseChartActivity();
    }else if(!oldWidget.active&&widget.active){
      _scheduleForegroundRefresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(!mounted)return;
    if(state==AppLifecycleState.resumed){
      if(widget.active)_scheduleForegroundRefresh();
    }else{
      if(_playing || _pendingReplayFrame != null){setState(_pauseChartActivity);}
      else{_pauseChartActivity();}
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _momentum.stop();
  }

  void _tickMomentum() {
    if (!mounted || _loading || !widget.active || !_alertForeground) {
      _momentum.stop();
      return;
    }
    final deltaX = _momentum.value - _previousMomentumX;
    _previousMomentumX = _momentum.value;
    if (deltaX.abs() < 0.000001) return;
    final count = _displayCandles.length;
    if (count < 2) {
      _momentum.stop();
      return;
    }
    final next = _viewport.pan(
        deltaX: deltaX,
        plotWidth: _momentumPlotWidth,
        candleCount: count);
    if (next == _viewport) {
      // The chart reached its historical or future-whitespace bound.
      _momentum.stop();
      return;
    }
    setState(() => _viewport = next);
    _prefetchOlderAtEdge(_momentumPlotWidth, count);
  }

  /// Collapsed panes retain their calculation and presentation preferences,
  /// but take a compact row instead of leaving a blank plot.
  Widget _studyStack(List<ChartStudy> studies,List<TradeCandle> candles,int expandedCount){
    return LayoutBuilder(builder:(context,constraints){
      final paneHeight=math.max(84.0,(constraints.maxHeight-
        (studies.length-expandedCount)*36)/math.max(1,math.min(expandedCount,2)));
      return ListView.builder(key:const Key('chart-study-stack'),padding:EdgeInsets.zero,
        itemCount:studies.length,itemBuilder:(context,index){
          final study=studies[index],parameters=_parametersFor(studies[index]);
          final style=_studyAppearance[study]??StudyAppearance.standard;
          if(style.collapsed){
            return SizedBox(key:Key('study-pane-frame-${study.name}'),height:36,
              child:Material(color:Theme.of(context).colorScheme.surface,
                child:InkWell(key:Key('study-expand-${study.name}'),
                  onTap:(){
                    _momentum.stop();
                    _indicatorChanged((){
                      final next=style.copyWith(collapsed:false);
                      if(next.isDefault){_studyAppearance.remove(study);}
                      else{_studyAppearance[study]=next;}
                    });
                  },
                  child:Row(children:[
                    const SizedBox(width:8),
                    Expanded(child:Text(study.titleFor(parameters),maxLines:1,
                      overflow:TextOverflow.ellipsis,textDirection:TextDirection.ltr,
                      style:const TextStyle(fontSize:11))),
                    const Icon(Icons.expand_more,size:20),
                    const SizedBox(width:12),
                  ]))));
          }
          final height=math.max(84.0,paneHeight*_paneHeightFactor(study));
          return SizedBox(key:Key('study-pane-frame-${study.name}'),height:height,
            child:Stack(fit:StackFit.expand,children:[
              _interactiveStudyPane(study:study,parameters:parameters,candles:candles,
                plotWidth:math.max(1.0,constraints.maxWidth-61)),
              if(expandedCount>1)
                Positioned(bottom:0,left:0,right:61,child:Align(
                  alignment:Alignment.bottomCenter,child:_individualStudyHandle(study,paneHeight))),
            ]));
        });
    });
  }

  Widget _interactiveStudyPane({
    required ChartStudy study,
    required ChartStudyParameters parameters,
    required List<TradeCandle> candles,
    required double plotWidth,
  }) {
    return Listener(
      onPointerDown: (_) => _momentum.stop(),
      child: GestureDetector(
      key: Key('chart-study-gesture-${study.name}'),
      behavior: HitTestBehavior.opaque,
      onScaleStart: (_) {
        _momentum.stop();
        _touchGesture = ChartTouchGesture();
      },
      onScaleUpdate: (details) {
        if (!details.localFocalPoint.isFinite) return;
        final next = _touchGesture.update(
          viewport: _viewport, pointerCount: details.pointerCount,
          focalX: details.localFocalPoint.dx, scale: details.scale,
          deltaX: details.focalPointDelta.dx, plotWidth: plotWidth,
          candleCount: candles.length);
        if (details.pointerCount > 1 && _sharedCrosshairX != null) {
          setState(() { _crosshair = null; _studyCrosshairX = null; });
        }
        if (_touchGesture.ignoredPointerTransition) return;
        if (details.pointerCount == 1 && _sharedCrosshairX != null) {
          setState(() {
            _crosshair = null;
            _studyCrosshairX = details.localFocalPoint.dx.clamp(0.0, plotWidth).toDouble();
          });
          return;
        }
        if (next == _viewport) return;
        setState(() => _viewport = next);
        _prefetchOlderAtEdge(plotWidth, candles.length);
      },
      onScaleEnd: (details) {
        final velocity = details.velocity.pixelsPerSecond.dx;
        if (chartShouldFling(horizontalVelocity: velocity,
            horizontalTravel: _touchGesture.horizontalTravel,
            candleCount: candles.length, multiTouch: _touchGesture.hadMultiTouch,
            editingDrawing: _sharedCrosshairX != null,
            reducedMotion: MediaQuery.disableAnimationsOf(context))) {
          _startMomentum(velocity, plotWidth);
        }
      },
      onLongPressStart: (details) {
        if (candles.isEmpty || !details.localPosition.isFinite ||
            details.localPosition.dx<0 || details.localPosition.dx > plotWidth) return;
        _momentum.stop();
        setState(() {
          _crosshair = null;
          _studyCrosshairX = details.localPosition.dx;
        });
      },
      onLongPressMoveUpdate: (details) {
        if (_studyCrosshairX != null && details.localPosition.isFinite) {
          setState(() => _studyCrosshairX =
            details.localPosition.dx.clamp(0.0, plotWidth).toDouble());
        }
      },
      // Like TradingView mobile, lifting the finger retains inspection.
      onTap: () {
        if (_sharedCrosshairX != null) {
          setState(() { _crosshair = null; _studyCrosshairX = null; });
        }
      },
      child: ChartStudyPane(
        key: Key('chart-native-study-pane-${study.name}'),
        study: study, parameters: parameters,
        lines: _studyValues(candles, study, parameters),
        viewport: _viewport, candleCount: candles.length,
        crosshairX: _sharedCrosshairX, panel: _panelSettings,
        timestamps: _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps,
        scaleTransform: _studyVerticalZoom[study] ?? ChartStudyScaleTransform.automatic,
        appearance:_studyAppearance[study]??StudyAppearance.standard,
        onAxisZoom: (dy,anchor) {
          if (!dy.isFinite||!anchor.isFinite) return;
          _momentum.stop();
          setState(() {
            _crosshair = null; _studyCrosshairX = null;
            _studyVerticalZoom[study] = (_studyVerticalZoom[study] ??
              ChartStudyScaleTransform.automatic).drag(dy,anchor);
          });
        },
        onAxisReset: () {
          _momentum.stop();
          setState(() {
            _crosshair = null;
            _studyCrosshairX = null;
            _studyVerticalZoom.remove(study);
          });
        },
      ),
    ));
  }

  Widget _timeAxisGesture(double plotWidth, int count, {required Widget child}) =>
    ChartTimeAxisGesture(
      key: const Key('chart-time-axis-gesture'),
      plotWidth: plotWidth,
      onStart: () {
        _momentum.stop();
        if (_crosshair != null || _studyCrosshairX != null) {
          setState(() { _crosshair = null; _studyCrosshairX = null; });
        }
      },
      onZoom: (dx, anchorX) {
        final next = _viewport.dragTimeAxis(deltaX: dx, anchorX: anchorX,
          plotWidth: plotWidth, candleCount: count);
        if (next == _viewport) return;
        setState(() => _viewport = next);
        _prefetchOlderAtEdge(plotWidth, count);
      },
      onReset: () {
        _momentum.stop();
        setState(() {
          _crosshair = null;
          _studyCrosshairX = null;
          _viewport = _viewport.resetTimeScale(
            plotWidth: plotWidth, candleCount: count);
        });
      },
      child: child,
    );

  void _startMomentum(double horizontalVelocity, double plotWidth) {
    _momentum.stop();
    _previousMomentumX = 0;
    _momentumPlotWidth = plotWidth;
    // Pixels/second, signed like the finger. The friction simulation is
    // cancelable by the next gesture; price data never changes with motion.
    _momentum.animateWith(FrictionSimulation(
        0.08, 0, horizontalVelocity.clamp(-5000.0, 5000.0).toDouble()));
  }

  void _prefetchOlderAtEdge(double plotWidth, int count) {
    if (!_liveRequested || _loading || _olderLoading || _historyExhausted ||
        _hasReplayIntrabarInterval ||
        _olderLoadError != null || count <= 0 ||
        _viewport.scrollBars <= count - plotWidth / _viewport.barWidth - 25) {
      return;
    }
    if (_mode == ChartMode.range) {
      // Rebuilding Range from an earlier BID origin changes all bar indices.
      // Do not silently relocate a practice entry while a trade is recorded.
      if (_replay && _training.trades.isNotEmpty) return;
      if (_rangeHistoryTicks.isNotEmpty && _rangeFirstTickIndex == 0) {
        unawaited(_loadOlderRangeHistory());
      }
    } else if (_actualBars.isNotEmpty) {
      unawaited(_loadOlderHistory());
    }
  }

  void _onMarketUpdate() {
    final linked = widget.controller.ctraderConnected;
    final changedScope = _ctraderScopeBefore != widget.controller.ctraderScope;
    if (_linkedBefore != linked || changedScope) {
      _rangeBidCache.clear();
      _rangeBidCachedAt.clear();
      _rangePointCache.clear();
      _linkedBefore = linked;
      _ctraderScopeBefore = widget.controller.ctraderScope;
      if (_selectedSymbol.source != TradeSource.ctrader) return;
      _momentum.stop();
      // Never carry another broker account's drawings into this account.
      _resetDrawingObjects();
      if (linked && _selectedSymbol.source == TradeSource.ctrader) {
        _loadRealHistory();
      }
      if (!linked && _selectedSymbol.source == TradeSource.ctrader) {
        _loadRevision++;
        _recordTraining();
        _stopPlayback();
        _clearReplayIntrabarWindow();
        _replay = false;
        _training.clear();
        _trainingEverTraded = false;
        _actualBars = [];
        _replaceActualCandles([]);
        _actualTimestamps = [];
        _actualRange = [];
        _closedRangeBarCount = 0;
        _rangeHistoryTicks = [];
        _rangeFirstTickIndex = 0;
        _rangeTimeline = null;
        _rangeVerifiedThroughMs = null;
        _rangeBarEndTickIndices = [];
        _rangeBarTimestamps = [];
        _rangeOlderCursorMs = null;
        _olderCursorMs = null;
        _historyExhausted = false;
        _olderLoading = false;
        _olderLoadError = null;
        _loadError = null;
        _refreshState.reset();
        _loading = false;
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _loadRealHistory() async {
    if (_replay) _recordTraining();
    _momentum.stop();
    final revision = ++_loadRevision;
    if (!mounted) return;
    final sourceSymbol = _selectedSymbol;
    final sourceTimeframe = _timeframe;
    final sourceAccount = sourceSymbol.source == TradeSource.ctrader
        ? widget.controller.accountId : null;
    setState(() {
      _stopPlayback();
      if (_replay) {
        _levels..clear()..addAll(_analysisLevels);
        _patterns..clear()..addAll(_analysisPatterns);
        _shortPositions..clear()..addAll(_analysisShortPositions);
        _rectangles..clear()..addAll(_analysisRectangles);
      }
      _clearReplayIntrabarWindow();
      _replay = false;
      _training.clear();
      _trainingEverTraded = false;
      _loading = true;
      // Invalidate the previous history request's UI state. Its finally block
      // intentionally ignores stale revisions, so reset the spinner here.
      _olderLoading = false;
      _loadError = null;
      _refreshState.reset();
      _historyExhausted = false;
      _olderCursorMs = null;
      _olderLoadError = null;
      _actualBars = [];
      _replaceActualCandles([]);
      _actualTimestamps = [];
      _actualRange = [];
      _closedRangeBarCount = 0;
      _rangeHistoryTicks = [];
      _rangeFirstTickIndex = 0;
      _rangeTimeline = null;
      _rangeVerifiedThroughMs = null;
      _rangeBarEndTickIndices = [];
      _rangeBarTimestamps = [];
      _rangeOlderCursorMs = null;
      _patterns.clear();
      _analysisPatterns = [];
      _analysisLevels = [];
      _pendingAnchor = null;
      _secondChannelAnchor = null;
      _selectedPattern = null;
    });
    try {
      if (_mode == ChartMode.range) {
        if (!_rangeSourceSupported) {
          throw const MarketDataException('شموع المدى الحقيقية متاحة حاليًا لرموز cTrader فقط؛ لا تتوفر تيكات Binance لهذا الوضع.');
        }
        final account = widget.controller.accountId;
        if (account == null) {
          throw const MarketDataException(
              'لا يوجد حساب cTrader محدد. افتح الحساب وأعد الاتصال.');
        }
        final symbol = _selectedSymbol;
        final cacheKey = '$account:${symbol.code}';
        var point = _rangePointCache[cacheKey];
        if (point == null) {
          point = await widget.controller.pointSize(symbol);
          if (revision != _loadRevision || !mounted) return;
          if (!point.isFinite || point <= 0) {
            throw const MarketDataException(
                'دقة تسعير رمز cTrader غير صالحة لإنشاء شموع المدى.');
          }
          _rangePointCache[cacheKey] = point;
        }
        final windowEnd = widget.controller.marketNowUtc()
            .subtract(_rangeHistoryLag).millisecondsSinceEpoch;
        final snapshot = await RangeStartupLoader.load(
          endMs: windowEnd,
          priceDistance: _rangeTicks * point,
          getTicks: (fromMs, toMs) async {
            if (revision != _loadRevision || !mounted) {
              throw const MarketDataException('تغير الشارت أثناء تحميل تيكات المدى.');
            }
            List<MarketTick>? verified;
            try {
              verified = await RangeTickStore.readCoveredInterval(
                account, symbol.code, fromMs: fromMs, toMs: toMs);
            } catch (_) {
              // Missing or damaged archive is not a market data source.
            }
            if (verified != null) return verified;
            final fetched = await widget.controller.rangeTicksBetween(
              symbol, fromMs: fromMs, toMs: toMs);
            if (revision != _loadRevision || !mounted) {
              throw const MarketDataException('تغير الحساب أثناء تحميل المدى.');
            }
            // Every page is certified by the broker before recording its
            // exact time coverage. Short windows must never claim six days.
            unawaited(RangeTickStore.archiveVerifiedWindow(
              account, symbol.code, fetched,
              fromMs: fromMs, toMs: toMs,
            ).then<void>((_) {}, onError: (Object _, StackTrace __) {}));
            return fetched;
          },
          onSnapshot: (page) async {
            if (revision != _loadRevision || !mounted) return;
            // Display authentic BID Range bars as soon as a short interval
            // completes. Continue widening history only if too few bars
            // formed to make the chart useful.
            setState(() {
              _rangeHistoryTicks = page.ticks;
              _rangeTimeline = page.timeline;
              _rangeVerifiedThroughMs = page.toMs;
              _rangeOlderCursorMs = page.fromMs - 1;
              _actualRange = page.timeline.bars;
              _closedRangeBarCount = page.timeline.closedBarCount;
              _rangeBarEndTickIndices = page.timeline.endTickIndices;
              _rangeBarTimestamps = page.timeline.endTimestamps;
            });
          },
        );
        if (revision != _loadRevision || !mounted) return;
        if (snapshot == null) {
          throw const MarketDataException(
              'لم تصل تيكات BID موثقة من cTrader خلال آخر 6 أيام. '
              'تحقق من اتصال الحساب وتوفر تاريخ التيكات لدى الوسيط.');
        }
      } else {
        // Render verified, account-scoped history immediately on a return to
        // this symbol. A recently synchronized cache needs no new OHLC call.
        List<MarketBar> cached = const [];
        var fresh = false;
        try {
          cached = await MarketCandleStore.read(
              sourceSymbol, sourceTimeframe, sourceAccount);
          fresh = cached.isNotEmpty && await MarketCandleStore.isFresh(
              sourceSymbol, sourceTimeframe, sourceAccount);
        } catch (_) {
          // SQLite can be unavailable in some test hosts. The verified source
          // remains authoritative, never an invented fallback.
        }
        if (revision != _loadRevision || !mounted) return;
        if (cached.isNotEmpty) {
          setState(() {
            _actualBars = cached;
            _replaceActualCandles(cached.map((bar) => bar.candle).toList(growable: false));
            _actualTimestamps = cached.map((bar) => bar.timestamp).toList(growable: false);
            _olderCursorMs = cached.first.timestamp;
          });
        }
        if (fresh) return;
        final bars = await widget.controller.history(sourceSymbol, sourceTimeframe);
        if (revision != _loadRevision || !mounted) return;
        // MarketApi already validated strictly ascending broker timestamps
        // and OHLC. Do not sort or deduplicate again in the UI: doing so
        // would conceal a source/protocol defect behind plausible candles.
        final merged = await MarketCandleStore.bridgeVerified(cached, bars,
          verifiedEmptyWindowMs: sourceSymbol.source == TradeSource.ctrader
              ? MarketApi.ctraderCandleLookback(sourceTimeframe).inMilliseconds : 0,
          olderPage: (beforeMs) async {
            if (!mounted || revision != _loadRevision) {
              throw const MarketDataException('تغير الشارت أثناء التحقق من استمرارية التاريخ.');
            }
            return widget.controller.historyBeforeOpen(
              sourceSymbol, sourceTimeframe, beforeMs + 1);
          });
        if (revision != _loadRevision || !mounted) return;
        _observePriceAlerts(bars);
        _actualBars = merged;
        _replaceActualCandles(merged.map((bar) => bar.candle).toList(growable: false));
        _actualTimestamps =
            merged.map((bar) => bar.timestamp).toList(growable: false);
        if (merged.isNotEmpty) _olderCursorMs = merged.first.timestamp;
        if (bars.isNotEmpty) {
          _refreshState.succeeded(widget.controller.marketNowUtc());
          // Persist the bridge as well as the latest page. Never mark the
          // cache fresh if only the two disconnected endpoints were saved.
          final archiveBars = cached.isNotEmpty
            ? merged.where((bar)=>bar.timestamp>=cached.last.timestamp).toList()
            : bars;
          unawaited(MarketCandleStore.archive(sourceSymbol, sourceTimeframe,
              sourceAccount, archiveBars, markFresh: true).catchError((Object _) {}));
        }
      }
      if (revision == _loadRevision && _totalBars == 0) {
        _loadError = _mode == ChartMode.range && _actualRange.isNotEmpty
            ? 'وصلت تيكات BID الحقيقية، لكن شمعة المدى الأخيرة ما زالت قيد التكوّن. اختر مدى أصغر أو حمّل تاريخًا أقدم.'
            : 'لم يُرجع المصدر شموعًا مكتملة لهذه الفترة. جرّب تحديث البيانات أو اختيار إطار آخر.';
      }
    } on MarketDataException catch (e) {
      if (revision == _loadRevision) _loadError = e.message;
    } catch (_) {
      if (revision == _loadRevision) _loadError = 'تعذر تحميل بيانات السوق. أعد المحاولة.';
    } finally {
      if (revision == _loadRevision && mounted) setState(() => _loading = false);
    }
  }

  void _onAlertBookChanged() {
    if (mounted) setState(() {});
  }

  bool get _alertForeground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  void _observePriceAlerts(List<MarketBar> bars) {
    if (!mounted || !_alertForeground || _replay || _mode == ChartMode.range || bars.isEmpty) return;
    final fired = _priceAlerts.observe(_alertScope, bars);
    for (final alert in fired) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text('تنبيه $_symbol: عبور ${alert.target} عند إغلاق ${alert.triggeredPrice}')));
    }
  }

  Future<void> _refreshMarketData({bool manual = false}) =>
      _mode == ChartMode.range
          ? _refreshRangeHistory(manual: manual)
          : _refreshClosedCandles(manual: manual);

  bool get _canRefreshRange => mounted && widget.active && _alertForeground &&
      _mode == ChartMode.range && _rangeSourceSupported && _liveRequested &&
      !_loading && !_olderLoading && !_replay && !_editingDrawing &&
      _loadError == null && _rangeTimeline != null &&
      _rangeVerifiedThroughMs != null && _rangeHistoryTicks.isNotEmpty;

  Future<void> _refreshRangeHistory({required bool manual}) async {
    final now = widget.controller.marketNowUtc();
    if (!_canRefreshRange || _refreshingRange || _refreshState.blocked ||
        (!manual && !_refreshState.canAttempt(now))) return;
    final account = widget.controller.accountId;
    final scope = widget.controller.ctraderScope;
    final symbol = _selectedSymbol;
    final point = _rangePointCache['$account:${symbol.code}'];
    if (account == null || point == null) return;
    final covered = _rangeVerifiedThroughMs!;
    final target = now.subtract(_rangeHistoryLag).millisecondsSinceEpoch;
    if (target <= covered) return;
    final from = covered + 1;
    final until = math.min(target, from + _rangeMaximumRefreshSpan.inMilliseconds - 1);
    final revision = _loadRevision;
    final epoch = _marketRefreshEpoch;
    final snapshot = _rangeTimeline!;
    final ticks = _rangeHistoryTicks;
    final firstTickIndex = _rangeFirstTickIndex;
    bool stillCurrent() => _canRefreshRange && revision == _loadRevision &&
        epoch == _marketRefreshEpoch && scope == widget.controller.ctraderScope && _rangeVerifiedThroughMs == covered &&
        identical(_rangeTimeline, snapshot) && identical(_rangeHistoryTicks, ticks);

    _refreshingRange = true;
    try {
      final suffix = await widget.controller.rangeTicksBetween(
        symbol, fromMs: from, toMs: until);
      if (!stillCurrent()) return;
      final ({RangeBarTimeline timeline, List<MarketTick> ticks, int firstTickIndex}) update;
      try {
        update = await snapshot.extendLiveHistory(
          existingTicks: ticks, suffix: suffix, coveredThroughMs: covered,
          fromMs: from, toMs: until, priceDistance: _rangeTicks * point,
          maxTicks: RangeStartupLoader.maxStartupTicks,
          firstTickIndex: firstTickIndex,
        );
      } on MarketDataException catch (error) {
        if (stillCurrent()) setState(() => _refreshState.failed(
          now, error.message, integrity: true));
        return;
      }
      if (!stillCurrent()) return;
      setState(() {
        _refreshState.succeeded(now);
        // Always remember verified coverage, including a successful empty
        // interval. Never advance the cursor on a failure or partial reply.
        _rangeVerifiedThroughMs = until;
        _rangeHistoryTicks = update.ticks;
        _rangeFirstTickIndex = update.firstTickIndex;
        if (suffix.isEmpty) return;
        final timeline = update.timeline;
        final appended = timeline.bars.length - _actualRange.length;
        _rangeTimeline = timeline;
        _actualRange = timeline.bars;
        _closedRangeBarCount = timeline.closedBarCount;
        _rangeBarEndTickIndices = timeline.endTickIndices;
        _rangeBarTimestamps = timeline.endTimestamps;
        if (appended > 0) {
          _viewport = _viewport.afterAppending(appended,
            preserveAnchor: _sharedCrosshairX != null);
        }
      });
      unawaited(RangeTickStore.archiveVerifiedWindow(
        account, symbol.code, suffix, fromMs: from, toMs: until,
      ).then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    } on MarketDataException catch (error) {
      if (stillCurrent()) setState(() => _refreshState.failed(now, error.message));
    } catch (_) {
      if (stillCurrent()) setState(() => _refreshState.failed(
        now, 'تعذر تحديث تيكات المدى. بقي آخر تاريخ موثّق على الشارت.'));
    } finally {
      _refreshingRange = false;
    }
  }

  bool get _canRefreshClosedCandles => mounted && widget.active &&
    _alertForeground && !_loading && !_olderLoading && !_replay &&
    _pendingAutoRangeFrame == null &&
    !_editingDrawing && _liveRequested && _loadError == null &&
    _mode != ChartMode.range && _actualBars.isNotEmpty;

  Future<void> _refreshClosedCandles({bool manual = false}) async {
    if (!_canRefreshClosedCandles || _refreshingClosedCandles ||
        _refreshState.blocked ||
        (!manual && !_refreshState.canAttempt(DateTime.now().toUtc()))) return;
    final revision = _loadRevision;
    final epoch = _marketRefreshEpoch;
    final symbol = _selectedSymbol;
    final timeframe = _timeframe;
    final scope = _alertScope;
    final account = symbol.source == TradeSource.ctrader
      ? widget.controller.accountId : null;
    final lastTimestamp = _actualBars.last.timestamp;
    _refreshingClosedCandles = true;
    bool stillCurrent() => _canRefreshClosedCandles &&
      revision == _loadRevision && epoch == _marketRefreshEpoch &&
      scope == _alertScope && _actualBars.last.timestamp == lastTimestamp;
    try {
      var recent = symbol.source == TradeSource.ctrader
        ? await widget.controller.closedCandlesSince(symbol, timeframe, lastTimestamp)
        : await widget.controller.history(symbol, timeframe);
      if (!stillCurrent()) return;
      recent = await ChartClosedRefresh.recoverRecent(_actualBars, recent,
        verifiedEmptyWindowMs: symbol.source == TradeSource.ctrader
            ? MarketApi.ctraderCandleLookback(timeframe).inMilliseconds : 0,
        olderPage: (beforeMs) async {
          if (!stillCurrent()) {
            throw const MarketDataException('تغير الشارت أثناء استكمال التاريخ.');
          }
          return widget.controller.historyBeforeOpen(symbol, timeframe, beforeMs + 1);
        });
      if (!stillCurrent()) return;
      final combined = ChartClosedRefresh.append(_actualBars, recent,
        requireOverlap: true);
      final appended = combined.length - _actualBars.length;
      _observePriceAlerts(recent);
      setState(() {
        _refreshState.succeeded(widget.controller.marketNowUtc());
        if (appended > 0) {
          _actualBars = combined;
          // ChartClosedRefresh has verified the entire historical overlap.
          // Keep generation only for this strictly append-only transition.
          _actualCandles = combined.map((b) => b.candle).toList(growable: false);
          _actualTimestamps = combined.map((b) => b.timestamp).toList(growable: false);
          _viewport = _viewport.afterAppending(appended,
            preserveAnchor:_sharedCrosshairX!=null);
        }
      });
      if (recent.isNotEmpty) {
        unawaited(MarketCandleStore.archive(symbol, timeframe,
          account, recent, markFresh: true).catchError((Object _) {}));
      }
    } on ChartRefreshIntegrityException catch (error) {
      if (stillCurrent()) setState(() => _refreshState.failed(
        DateTime.now().toUtc(), error.message, integrity: true));
    } on MarketDataException catch (error) {
      if (stillCurrent()) setState(() => _refreshState.failed(
        DateTime.now().toUtc(), error.message));
    } catch (_) {
      if (stillCurrent()) setState(() => _refreshState.failed(
        DateTime.now().toUtc(), 'تعذر تحديث الشموع المغلقة من المصدر.'));
    } finally {
      _refreshingClosedCandles = false;
    }
  }

  Future<void> _loadOlderRangeHistory() async {
    if (_rangeFirstTickIndex > 0) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تحميل تيكات أقدم يتطلب جلسة شارت جديدة. الشموع المحمّلة ما زالت محفوظة.')));
      return;
    }
    if (_replay && _training.trades.isNotEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('أنهِ أو احفظ جلسة التدريب قبل إعادة بناء تاريخ شموع المدى.')));
      return;
    }
    if (_olderLoading || _loading || _historyExhausted ||
        !_liveRequested || _mode != ChartMode.range ||
        _rangeHistoryTicks.isEmpty ||
        widget.controller.accountId == null) return;
    final revision = _loadRevision;
    final account = widget.controller.accountId!;
    final symbol = _selectedSymbol;
    final earliest = _rangeHistoryTicks.first.timestamp;
    setState(() {
      _olderLoading = true;
      _olderLoadError = null;
    });
    try {
      // Reuse independently verified local windows when available.
      // Older pages must cover exactly twelve hours, including every BID
      // event at an interval boundary; no inferred continuity is allowed.
      final endMs = _rangeOlderCursorMs ?? earliest - 1;
      if (endMs < RangeOlderPage.lookback.inMilliseconds) {
        _historyExhausted = true;
        return;
      }
      final fromMs = RangeOlderPage.bounds(endMs).fromMs;
      if (fromMs < 0) {
        _historyExhausted = true;
        return;
      }
      List<MarketTick>? older;
      try {
        older = await RangeTickStore.readCoveredInterval(
          account, symbol.code, fromMs: fromMs, toMs: endMs);
      } catch (_) {
        // A damaged local cache can be recovered from cTrader.
        older = null;
      }
      if (!mounted || revision != _loadRevision) return;
      if (older == null) {
        // IMPORTANT: rangeTicks() fetches SIX days; its result cannot be
        // archived as a twelve-hour interval. Request only the exact
        // uncovered inclusive page through the verified cTrader API.
        older = await widget.controller.rangeTicksBetween(
          symbol, fromMs: fromMs, toMs: endMs,
        );
        if (!mounted || revision != _loadRevision) return;
        RangeOlderPage.verify(
          page: older, fromMs: fromMs, toMs: endMs,
          alreadyLoaded: _rangeHistoryTicks.length,
        );
        // Persist only this complete, broker-verified interval (even if
        // quiet); never mark six-day coverage from a shorter response.
        unawaited(RangeTickStore.archiveVerifiedWindow(
          account, symbol.code, older, fromMs: fromMs, toMs: endMs,
        ).then<void>((_) {}, onError: (Object _, StackTrace __) {}));
      } else {
        RangeOlderPage.verify(
          page: older, fromMs: fromMs, toMs: endMs,
          alreadyLoaded: _rangeHistoryTicks.length,
        );
      }
      // The cursor is exclusive, even when several ticks share a ms.
      if (older.any((tick) => tick.timestamp >= earliest)) {
        throw const MarketDataException(
          'تيكات الصفحة الأقدم تتداخل مع حد الشارت؛ تم إيقاف الدمج.');
      }
      if (older.isEmpty) {
        _rangeOlderCursorMs = fromMs - 1;
        _olderLoadError =
            'لا توجد تيكات BID في آخر 12 ساعة من الفترة الأقدم. اضغط «أقدم» لمتابعة البحث.';
        return;
      }
      final prefix = older;
      final combined = [...prefix, ..._rangeHistoryTicks];
      final point = _rangePointCache['$account:${symbol.code}'];
      if (point == null || !point.isFinite || point <= 0) {
        throw StateError('Missing verified symbol point size');
      }
      // Remember the actual source tick that the Replay cutoff had reached.
      // This avoids revealing future ticks after the Range bars are rebuilt
      // with a different start price and thus different historical indices.
      final replayCutoffTick = _replay &&
              _visibleThrough > 0 &&
              _visibleThrough <= _rangeBarEndTickIndices.length
          ? _rangeBarEndTickIndices[_visibleThrough - 1]
          : null;
      final timeline = await RangeBarTimeline.buildAsync(combined, _rangeTicks * point);
      if (!mounted || revision != _loadRevision) return;
      // Range bars are not time candles: after prepending BID events, a bar's
      // index can move non-uniformly. Rebase each drawing endpoint to its
      // original market event while keeping its real price unchanged.
      int? rebaseAnchor(ChartAnchor anchor) => timeline.rebaseOldBarIndex(
        oldEndTickIndices: _rangeBarEndTickIndices,
        oldIndex: anchor.index,
        prependedTicks: prefix.length,
        anchorPrice: anchor.price,
      );
      ChartPattern? rebasePattern(ChartPattern pattern) {
        final first = rebaseAnchor(pattern.start);
        final last = rebaseAnchor(pattern.end);
        final offset = pattern.offsetAnchor == null
            ? null : rebaseAnchor(pattern.offsetAnchor!);
        return first == null || last == null ||
                (pattern.offsetAnchor != null && offset == null)
            ? null : pattern.reanchored(first, last, offsetIndex: offset);
      }
      final rebasedPatterns = _patterns
          .map(rebasePattern).whereType<ChartPattern>().toList();
      final rebasedAnalysis = _analysisPatterns
          .map(rebasePattern).whereType<ChartPattern>().toList();
      ChartShortPosition? rebaseShort(ChartShortPosition drawing) {
        final first = rebaseAnchor(ChartAnchor(drawing.startIndex, drawing.entry));
        final last = rebaseAnchor(ChartAnchor(drawing.endIndex, drawing.entry));
        return first == null || last == null
            ? null : drawing.reanchored(first, last);
      }
      final rebasedShorts = _shortPositions
          .map(rebaseShort).whereType<ChartShortPosition>().toList();
      final rebasedAnalysisShorts = _analysisShortPositions
          .map(rebaseShort).whereType<ChartShortPosition>().toList();
      ChartPriceRectangle? rebaseRectangle(ChartPriceRectangle drawing) {
        final first = rebaseAnchor(ChartAnchor(drawing.startIndex, drawing.upper));
        final last = rebaseAnchor(ChartAnchor(drawing.endIndex, drawing.upper));
        if (first == null || last == null || first == last) return null;
        return drawing.reanchored(first, last);
      }
      final rebasedRectangles = _rectangles
          .map(rebaseRectangle).whereType<ChartPriceRectangle>().toList();
      final rebasedAnalysisRectangles = _analysisRectangles
          .map(rebaseRectangle).whereType<ChartPriceRectangle>().toList();
      final pendingIndex = _pendingAnchor == null
          ? null : rebaseAnchor(_pendingAnchor!);
      final secondChannelIndex = _secondChannelAnchor == null
          ? null : rebaseAnchor(_secondChannelAnchor!);
      final shortEntryIndex = _shortEntryAnchor == null
          ? null : rebaseAnchor(_shortEntryAnchor!);
      final rectangleFirstIndex = _rectangleFirstCorner == null
          ? null : rebaseAnchor(_rectangleFirstCorner!);
      final previousDisplayCount = _replay ? _visibleThrough : _actualRange.length;
      final oldViewport = _viewport;
      // Preserve the market event visible near the right edge rather than
      // preserving a Range bar index (which changes after historical rebuild).
      var oldAnchorIndex = -1;
      if (oldViewport.scrollBars > 0 && previousDisplayCount > 0 &&
          _rangeBarEndTickIndices.length >= previousDisplayCount) {
        oldAnchorIndex = (previousDisplayCount - 1 - oldViewport.scrollBars)
            .round().clamp(0, previousDisplayCount - 1);
      }
      final anchorTickIndex = oldAnchorIndex < 0
          ? null : prefix.length + _rangeBarEndTickIndices[oldAnchorIndex];
      // A different Range origin can move the first new close beyond the
      // Replay cutoff. Never force at least one candle: that would reveal
      // a bar formed using BID ticks from the still-hidden future.
      if (_replay && replayCutoffTick == null) {
        _olderLoadError =
            'تعذر تثبيت موضع Replay على تيك معروف. أعد المحاولة خارج Replay.';
        return;
      }
      final safeReplayBars = replayCutoffTick == null
          ? null
          : timeline.visibleClosedBarsThroughTick(
              prefix.length + replayCutoffTick);
      if (_replay && (safeReplayBars == null || safeReplayBars == 0)) {
        _olderLoadError =
            'يغيّر التاريخ الأقدم بداية شموع المدى قبل موضع Replay؛ '
            'لن نعرض شمعة تحتاج تيكات مستقبلية. أوقف Replay لتحميلها.';
        return;
      }
      final rebasedUndo = ChartDrawingWorkspace.remapStack(_lineUndo, rebaseAnchor);
      final rebasedRedo = ChartDrawingWorkspace.remapStack(_lineRedo, rebaseAnchor);
      setState(() {
        final nextDisplayCount = _replay
            ? safeReplayBars! : timeline.bars.length;
        if (anchorTickIndex != null && nextDisplayCount > 0) {
          final newAnchorIndex = (timeline.visibleBarsThroughTick(
                  anchorTickIndex) - 1).clamp(0, nextDisplayCount - 1);
          _viewport = oldViewport.remapHistoricalAnchor(
            oldCount: previousDisplayCount,
            oldIndex: oldAnchorIndex,
            newCount: nextDisplayCount,
            newIndex: newAnchorIndex,
          );
        }
        // Rebuilt Range OHLC may have different identities even at the
        // same tick anchor; a stale crosshair must not select another bar.
        _crosshair=null;
        _studyCrosshairX=null;
        _rangeHistoryTicks = combined;
        _rangeTimeline = timeline;
        _rangeOlderCursorMs = fromMs - 1;
        _actualRange = timeline.bars;
        _closedRangeBarCount = timeline.closedBarCount;
        _rangeBarEndTickIndices = timeline.endTickIndices;
        _rangeBarTimestamps = timeline.endTimestamps;
        _patterns..clear()..addAll(rebasedPatterns);
        _analysisPatterns = rebasedAnalysis;
        _shortPositions..clear()..addAll(rebasedShorts);
        _analysisShortPositions = rebasedAnalysisShorts;
        _rectangles..clear()..addAll(rebasedRectangles);
        _analysisRectangles = rebasedAnalysisRectangles;
        _selectedRectangle = null;
        _selectedShort = null;
        _pendingAnchor = pendingIndex == null ? null
            : ChartAnchor(pendingIndex, _pendingAnchor!.price);
        _secondChannelAnchor = secondChannelIndex == null ? null
            : ChartAnchor(secondChannelIndex, _secondChannelAnchor!.price);
        if (_shortEntryAnchor != null) {
          _shortEntryAnchor = shortEntryIndex == null ? null
              : ChartAnchor(shortEntryIndex, _shortEntryAnchor!.price);
          if (_shortEntryAnchor == null) _shortStopPrice = null;
        }
        if (_rectangleFirstCorner != null) {
          _rectangleFirstCorner = rectangleFirstIndex == null ? null
              : ChartAnchor(rectangleFirstIndex, _rectangleFirstCorner!.price);
        }
        _selectedPattern = null;
        _lineUndo..clear()..addAll(rebasedUndo);
        _lineRedo..clear()..addAll(rebasedRedo);
        if (_replay && replayCutoffTick != null) {
          _stopPlayback();
          _training.clear(); // Rebuilt Range indices need a fresh cutoff.
          // A non-null, closed-bar cutoff was already checked above.
          _training.moveTo(timeline.bars, safeReplayBars!);
          _visibleThrough = safeReplayBars;
        }
      });
    } on MarketDataException catch (error) {
      if (mounted && revision == _loadRevision) _olderLoadError = error.message;
    } catch (_) {
      if (mounted && revision == _loadRevision) {
        _olderLoadError = 'تعذر تحميل تيكات المدى الأقدم. أعد المحاولة.';
      }
    } finally {
      if (mounted && revision == _loadRevision) {
        setState(() => _olderLoading = false);
      }
    }
  }

  Future<void> _loadOlderHistory({bool manual = false}) async {
    if (_olderLoading || _loading || _historyExhausted || !_liveRequested ||
        _hasReplayIntrabarInterval ||
        (!manual && _olderLoadError != null) ||
        _mode == ChartMode.range || _actualBars.isEmpty) return;
    final revision = _loadRevision;
    setState(() {
      _olderLoading = true;
      _olderLoadError = null;
    });
    try {
      final cursor = _olderCursorMs ?? _actualBars.first.timestamp;
      if (cursor < 1) {
        if (mounted) setState(() => _historyExhausted = true);
        return;
      }
      final older = await widget.controller.historyBeforeOpen(
          _selectedSymbol, _timeframe, cursor);
      if (revision != _loadRevision || !mounted) return;
      final earliest = _actualBars.first.timestamp;
      // Providers can return pages out of order or with duplicate timestamps.
      // Normalize before prepending so chart indices and Replay stay stable.
      final byTimestamp = <int, MarketBar>{};
      for (final bar in older) {
        if (bar.timestamp < earliest) byTimestamp[bar.timestamp] = bar;
      }
      final unique = byTimestamp.values.toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      if (unique.isEmpty) {
        if (_selectedSymbol.source == TradeSource.binance) {
          _historyExhausted = true;
        } else {
          // A quiet short-window M1 response is not the end of history.
          // Continue immediately before the exact window queried, not
          // 89 days earlier (which would silently skip archived candles).
          _olderCursorMs = cursor -
              MarketApi.ctraderCandleLookback(_timeframe).inMilliseconds;
          _olderLoadError =
              'لا توجد شموع في الفترة السابقة. اضغط «أقدم» للبحث قبلها.';
        }
      } else {
        _olderCursorMs = unique.first.timestamp;
        unawaited(MarketCandleStore.archive(_selectedSymbol, _timeframe,
            _selectedSymbol.source == TradeSource.ctrader
                ? widget.controller.accountId : null, unique)
            .catchError((Object _) {}));
        setState(() {
        _actualBars = [...unique, ..._actualBars];
        _replaceActualCandles(_actualBars.map((bar) => bar.candle).toList(growable: false));
        _actualTimestamps = _actualBars.map((bar) => bar.timestamp).toList(growable: false);
        for (var index = 0; index < _patterns.length; index++) {
          _patterns[index] = _patterns[index].shifted(unique.length);
        }
        for (var index = 0; index < _shortPositions.length; index++) {
          _shortPositions[index] = _shortPositions[index].shifted(unique.length);
        }
        for (var index = 0; index < _rectangles.length; index++) {
          _rectangles[index] = _rectangles[index].shifted(unique.length);
        }
        if (_replay) {
          _analysisPatterns = _analysisPatterns
              .map((drawing) => drawing.shifted(unique.length))
              .toList(growable: false);
          _analysisShortPositions = _analysisShortPositions
              .map((drawing) => drawing.shifted(unique.length))
              .toList(growable: false);
          _analysisRectangles = _analysisRectangles
              .map((drawing) => drawing.shifted(unique.length))
              .toList(growable: false);
        }
        if (_shortEntryAnchor != null) {
          _shortEntryAnchor = _shortEntryAnchor!.shifted(unique.length);
        }
        if (_rectangleFirstCorner != null) {
          _rectangleFirstCorner = _rectangleFirstCorner!.shifted(unique.length);
        }
        if (_pendingAnchor != null) {
          _pendingAnchor = _pendingAnchor!.shifted(unique.length);
        }
        if (_secondChannelAnchor != null) {
          _secondChannelAnchor =
              _secondChannelAnchor!.shifted(unique.length);
        }
        // Time bars have stable timestamps and uniform index shifts.
        // Preserve both undo and redo after an older history page arrives.
        for (var i = 0; i < _lineUndo.length; i++) {
          _lineUndo[i] = ChartDrawingWorkspace.shifted(_lineUndo[i], unique.length);
        }
        for (var i = 0; i < _lineRedo.length; i++) {
          _lineRedo[i] = ChartDrawingWorkspace.shifted(_lineRedo[i], unique.length);
        }
        // The Replay cutoff must stay at the SAME historical candle when
        // older candles are prepended. Never reveal new future candles.
        if (_replay) {
          _training.prepend(unique.length);
          _visibleThrough += unique.length;
        }
        });
      }
    } catch (_) {
      if (revision == _loadRevision && mounted) {
        _olderLoadError = 'تعذّر تحميل الشموع الأقدم. يمكنك إعادة المحاولة.';
      }
    } finally {
      if (revision == _loadRevision && mounted) {
        setState(() => _olderLoading = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTraining();
    _frameProfiler.detach();
    _priceAlerts.removeListener(_onAlertBookChanged);
    _priceAlerts.dispose();
    widget.controller.removeListener(_onMarketUpdate);
    widget.symbolRequest?.removeListener(_onSymbolRequest);
    _loadRevision++;
    _replayTimer?.cancel();
    _closedCandleTimer?.cancel();
    _barCloseClock.dispose();
    _momentum.dispose();
    _replayAnchorPointer.dispose();
    super.dispose();
  }

  void _stopPlayback() {
    _replayTimer?.cancel();
    _replayTimer = null;
    _playing = false;
  }

  /// Execution uses authentic raw OHLC, even when the UI displays
  /// Heikin-Ashi. Never execute on smoothed, synthetic candle prices.
  List<TradeCandle> get _replayMarketCandles =>
      _mode == ChartMode.range
          ? CandlePrefix(_actualRange, _closedRangeBarCount) : _actualCandles;

  String get _replayCheckpointScope => '$_alertScope:${_mode.name}';

  void _saveReplayCheckpoint() {
    final scope = _replayCheckpointScopeAtStart;
    if (!_replay || _mode == ChartMode.range || scope == null ||
        scope != _replayCheckpointScope || _visibleThrough < 1 ||
        _visibleThrough > _actualBars.length) return;
    // An active practice ledger is archived separately. Never present a
    // resume action that silently restores its candles without its trades.
    final value = _trainingEverTraded ? null : ReplayCheckpoint.capture(
      scope, _actualBars[_visibleThrough - 1], _replaySpeed).encode();
    _replayCheckpointWrites = _replayCheckpointWrites.then((_) =>
      value == null
        ? _panelSettingsStorage.delete(key: _replayCheckpointKey)
        : _panelSettingsStorage.write(key: _replayCheckpointKey, value: value),
    ).catchError((Object _) {});
  }

  Future<ReplayCheckpoint?> _readReplayCheckpoint() async {
    try {
      await _replayCheckpointWrites;
      return ReplayCheckpoint.tryRead(
        await _panelSettingsStorage.read(key: _replayCheckpointKey));
    } catch (_) {
      return null;
    }
  }

  void _recordTraining() {
    _saveReplayCheckpoint();
    _trainingSaveDebounce?.cancel();
    _trainingSaveDebounce = null;
    if (_trainingSessionId.isEmpty || !_trainingEverTraded) return;
    final sessionId = _trainingSessionId;
    final sourceKey = _trainingSourceKey;
    final count = _training.visibleCount;
    final trades = _training.trades;
    // Serialize writes: a slower previous write must never overwrite a newer
    // replay cutoff, stop fill or manual close in SQLite.
    _trainingSaveQueue = _trainingSaveQueue.then((_) =>
        ReplayTrainingArchive.save(
          sessionId: sessionId,
          sourceKey: sourceKey,
          visibleCount: count,
          trades: trades,
        )).catchError((Object error) {
      if (mounted && _replay) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر حفظ سجل Replay المحلي. تحقق من مساحة التخزين.')));
      }
    });
  }

  /// Avoid one SQLite write for every frame while the user drags the slider.
  /// Closing Replay and disposing the chart flush the final snapshot.
  void _scheduleTrainingSave() {
    if (!_trainingEverTraded) return;
    _trainingSaveDebounce?.cancel();
    _trainingSaveDebounce = Timer(
        const Duration(milliseconds: 300), _recordTraining);
  }

  void _seekReplay(int requestedCount, {
    bool followCursor = false, bool keepIntrabarInterval = false,
    bool keepPlayback = false,
  }) {
    if (!_replay) return;
    if (_totalBars < 1) return;
    final next = requestedCount.clamp(1, _totalBars).toInt();
    if (next < _visibleThrough && _replayCutoffWouldChangeTrades(next)) {
      if (_playing) {
        setState(_stopPlayback);
        _recordTraining();
      }
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(
        content: Text(_replayTradeCutoffWarning)));
      return;
    }
    // A seek invalidates an outstanding frame change even if the trader
    // immediately returns to the original candle before history completes.
    if (next != _visibleThrough) {
      _replayFrameRequest++;
      _pendingReplayFrame = null;
      _replayFrameAnchor = null;
    }
    final wasPlaying = _playing;
    final oldDisplayCount = _replayDisplayedCount;
    final openBefore = _training.openTradeCount;
    if (!keepPlayback) _momentum.stop();
    setState(() {
      if ((!keepPlayback && !keepIntrabarInterval) || next >= _totalBars) {
        _stopPlayback();
      }
      _replayAnchorScope = null;
      if (!keepPlayback || keepIntrabarInterval) {
        _clearReplayIntrabarWindow(keepMode: keepIntrabarInterval);
      }
      _training.moveTo(_replayMarketCandles, next);
      _viewport = followCursor ? _viewport.jumpToLatest() :
        _viewport.afterReplaySeek(oldCount: oldDisplayCount,
          newCount: next, plotWidth: _momentumPlotWidth);
      _crosshair = null;
      _studyCrosshairX = null;
      _visibleThrough = next;
    });
    if ((wasPlaying && !_playing) || openBefore != _training.openTradeCount) {
      _recordTraining();
    } else {
      _scheduleTrainingSave();
    }
  }

  void _setReplaySpeed(ReplayPlaybackSpeed speed) {
    final wasPlaying = _playing;
    _stopPlayback();
    setState(() => _replaySpeed = speed);
    if (wasPlaying) _togglePlay(resumePendingInterval: true);
  }

  Future<void> _openTrainingOrderDialog() async {
    if (!_replay || _hasReplayIntrabarInterval ||
        _visibleThrough < 1 || _visibleThrough > _replayMarketCandles.length) return;

    // Freeze the revealed timeline while the ticket is on screen.
    // Otherwise the playback timer could move the cursor during editing.
    if (_playing) setState(_stopPlayback);
    final entryVisibleCount = _visibleThrough;
    // Execute at the known raw candle close, not Heikin-Ashi averages.
    final price = _replayMarketCandles[entryVisibleCount - 1].close;
    final order = await showDialog<ReplayPracticeOrder>(
      context: context,
      builder: (_) => ReplayTrainingOrderDialog(entryPrice: price),
    );
    if (!mounted || !_replay || order == null) return;

    // The history may have changed while the modal was open. Never place
    // an entry at a newly revealed or newly hidden market price.
    final currentBars = _replayMarketCandles;
    if (_visibleThrough != entryVisibleCount ||
        _visibleThrough < 1 ||
        _visibleThrough > currentBars.length ||
        currentBars[_visibleThrough - 1].close != price) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تحركت الشموع أثناء فتح النافذة. أعد إدخال الصفقة.')));
      return;
    }

    try {
      setState(() {
        _training.enter(
          side: order.side,
          candles: currentBars,
          quantity: order.quantity,
          stopLoss: order.stopLoss,
          takeProfit: order.takeProfit,
        );
      });
      _trainingEverTraded = true;
      _recordTraining();
    } on ArgumentError {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('الوقف أو الهدف أو حجم الصفقة غير صالح للتدريب.')));
    } on StateError {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('بيانات الشمعة تغيرت. حاول مجددًا.')));
    }
  }

  void _closeTrainingTrade(int tradeId) {
    if (!_replay) return;
    try {
      setState(() => _training.closeAtCurrent(
          tradeId, _replayMarketCandles));
      _recordTraining();
    } on StateError {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذر إغلاق الصفقة: لم يعد السعر المكشوف صالحًا.')));
    }
  }

  Future<void> _showTrainingTrades() async {
    final trades = _training.trades;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('صفقات التدريب التاريخية',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const Text('النتيجة = فرق السعر × الكمية؛ ليست أرباحًا بالدولار.'),
          Text('المحقق: ${_training.realizedPricePnl.toStringAsFixed(4)}',
              textDirection: TextDirection.ltr),
          SizedBox(height: math.min(320.0, 64.0 * trades.length + 20.0),
            child: trades.isEmpty
                ? const Center(child: Text('لم تفتح أي صفقات تدريب'))
                : ListView.builder(
                    itemCount: trades.length,
                    itemBuilder: (_, index) {
                      final trade = trades[index];
                      return ListTile(
                        title: Text(
                          '${trade.side == ReplaySide.buy ? 'شراء' : 'بيع'} '
                          '${trade.entryPrice.toStringAsFixed(5)}'),
                        subtitle: Text(trade.isOpen ? 'مفتوحة، كمية ${trade.quantity}'
                            : 'مغلقة، فرق السعر × الكمية: '
                              '${trade.realizedPricePnl.toStringAsFixed(4)}'),
                        trailing: trade.isOpen ? TextButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _closeTrainingTrade(trade.id);
                          },
                          child: const Text('إغلاق'),
                        ) : null,
                      );
                    },
                  ),
          ),
        ]),
      )),
    );
  }

  Future<void> _showTrainingArchive() async {
    try {
      // A slider seek may have a pending debounced snapshot.
      _recordTraining();
      await _trainingSaveQueue;
      final history = await ReplayTrainingArchive.recent();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SafeArea(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('أرشيف جلسات Replay المحلية',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text('نتائج تدريب منفصلة عن حساب التداول والوسيط.'),
            SizedBox(height: 320, child: history.isEmpty
                ? const Center(child: Text('لا توجد جلسات محفوظة'))
                : ListView.builder(
                    itemCount: history.length,
                    itemBuilder: (_, index) {
                      final record = history[index];
                      return ListTile(
                        title: Text('${record['sourceKey']}'),
                        subtitle: Text('عدد الصفقات: ${record['tradeCount']} · '
                            'آخر شمعة مكشوفة: ${record['visibleCount']}'),
                        trailing: Text('${record['realizedPricePnl']}'),
                      );
                    },
                  ),
            ),
          ]),
        )),
      );
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لم نتمكن من قراءة أرشيف التدريب المحلي.')));
    }
  }

  void _chooseReplayAnchor() {
    if (!_canChooseReplayAnchor) return;
    if (_choosingReplayAnchor) {
      setState(() => _replayAnchorScope = null);
      return;
    }
    _momentum.stop();
    _replayAnchorPointer.value = null;
    _finishDrawingDrag();
    if (_replay && _playing) {
      _stopPlayback();
      _recordTraining();
    }
    setState(() {
      _replayAnchorScope = (_loadRevision, _mode, _replay);
      _replayAnchorWarning = null;
      _crosshair = null;
      _studyCrosshairX = null;
    });
  }

  ({double x, int? index})? _resolveReplayAnchor(Offset position,
      double plotWidth, double priceHeight, int displayCount) {
    if (!position.isFinite || position.dx < 0 || position.dx >= plotWidth ||
        position.dy < 0 || position.dy >= priceHeight) return null;
    return ChartCrosshairSnap.resolve(viewport: _viewport,
      touchX: position.dx, plotWidth: plotWidth, candleCount: displayCount);
  }

  void _pickReplayAnchor({
    required Offset position,
    required double plotWidth,
    required double priceHeight,
    required int displayCount,
    required List<int> renderedTimestamps,
  }) {
    if (!_choosingReplayAnchor) return;
    final currentTimes = _mode == ChartMode.range
      ? _rangeBarTimestamps : _actualTimestamps;
    if (!identical(renderedTimestamps, currentTimes)) return;
    // Figure the index from the live geometry (which can include the
    // unfinished Range bar), but let only confirmed bars start Replay.
    final picked = _resolveReplayAnchor(
      position, plotWidth, priceHeight, displayCount)?.index;
    if (picked == null || picked >= currentTimes.length || currentTimes[picked] <= 0) {
      return;
    }
    if (picked >= _totalBars - 1) {
      setState(() => _replayAnchorWarning = 'اختر شمعة أقدم ليتبقى ما يمكن تشغيله.');
      return;
    }
    final cutoff = picked + 1;
    if (_replay) {
      if (cutoff > _visibleThrough) return;
      // Normal rewind rolls back future practice events. The chart picker
      // must not do that from an incidental tap on a chart with trades.
      if (_replayCutoffWouldChangeTrades(cutoff)) {
        setState(() => _replayAnchorWarning = _replayTradeCutoffWarning);
        return;
      }
      _seekReplay(cutoff, followCursor: true);
    } else {
      _toggleReplay(startThrough: cutoff);
    }
  }

  static const _replayTradeCutoffWarning =
    'هذه النقطة تسبق صفقات تدريب. اختر شمعة أحدث أو ابدأ جلسة جديدة.';

  bool _replayCutoffWouldChangeTrades(int cutoff) => _training.trades.any((trade) =>
    trade.entryIndex >= cutoff || (trade.exitIndex != null && trade.exitIndex! >= cutoff));

  Future<void> _chooseReplayStartByDate() async {
    if (!_canChooseReplayAnchor) return;
    final wasReplay = _replay;
    final mode = _mode;
    final revision = _loadRevision;
    final visible = _visibleThrough;
    final session = _trainingSessionId;
    final scope = _alertScope;
    final brokerRevision = widget.controller.ctraderScope;
    final timestamps = mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
    final candles = _replayMarketCandles;
    final offered = ChartNavigation.replayStartCount(
      timestamps: timestamps, candleCount: candles.length,
      closedCount: _totalBars, revealedCount: wasReplay ? visible : null);
    if (offered == 0) {
      _rangeNavigationNotice('لا تتوفر شمعتان مؤكدتان لاختيار بداية Replay بالتاريخ.');
      return;
    }
    final digits = _marketReadoutDigits(_priceScale(
      _displayCandles, _momentumPlotWidth, 1));
    final index = await showDialog<int>(context: context,
      builder: (_) => _ReplayStartTimeDialog(
        timestamps: timestamps, offeredCount: offered, chartZone: _symbolSettings.timeZone,
        rangeMode: mode == ChartMode.range,
        closeAt: (index) => ChartPriceTextFormatter.price(candles[index].close, digits),
        blocked: (index) => wasReplay && _replayCutoffWouldChangeTrades(index + 1)));
    if (index == null || !mounted || !widget.active || _replay != wasReplay ||
        !_canChooseReplayAnchor || _mode != mode || revision != _loadRevision ||
        _alertScope != scope || (_selectedSymbol.source == TradeSource.ctrader &&
          brokerRevision != widget.controller.ctraderScope) ||
        (wasReplay && (session != _trainingSessionId || visible != _visibleThrough)) ||
        index < 0 || index >= offered || index >= _totalBars - 1 ||
        (wasReplay && _replayCutoffWouldChangeTrades(index + 1))) return;
    final current = mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
    final actual = _replayMarketCandles;
    if (index >= current.length || index >= actual.length ||
        timestamps[index] != current[index] || candles[index].close != actual[index].close ||
        (mode == ChartMode.range && !identical(timestamps, current))) {
      _rangeNavigationNotice('تغيرت بيانات الشمعة أثناء الاختيار. أعد معاينتها قبل بدء Replay.');
      return;
    }
    if (wasReplay) {
      _seekReplay(index + 1, followCursor: true);
    } else {
      _toggleReplay(startThrough: index + 1);
    }
  }

  void _toggleReplay({int? startThrough}) {
    _momentum.stop();
    if (!_replay && _totalBars < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('حمّل شمعتين مكتملتين على الأقل قبل بدء Replay.')));
      return;
    }
    if (startThrough != null && (_replay || startThrough < 1 ||
        startThrough >= _totalBars)) return;
    _marketRefreshEpoch++;
    if (_replay) _recordTraining();
    setState(() {
        _replayFrameRequest++;
        _pendingReplayFrame = null;
        _replayFrameAnchor = null;
        _lineUndo.clear();
        _lineRedo.clear();
        _replayAnchorScope = null;
        _clearReplayIntrabarWindow();
        _stopPlayback();
        if (!_replay) {
          _training.clear();
          _trainingEverTraded = false;
          _replayCheckpointScopeAtStart = _replayCheckpointScope;
          _previousReplayCheckpoint = _mode == ChartMode.range
              ? null : _readReplayCheckpoint();
          _trainingSessionId =
              DateTime.now().toUtc().microsecondsSinceEpoch.toString();
          _trainingSourceKey =
              '${_selectedSymbol.source.name}:'
              '${widget.controller.accountId ?? 'public'}:'
              '$_symbol:$_timeframe:${_mode.name}';
          // Drawings created after the Replay cutoff could expose future
          // information. Keep analysis objects separately until Replay ends.
          _analysisLevels = List<ChartHorizontalLevel>.of(_levels);
          _analysisPatterns = List<ChartPattern>.of(_patterns);
          _analysisShortPositions = List<ChartShortPosition>.of(_shortPositions);
          _analysisRectangles = List<ChartPriceRectangle>.of(_rectangles);
          _levels.clear();
          _patterns.clear();
          _shortPositions.clear();
          _rectangles.clear();
        } else {
          // An explicit exit uses the same source-bar mapping. Replay-only
          // edits must never remove live drawings, even at the same price.
          final analysis = (_analysisLevels, _analysisPatterns,
              _analysisShortPositions, _analysisRectangles);
          if (_hasActiveDrawings) {
            // One undo removes this session's additions, not prior analysis.
            _lineUndo.add(analysis);
          }
          _restoreDrawings((
            [..._analysisLevels, ..._levels],
            [..._analysisPatterns, ..._patterns],
            [..._analysisShortPositions, ..._shortPositions],
            [..._analysisRectangles, ..._rectangles],
          ));
          _analysisLevels = [];
          _analysisPatterns = [];
          _analysisShortPositions = [];
          _analysisRectangles = [];
        }
        _replay = !_replay;
        _visibleThrough = startThrough ?? math.max(1, _totalBars ~/ 2);
        if (_replay) {
          _training.moveTo(_replayMarketCandles, _visibleThrough);
        } else {
          // Snapshot is already queued above. Do not allow dispose() or a
          // stale timer callback to replace it with an empty in-memory state.
          _training.clear();
          _trainingEverTraded = false;
          _trainingSessionId = '';
          _trainingSourceKey = '';
        }
        _viewport = _freshViewport();
        _crosshair = null;
        _studyCrosshairX = null;
        _selectedLine = null;
        _selectedPattern = null;
        _selectedShort = null;
        _selectedRectangle = null;
        _placingShort = false;
        _placingRectangle = false;
        _rectangleFirstCorner = null;
        _shortEntryAnchor = null;
        _shortStopPrice = null;
        _pendingAnchor = null;
        _secondChannelAnchor = null;
        _drawing = false;
        _eraserMode = false;
        _rulerMode = false;
        _measureStart = null;
        _finishDrawingDrag();
      });
  }

  void _togglePlay({bool resumePendingInterval = false}) {
    if (_playing) {
      setState(_stopPlayback);
      _recordTraining(); // Commit the last revealed cursor on manual pause.
      return;
    }
    if (!mounted || !widget.active || !_alertForeground || !_replay ||
        _visibleThrough >= _totalBars ||
        (_hasReplayIntrabarInterval && _activeIntrabarWindow == null &&
          !(resumePendingInterval && _replayIntrabarLoading))) return;
    setState(() {
      _replayAnchorScope = null;
      _playing = true;
    });
    _replayTimer = Timer.periodic(_replaySpeed.interval, (timer) {
      if (!mounted || !widget.active || !_alertForeground ||
          !_replay || _visibleThrough >= _totalBars) {
        timer.cancel();
        if (mounted) {
          setState(_stopPlayback);
          _recordTraining(); // Final cursor reached; flush the current session.
        }
        return;
      }
      if (_hasReplayIntrabarInterval) {
        _advanceIntrabarReplay();
        return;
      }
      _seekReplay(_visibleThrough + 1, keepPlayback: true);
    });
  }

  void _notifyUnconnected() => ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('اربط حساب cTrader من شاشة الحساب أولًا لعرض شموع الذهب والفوركس الحقيقية.'),
        ),
      );

  void _openPaperOrder() {
    final journal = widget.journal;
    if (journal == null || journal.busy || journal.error != null || _replay) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('أغلق Replay وانتظر حتى يصبح الدفتر المحلي جاهزًا.')));
      return;
    }
    if (!LedgerEntry.usdQuotedSymbols.contains(_symbol)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('التداول التجريبي الحالي متاح للرموز المسعرة بالدولار فقط.')));
      return;
    }
    showModalBottomSheet<void>(context: context, showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => PaperOrderSheet(symbol: _selectedSymbol,
        service: PaperTradeService(
          quotes: LivePaperQuoteProvider(widget.controller), journal: journal)));
  }

  int _closedDisplayedCandleCount(int displayedCount) {
    final closed = _replay ? _visibleThrough :
        _mode == ChartMode.range ? _closedRangeBarCount : displayedCount;
    return math.min(closed, displayedCount);
  }

  List<TradeCandle> get _displayCandles {
    // No synthetic or demo chart may be rendered before broker authorization.
    // Binance crypto candles are allowed independently of cTrader.
    if (!_liveRequested) return const [];
    if (_activeIntrabarWindow != null && _replayIntrabarDisplay != null) {
      return _replayIntrabarDisplay!;
    }
    if (_mode == ChartMode.range) {
      return _replay
          ? _stableDisplayPrefix(_actualRange) : _actualRange;
    }
    final source = _actualCandles;
    if (_mode != ChartMode.heikinAshi) {
      return _replay ? _stableDisplayPrefix(source) : source;
    }
    // The transform is causal and only extends for verified appended bars.
    final smoothed=_heikinCache.valuesFor(source,_heikinGeneration);
    return _replay?_stableDisplayPrefix(smoothed):smoothed;
  }

  void _onSymbolRequest() {
    final symbol = widget.symbolRequest?.value;
    if (symbol != null) _changeChartContext(symbol: symbol.code);
  }

  /// One atomic transition for watchlist, search and timeframe selection.
  /// Invalidate old requests even when the next feed cannot be accessed.
  void _changeChartContext({String? symbol, String? timeframe,
      ({List<MarketBar> bars, ChartViewport viewport})? verifiedRange}) {
    if (verifiedRange == null && (symbol == null || symbol == _symbol) &&
        (timeframe == null || timeframe == _timeframe)) return;
    _momentum.stop();
    if (_replay) _recordTraining();
    setState(() {
      _loadRevision++;
      _stopPlayback();
      _clearReplayIntrabarWindow();
      _replay = false;
      _training.clear();
      _trainingEverTraded = false;
      _trainingSessionId = '';
      _trainingSourceKey = '';
      _pendingAutoRangeFrame = null;
      _autoRangeRequest++;
      _symbol = symbol ?? _symbol;
      _timeframe = timeframe ?? _timeframe;
      _studyVerticalZoom.clear();
      _actualBars = [];
      _replaceActualCandles([]);
      _actualTimestamps = [];
      _actualRange = [];
      _closedRangeBarCount = 0;
      _rangeHistoryTicks = [];
      _rangeFirstTickIndex = 0;
      _rangeTimeline = null;
      _rangeVerifiedThroughMs = null;
      _rangeBarEndTickIndices = [];
      _rangeBarTimestamps = [];
      _rangeOlderCursorMs = null;
      _olderCursorMs = null;
      _olderLoading = false;
      _historyExhausted = false;
      _loadError = null;
      _refreshState.reset();
      _olderLoadError = null;
      _loading = false;
      _manualPriceScale = null;
      _crosshair = null;
      _studyCrosshairX = null;
      _drawing = false;
      _eraserMode = false;
      _rulerMode = false;
      _measureStart = null;
      _finishDrawingDrag();
      _resetDrawingObjects();
      if (verifiedRange == null) {
        _viewport = _freshViewport();
      } else {
        _actualBars = verifiedRange.bars;
        _replaceActualCandles(_actualBars.map((bar) => bar.candle).toList(growable: false));
        _actualTimestamps = _actualBars.map((bar) => bar.timestamp).toList(growable: false);
        _olderCursorMs = _actualBars.first.timestamp;
        _viewport = verifiedRange.viewport;
      }
    });
    if (verifiedRange == null && _liveRequested) unawaited(_loadRealHistory());
  }

  Future<void> _showSymbolPicker() async {
    _momentum.stop();
    final selected = await showModalBottomSheet<TradeSymbol>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (_) => ChartSymbolPicker(selected: _symbol, watchlist: widget.watchlist),
    );
    if (!mounted || selected == null) return;
    _changeChartContext(symbol: selected.code);
  }

  Future<void> _loadTimeframeFavorites() async {
    final revision = _timeframeFavoritesRevision;
    try {
      final raw = await _panelSettingsStorage.read(key: _timeframeFavoritesKey);
      if (!mounted || revision != _timeframeFavoritesRevision) return;
      setState(() => _favoriteTimeframes = ChartNavigation.decodeFavorites(raw));
    } catch (_) {
      // A storage failure never interrupts navigation.
    }
  }

  void _toggleFavoriteTimeframe(String frame) {
    if (!ChartNavigation.frames.contains(frame)) return;
    _timeframeFavoritesRevision++;
    setState(() {
      final updated = _favoriteTimeframes.toSet();
      if (!updated.add(frame)) updated.remove(frame);
      _favoriteTimeframes = ChartNavigation.frames.where(updated.contains).toList();
    });
    final snapshot = ChartNavigation.encodeFavorites(_favoriteTimeframes);
    _timeframeWrites = _timeframeWrites.then((_) async {
      try {
        await _panelSettingsStorage.write(key: _timeframeFavoritesKey, value: snapshot);
      } catch (_) {
        // Later writes can still succeed.
      }
    });
  }

  void _selectTimeframe(String frame) {
    if (!ChartNavigation.frames.contains(frame)) return;
    if (_mode == ChartMode.range) {
      // Range candles use ticks, not time intervals.
      setState(() => _timeframe = frame);
    } else if (_replay) {
      unawaited(_switchReplayFrame(frame));
    } else {
      _changeChartContext(timeframe: frame);
    }
  }

  bool get _hasActiveDrawings => _levels.isNotEmpty || _patterns.isNotEmpty ||
    _shortPositions.isNotEmpty || _rectangles.isNotEmpty;

  bool get _replayHasDrawings => _hasActiveDrawings ||
    _analysisLevels.isNotEmpty || _analysisPatterns.isNotEmpty ||
    _analysisShortPositions.isNotEmpty || _analysisRectangles.isNotEmpty;

  bool get _hasReplayFrameDrawingState => _replayHasDrawings ||
      _lineUndo.isNotEmpty || _lineRedo.isNotEmpty || _drawing || _editingDrawing;

  Future<void> _switchReplayFrame(String frame) async {
    final request = ++_replayFrameRequest;
    if (_pendingReplayFrame != null) setState(() => _pendingReplayFrame = null);
    if (frame == _timeframe || !_replay) return;
    void explain(String message) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)));
    final binance = _selectedSymbol.source == TradeSource.binance;
    final targetMs = ReplayFrameBoundary.requestWindowMs(frame, binance: binance);
    if (_mode != ChartMode.candles || targetMs == null ||
        ReplayFrameBoundary.requestWindowMs(_timeframe, binance: binance) == null) {
      explain('لا يمكن تغيير هذا الإطار مع الحفاظ على توقيت Replay الموثّق. بقي الإطار الحالي.');
      return;
    }
    if (_hasReplayFrameDrawingState) {
      explain('اخرج من Replay أولًا للاحتفاظ بالرسومات قبل تغيير الإطار.');
      return;
    }
    if (_trainingEverTraded || _hasReplayIntrabarInterval) {
      explain('أنهِ وضع التحديث الدقيق أو جلسة الصفقات قبل تغيير إطار Replay.');
      return;
    }
    if (_olderLoading) {
      explain('انتظر اكتمال تحميل التاريخ ثم اختر الإطار من جديد.');
      return;
    }
    if (_visibleThrough < 1 || _visibleThrough > _actualBars.length) return;
    final visibleBar = _actualBars[_visibleThrough - 1];
    final remembered = _replayFrameAnchor;
    // A coarse frame may stop before the last instant proven by the finer
    // source. Keep that instant only while the same confirmed bar is active.
    final anchor = remembered != null && identical(remembered.$1, visibleBar) &&
            remembered.$2 == _timeframe
        ? remembered.$3
        : ReplayFrameBoundary.confirmedThrough(visibleBar, _timeframe,
            binance: binance);
    if (anchor == null) {
      explain('وقت إغلاق آخر شمعة غير موثّق. بقي الإطار الحالي.');
      return;
    }
    setState(() {
      if (_playing) _stopPlayback();
      _pendingReplayFrame = frame;
    });
    _momentum.stop();
    final revision = _loadRevision, epoch = _marketRefreshEpoch;
    final scope = _alertScope, visible = _visibleThrough;
    final symbol = _selectedSymbol;
    final snapshot = _actualBars;
    bool current() => mounted && widget.active && _replay &&
      _mode == ChartMode.candles && request == _replayFrameRequest &&
      revision == _loadRevision && epoch == _marketRefreshEpoch &&
      scope == _alertScope && visible == _visibleThrough && !_playing &&
      !_olderLoading && identical(snapshot, _actualBars) &&
      !_trainingEverTraded && !_hasReplayFrameDrawingState && !_hasReplayIntrabarInterval;
    try {
      var bars = await widget.controller.history(symbol, frame);
      if (!current()) return;
      if (bars.isEmpty ||
          (ReplayFrameBoundary.confirmedThrough(bars.first, frame,
            binance: binance) ?? anchor + 1) > anchor) {
        // One bounded historical fetch around the cursor, with verified bars
        // on both sides when available. Do not splice disjoint windows.
        final until = math.min(anchor + targetMs * 96,
          widget.controller.marketNowUtc().millisecondsSinceEpoch);
        bars = await widget.controller.history(symbol, frame,
          before: DateTime.fromMillisecondsSinceEpoch(until, isUtc: true));
        if (!current()) return;
      }
      final cutoff = ReplayFrameBoundary.cutoff(bars, frame, anchor, binance: binance);
      if (cutoff == null) {
        explain('ما في شموع موثقة حول نفس وقت Replay بهذا الإطار. بقي الإطار الحالي.');
        return;
      }
      final nextViewport = ReplayFrameBoundary.transferViewport(
        _viewport, plotWidth: _momentumPlotWidth,
        oldBars: snapshot, oldCount: visible, newBars: bars,
        newCount: cutoff, targetDurationMs: targetMs,
        targetFrame: frame, binance: binance);
      _recordTraining();
      setState(() {
        _loadRevision++;
        _marketRefreshEpoch++;
        _timeframe = frame;
        _actualBars = bars;
        _actualTimestamps = bars.map((bar) => bar.timestamp).toList(growable: false);
        _replaceActualCandles(bars.map((bar) => bar.candle).toList(growable: false));
        _olderCursorMs = bars.first.timestamp;
        _historyExhausted = false;
        _olderLoadError = null;
        _loadError = null;
        _refreshState.reset();
        _replayAnchorScope = null;
        _clearReplayIntrabarWindow();
        _crosshair = null;
        _studyCrosshairX = null;
        _studyVerticalZoom.clear();
        _manualPriceScale = null;
        _viewport = nextViewport;
        _visibleThrough = cutoff;
        _replayFrameAnchor = (bars[cutoff - 1], frame, anchor);
        _training.clear();
        _training.moveTo(_replayMarketCandles, cutoff);
        _trainingSourceKey = '$_alertScope:${_mode.name}';
        _replayCheckpointScopeAtStart = _replayCheckpointScope;
        _previousReplayCheckpoint = null;
      });
    } catch (_) {
      if (current()) explain('تعذر جلب شموع الإطار من المصدر. بقيت جلسة Replay كما هي.');
    } finally {
      if (mounted && request == _replayFrameRequest && _pendingReplayFrame != null) {
        setState(() => _pendingReplayFrame = null);
      }
    }
  }

  Future<void> _showTimeframePicker() async {
    _momentum.stop();
    await showModalBottomSheet<void>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(builder: (_, updateSheet) =>
        ChartTimeframeSheet(selected: _timeframe, favorites: _favoriteTimeframes,
          onFavorite: (frame) {
            _toggleFavoriteTimeframe(frame);
            updateSheet(() {});
          },
          onSelect: (frame) {
            Navigator.pop(sheetContext);
            _selectTimeframe(frame);
          })),
    );
  }

  Future<void> _showBookmarks() async {
    if(_replay||_mode==ChartMode.range){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('علامات الشموع متاحة للشارت الزمني فقط خارج Replay.')));
      return;
    }
    if(_bookmarkLoading)return;
    if(_selectedSymbol.source==TradeSource.ctrader&&!widget.controller.ctraderConnected){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اربط حساب cTrader أولًا.')));
      return;
    }
    _momentum.stop();
    final scope=_alertScope,revision=_loadRevision;
    _bookmarkLoading=true;
    try{
      await _bookmarkRestore;
      if(!mounted)return;
      if(_bookmarks==null){
        _bookmarks=ChartBookmarkBook.decode(await _panelSettingsStorage.read(key:ChartBookmarkBook.storageKey));
      }
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('تعذر قراءة العلامات المحلية. لن تتم الكتابة فوق البيانات الحالية.')));
      return;
    }finally{_bookmarkLoading=false;}
    if(!mounted||revision!=_loadRevision||scope!=_alertScope||_replay||_mode==ChartMode.range)return;
    final candles=_displayCandles;
    final selected=ChartCandleReadout.resolve(candles,_viewport,_momentumPlotWidth,touchX:_sharedCrosshairX)?.index;
    final stamps=List<int>.unmodifiable(_actualTimestamps.take(candles.length));
    final stamp=await Navigator.of(context).push(MaterialPageRoute<int>(
      builder:(_)=>ChartBookmarksPage(book:_bookmarks!,scope:scope,timestamps:stamps,
        revealedCount:candles.length,selected:selected,onSave:(next)async{
          if(!mounted||revision!=_loadRevision||scope!=_alertScope||_replay||_mode==ChartMode.range)return false;
          await _panelSettingsStorage.write(key:ChartBookmarkBook.storageKey,value:next.encode());
          if(mounted)setState(()=>_bookmarks=next);
          return true;
        })));
    if(!mounted||stamp==null||revision!=_loadRevision||scope!=_alertScope||_replay||_mode==ChartMode.range)return;
    final current=_displayCandles;
    final index=ChartBookmarkBook.locate(stamp,_actualTimestamps,current.length);
    if(index==null){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('الشمعة المحفوظة غير متاحة الآن.')));
      return;
    }
    setState((){
      _manualPriceScale=null;
      _viewport=_viewport.focusBar(index:index,plotWidth:_momentumPlotWidth,candleCount:current.length);
      _crosshair=null;
      _studyCrosshairX=_viewport.chartX(index:index,candleCount:current.length,plotWidth:_momentumPlotWidth);
    });
  }

  List<ChartOverlaySeries> _overlaySeriesFor(List<TradeCandle> candles){
    final sma=_smaFor(candles),ema=_emaFor(candles);
    final trend=_supertrendFor(candles),bands=_bollingerFor(candles);
    return [
      for(final (plot,values) in <(ChartOverlayPlot,List<double?>?)>[
        (ChartOverlayPlot.sma,sma),(ChartOverlayPlot.ema,ema),
        (ChartOverlayPlot.supertrendUp,trend?.up),(ChartOverlayPlot.supertrendDown,trend?.down),
        (ChartOverlayPlot.bollingerBasis,bands?.basis),(ChartOverlayPlot.bollingerUpper,bands?.upper),
        (ChartOverlayPlot.bollingerLower,bands?.lower),
      ])
        if(values!=null)(plot:plot,label:switch(plot){
          ChartOverlayPlot.sma=>'SMA $_smaLength',ChartOverlayPlot.ema=>'EMA $_emaLength',_=>plot.label,
        },values:values),
    ];
  }

  Widget _priceOverlayLegend(List<TradeCandle> candles, double width){
    if(candles.isEmpty)return const SizedBox.shrink();
    final series=_overlaySeriesFor(candles);
    if(!series.any((s)=>_overlayAppearance.visible(s.plot)))return const SizedBox.shrink();
    final index = ChartCandleReadout.resolve(candles, _viewport, width,
      touchX: _sharedCrosshairX)?.index;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final entries=overlayLegendEntries(series,_overlayAppearance,index:index,revealedCount:candles.length);
    // Price overlays inherit the candle readout's display precision.
    // Only the domain is needed here; the memo reuses it for the plot.
    final digits = _marketReadoutDigits(_priceScale(candles, width, 1));
    return ChartOverlayLegend(key:const Key('chart-overlay-legend'),entries:entries,
      background:Color(_panelSettings.resolvedBackground(dark)),
      foreground:Color(_panelSettings.resolvedAxisInk(dark)),
      format:(v)=>ChartPriceTextFormatter.price(v,digits),
      onSettings:()async{
        _momentum.stop();
        final result=await showDialog<ChartOverlayAppearance>(context:context,
          builder:(_)=>ChartOverlayStyleDialog(initial:_overlayAppearance));
        if(!mounted||result==null)return;
        _indicatorChanged(()=>_overlayAppearance=result);
      });
  }

  Future<void> _showDataWindow() async {
    _momentum.stop();
    final candles=_displayCandles;
    final readout=ChartCandleReadout.resolve(candles,_viewport,_momentumPlotWidth,
      touchX:_sharedCrosshairX);
    if(readout==null){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('حدد شمعة متاحة لعرض بياناتها.')));
      return;
    }
    if(_playing)setState(_stopPlayback);
    final series=<String,List<double?>>{
      for(final item in _overlaySeriesFor(candles))
        if(_overlayAppearance.visible(item.plot))item.label:item.values,
    };
    for(final study in _visibleStudies){
      for(final line in _studyValues(candles,study,_parametersFor(study))){
        if((_studyAppearance[study]??StudyAppearance.standard).visible(line.name)){
          series['${study.titleFor(_parametersFor(study))} · ${line.name}']=line.values;
        }
      }
    }
    final revision=_loadRevision;
    final mode=_mode;
    final replay=_replay;
    final window=ChartDataWindow(candles:candles,
      timestamps:_mode==ChartMode.range?_rangeBarTimestamps:_actualTimestamps,
      series:series,symbol:_symbol,source:_selectedSymbol.source.name,
      timeframe:_mode==ChartMode.range?'Range':_timeframe,replay:_replay,
      priceKind:mode==ChartMode.heikinAshi?'Heikin-Ashi':mode==ChartMode.range?'BID Range':'OHLC',
      sourceCandles:mode==ChartMode.heikinAshi?_actualCandles:null,
      closedCount:_closedDisplayedCandleCount(candles.length),
      selected:readout.index);
    final selected=await Navigator.of(context).push(MaterialPageRoute<ChartDataSelection>(
      builder:(_)=>ChartDataWindowPage(data:window)));
    if(!mounted||selected==null||revision!=_loadRevision||mode!=_mode||replay!=_replay)return;
    final current=_displayCandles;
    final times=mode==ChartMode.range?_rangeBarTimestamps:_actualTimestamps;
    final matched=window.locateSelection(selected,current,times);
    if(matched==null){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('لم يعد بالإمكان تحديد الشمعة نفسها من البيانات الحالية.')));
      return;
    }
    final index=matched.first,end=matched.last;
    final single=index==end;
    final target=single?_viewport.focusBar(index:index,plotWidth:_momentumPlotWidth,candleCount:current.length):
      _viewport.fitRange(first:index,last:end,plotWidth:_momentumPlotWidth,candleCount:current.length);
    if(target==null){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('النطاق أكبر من سعة العرض الحالية. اختر نطاقًا أقصر.')));
      return;
    }
    setState((){
      _stopPlayback();
      _manualPriceScale=null;
      _viewport=target;
      _crosshair=null;
      _studyCrosshairX=single?_viewport.chartX(index:index,candleCount:current.length,plotWidth:_momentumPlotWidth):null;
    });
  }

  void _rangeNavigationNotice(String message, {VoidCallback? auto}) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        // Keep the time-zone control and price-axis affordances tappable.
        margin: const EdgeInsets.fromLTRB(
          12, 0, ChartTimeRulerPainter.axisWidth + 12, 106),
        content: Text(message),
        action: auto == null ? null : SnackBarAction(label: 'ضبط تلقائي', onPressed: auto),
      ));
  }

  Future<void> _autoFitChartRange(Duration duration, int currentStep) async {
    if (!mounted || _replay || _mode == ChartMode.range || !_liveRequested ||
        _loading || _olderLoading || _editingDrawing || _replayHasDrawings || _drawing) {
      if (mounted) _rangeNavigationNotice(
        'بقي الشارت كما هو. الضبط التلقائي غير متاح أثناء Replay أو عند وجود رسومات أو تحميل جارٍ.');
      return;
    }
    final width = _momentumPlotWidth;
    final capacity = width.isFinite ? (width / ChartViewport.minBarWidth).floor() - 1 : 0;
    final symbol = _selectedSymbol;
    final allowed = <String,int>{
      for (final frame in ChartNavigation.frames)
        if (ChartTimeGap.nominalMs(frame) case final step?) frame: step,
      if (symbol.source == TradeSource.binance) '1D': const Duration(days:1).inMilliseconds,
    };
    final frame = ChartNavigation.fittingIntradayFrame(
      spanMs: duration.inMilliseconds, currentStepMs: currentStep,
      capacity: capacity, allowedSteps: allowed);
    if (frame == null) {
      _rangeNavigationNotice('هذا النطاق لا يسع الشاشة في الفواصل الزمنية المدعومة.');
      return;
    }
    final request = ++_autoRangeRequest;
    final revision = _loadRevision;
    final epoch = _marketRefreshEpoch;
    final account = symbol.source == TradeSource.ctrader ? widget.controller.accountId : null;
    final scope = widget.controller.ctraderScope;
    final mode = _mode;
    bool current() => mounted && widget.active && _alertForeground &&
      request == _autoRangeRequest && revision == _loadRevision &&
      epoch == _marketRefreshEpoch && mode == _mode && !_replay &&
      !_loading && !_olderLoading && !_editingDrawing && !_replayHasDrawings && !_drawing &&
      (symbol.source != TradeSource.ctrader ||
        (account == widget.controller.accountId && scope == widget.controller.ctraderScope));
    _momentum.stop();
    setState(() => _pendingAutoRangeFrame = frame);
    try {
      final bars = await widget.controller.history(symbol, frame);
      if (!current()) return;
      try {
        final archived = await MarketCandleStore.read(symbol, frame, account);
        // Validate shared OHLC without splicing disconnected data into the chart.
        MarketCandleStore.mergeVerified(archived, bars);
      } on MarketDataException {
        rethrow;
      } catch (_) {
        // Offline storage is optional; the verified provider is not.
      }
      if (!current()) return;
      final timestamps = bars.map((bar) => bar.timestamp).toList(growable: false);
      final range = ChartNavigation.recentLoadedWindow(timestamps, bars.length,
        spanMs: duration.inMilliseconds, stepMs: allowed[frame]!,
        requireContinuous: symbol.source == TradeSource.binance);
      if (range == null) {
        _rangeNavigationNotice('المصدر لم يرجع تاريخًا يغطي كامل المدة. لم يتغير الشارت.');
        return;
      }
      final fitted = range.first == range.last
        ? _viewport.focusBar(index: range.first, plotWidth: _momentumPlotWidth,
            candleCount: bars.length)
        : _viewport.fitRange(first: range.first, last: range.last,
            plotWidth: _momentumPlotWidth, candleCount: bars.length);
      if (fitted == null) {
        _rangeNavigationNotice('النطاق لا يسع عرض الشاشة الحالي. لم يتغير الشارت.');
        return;
      }
      _changeChartContext(timeframe: frame, verifiedRange: (bars: bars, viewport: fitted));
    } catch (_) {
      if (current()) _rangeNavigationNotice('تعذر التحقق من نطاق المصدر. بقي الشارت والفاصل كما هما.');
    } finally {
      if (mounted && request == _autoRangeRequest) {
        setState(() => _pendingAutoRangeFrame = null);
      }
    }
  }

  Future<void> _goToChartDate() async {
    _momentum.stop();
    final timestamps = _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
    int searchableCount() => _closedDisplayedCandleCount(_displayCandles.length);
    final count = math.min(searchableCount(), timestamps.length);
    if (count == 0 || timestamps.first <= 0 || timestamps[count - 1] <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('حمّل بيانات السوق أولًا للانتقال إلى تاريخ.')));
      return;
    }
    final revision = _loadRevision;
    final wasReplay = _replay;
    final mode = _mode;
    bool stillCurrent() => mounted && revision == _loadRevision &&
      wasReplay == _replay && mode == _mode;
    final fixedStep = mode == ChartMode.range ? null :
      ChartTimeGap.nominalMs(_timeframe) ??
        (_timeframe == '1D' && _selectedSymbol.source == TradeSource.binance
          ? const Duration(days: 1).inMilliseconds : null);
    final destination = await showDialog<_ChartDateDestination>(
      context: context, builder: (context) =>
        SimpleDialog(title: const Text('الانتقال على الشارت'), children: [
          SimpleDialogOption(key: const Key('chart-go-single'),
            onPressed: () => Navigator.pop(context, _ChartDateDestination.day),
            child: const Text('تاريخ')),
          SimpleDialogOption(key: const Key('chart-go-minute'),
            onPressed: () => Navigator.pop(context, _ChartDateDestination.minute),
            child: const Text('تاريخ ووقت محدد')),
          SimpleDialogOption(key: const Key('chart-go-range'),
            onPressed: () => Navigator.pop(context, _ChartDateDestination.range),
            child: const Text('نطاق مخصص')),
          if (!wasReplay && _canChooseReplayAnchor)
            SimpleDialogOption(key: const Key('chart-go-replay-at-time'),
              onPressed: () => Navigator.pop(context, _ChartDateDestination.replayStart),
              child: const Text('بدء Replay بتاريخ ووقت')),
          if (fixedStep != null) ...[
            const Divider(),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 24),
              child: Text('من آخر شمعة مغلقة · دون تغيير الفاصل',
                textDirection: TextDirection.rtl)),
            for (final preset in _ChartDateDestination.values.where((v) =>
                (v.duration?.inMilliseconds ?? 0) >= fixedStep))
              SimpleDialogOption(key: Key('chart-go-preset-${preset.name}'),
                onPressed: () => Navigator.pop(context, preset),
                child: Text(preset.label!, textDirection: TextDirection.rtl)),
          ],
        ]));
    if (destination == null || !stillCurrent()) return;
    if (destination == _ChartDateDestination.replayStart) {
      await _chooseReplayStartByDate();
      return;
    }
    final ChartViewport target;
    int? selectedMinuteIndex;
    final duration = destination.duration;
    if (destination == _ChartDateDestination.range || duration != null) {
      final selected = duration == null
        ? await showDialog<({DateTime start, DateTime end})>(
            context: context, builder: (_) => _ChartDateRangeDialog(
              chartZone: _symbolSettings.timeZone))
        : null;
      if ((duration == null && selected == null) || !stillCurrent()) return;
      final current = mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
      final visibleCount = _displayCandles.length;
      final range = duration != null
        ? ChartNavigation.recentLoadedWindow(current, searchableCount(),
            spanMs: duration.inMilliseconds, stepMs: fixedStep!,
            requireContinuous: _selectedSymbol.source == TradeSource.binance)
        : ChartNavigation.withinMinutes(
            current, searchableCount(), selected!.start, selected.end);
      final auto = duration != null && fixedStep != null && !wasReplay
        ? () {
            if (stillCurrent()) unawaited(_autoFitChartRange(duration, fixedStep));
          } : null;
      if (range == null) {
        _rangeNavigationNotice(duration != null
          ? 'التاريخ المحمّل لا يغطي هذه المدة. اختر مدة أقصر أو حمّل شموعًا أقدم.'
          : 'لا توجد شموع في هذا النطاق ضمن التاريخ المتاح.', auto: auto);
        return;
      }
      final fitted = range.first == range.last
        ? _viewport.focusBar(index: range.first, plotWidth: _momentumPlotWidth,
            candleCount: visibleCount)
        : _viewport.fitRange(first: range.first, last: range.last,
            plotWidth: _momentumPlotWidth, candleCount: visibleCount);
      if (fitted == null) {
        _rangeNavigationNotice(
          'النطاق أكبر من سعة العرض. اختر مدة أقصر أو فريمًا أكبر.', auto: auto);
        return;
      }
      target = fitted;
    } else if (destination == _ChartDateDestination.minute) {
      final selected = await showDialog<DateTime>(
        context: context, builder: (_) => _ChartMinuteDialog(
          chartZone: _symbolSettings.timeZone));
      if (selected == null || !stillCurrent()) return;
      final current = mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
      final match = ChartNavigation.withinMinutes(
        current, searchableCount(), selected, selected);
      if (match == null) {
        _rangeNavigationNotice('لا توجد شمعة مُغلقة في الدقيقة المحددة ضمن التاريخ المعروض.');
        return;
      }
      selectedMinuteIndex = match.first;
      target = _viewport.focusBar(index: match.first, plotWidth: _momentumPlotWidth,
        candleCount: _displayCandles.length);
    } else {
      final first = ChartNavigation.utcDay(timestamps.first);
      final last = ChartNavigation.utcDay(timestamps[count - 1]);
      final selected = await showDatePicker(context: context,
        firstDate: first, lastDate: last, initialDate: last,
        helpText: 'الانتقال إلى تاريخ (UTC)',
        confirmText: 'انتقال', cancelText: 'إلغاء');
      if (selected == null || !stillCurrent()) return;
      final current = mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
      final visibleCount = _displayCandles.length;
      final index = ChartNavigation.firstOnDay(current, searchableCount(), selected);
      if (index == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لا توجد شموع متاحة في هذا اليوم ضمن البيانات المحمّلة.')));
        return;
      }
      target = _viewport.focusBar(index: index,
        plotWidth: _momentumPlotWidth, candleCount: visibleCount);
    }
    _momentum.stop();
    final minuteIndex = selectedMinuteIndex;
    setState(() {
      _stopPlayback();
      _crosshair = null;
      _studyCrosshairX = minuteIndex == null ? null : target.chartX(
        index: minuteIndex, candleCount: _displayCandles.length,
        plotWidth: _momentumPlotWidth);
      _manualPriceScale = null;
      _viewport = target;
    });
  }

  Future<void> _showAnalysisHub() async {
    _momentum.stop();
    final action = await showModalBottomSheet<AnalysisHubAction>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (sheetContext) => AnalysisHubSheet(
        saveLayoutEnabled: _mode != ChartMode.range,
        onAction: (selection) => Navigator.pop(sheetContext, selection),
      ),
    );
    if (!mounted || action == null) return;
    await _runAnalysisHubAction(action);
  }

  Future<void> _runAnalysisHubAction(AnalysisHubAction action) async {
    switch (action) {
      case AnalysisHubAction.layoutFormat:
        await _showChartAppearance();
      case AnalysisHubAction.drawingSettings:
        await _showMagnetSettings();
      case AnalysisHubAction.indicators:
        await _showIndicatorCatalog();
      case AnalysisHubAction.replay:
        // Replay is always owned by this ChartScreen, never a separate page.
        _toggleReplay();
      case AnalysisHubAction.chartType:
        await _showChartTypePicker();
      case AnalysisHubAction.objectTree:
        await _showObjectTree();
      case AnalysisHubAction.symbolInformation:
      case AnalysisHubAction.dataSource:
        await _showMarketInformation();
      case AnalysisHubAction.tradeWithBroker:
        if (widget.onOpenAccount != null) {
          widget.onOpenAccount!();
        } else {
          await _showUnavailableAnalysisAction(action);
        }
      case AnalysisHubAction.saveLayout:
      case AnalysisHubAction.newLayout:
        await _showPresetLibrary(templates: false, startWithSave: true);
      case AnalysisHubAction.layoutManager:
      case AnalysisHubAction.openLayout:
        await _showPresetLibrary(templates: false);
      case AnalysisHubAction.indicatorTemplates:
        await _showPresetLibrary(templates: true);
      case AnalysisHubAction.compare:
        if (_replay || _mode == ChartMode.range || _actualBars.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('المقارنة متاحة للشموع الزمنية المحملة خارج Replay.')));
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
          ChartComparisonPage(controller: widget.controller, primary: _selectedSymbol,
            timeframe: _timeframe, primaryBars: List.of(_actualBars))));
      case AnalysisHubAction.alerts:
        if (_replay || _mode == ChartMode.range || _actualBars.isEmpty || _loading) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('حمّل شموعًا زمنية حقيقية خارج Replay لإنشاء تنبيه.')));
          return;
        }
        final scope = _alertScope;
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
          ChartPriceAlertsPage(book: _priceAlerts, scope: scope, symbol: _symbol,
            timeframe: _timeframe, baseline: () =>
              mounted && !_replay && !_loading && _mode != ChartMode.range &&
              _alertScope == scope && _actualBars.isNotEmpty ? _actualBars.last : null)));
    }
  }

  bool _presetLibraryBusy = false;

  ChartLayoutPreset _capturePreset(bool templates) => ChartLayoutPreset(
    indicators: _captureIndicatorPreferences(),
    kind: templates ? null : _chartKind,
    panel: templates ? null : _panelSettings,
    scale: templates ? null : _scaleSettings,
    symbol: templates ? null : _symbolSettings,
  );

  void _applyPreset(ChartLayoutPreset preset) {
    if (!preset.indicatorOnly && _mode == ChartMode.range) return;
    _momentum.stop();
    _indicatorChanged(() {
      _applyIndicatorPreferences(preset.indicators);
      if (!preset.indicatorOnly) {
        _chartKind = preset.kind!;
        _replayAnchorScope = null;
        _clearReplayIntrabarWindow();
        _mode = _chartKind == ChartKind.heikinAshi ? ChartMode.heikinAshi : ChartMode.candles;
        _panelSettings = preset.panel!;
        _scaleSettings = preset.scale!;
        _symbolSettings = preset.symbol!;
        _manualPriceScale = null;
        _viewport = _viewport.withRightMarginBars(_panelSettings.rightMarginBars.toDouble());
        _crosshair=null;_studyCrosshairX=null;
      }
    });
    if (!preset.indicatorOnly) {
      unawaited(_savePanelSettings(_panelSettings));
      unawaited(_saveScaleSettings(_scaleSettings));
      unawaited(_saveSymbolSettings(_symbolSettings));
    }
  }

  Future<String?> _presetName({String initial = ''}) async {
    var name = initial;
    return showDialog<String>(context: context, builder: (dialogContext) =>
      StatefulBuilder(builder: (_, update) => AlertDialog(
        title: const Text('اسم القالب'),
        content: TextFormField(key: const Key('chart-preset-name'),
          initialValue: initial, maxLength: 48, autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم مميز'),
          onChanged: (value) => update(() => name = value)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(key: const Key('chart-preset-name-confirm'),
            onPressed: ChartLayoutLibrary.validName(name) ?
              () => Navigator.pop(dialogContext, name.trim()) : null,
            child: const Text('تأكيد')),
        ],
      )));
  }

  Future<void> _showPresetLibrary({required bool templates, bool startWithSave = false}) async {
    if (_presetLibraryBusy) return;
    if (!templates && _mode == ChartMode.range) {
      _drawingNotice('التخطيطات الزمنية غير متاحة في وضع المدى؛ قوالب المؤشرات متاحة.');
      return;
    }
    _presetLibraryBusy = true;
    try {
      var library = ChartLayoutLibrary.decode(
        await _panelSettingsStorage.read(key: ChartLayoutLibrary.storageKey));
      if (!mounted) return;
      Future<void> save(String? oldName) async {
        final name = await _presetName(initial: oldName ?? '');
        if (name == null || !mounted) return;
        if (oldName != null) {
          library = library.rename(oldName, name);
        } else {
          final exists = library.items.containsKey(name);
          if (exists && !await _confirmWorkspaceAction('استبدال القالب', 'استبدال القالب المحفوظ بهذا الاسم؟')) return;
          if (!mounted || (!templates && _mode == ChartMode.range)) return;
          library = library.put(name, _capturePreset(templates), replace: exists);
        }
        await _panelSettingsStorage.write(key: ChartLayoutLibrary.storageKey, value: library.encode());
        if (mounted) _drawingNotice('حُفظ القالب محليًا');
      }
      if (startWithSave) { await save(null); return; }
      final names = library.items.entries.where((e) => e.value.indicatorOnly == templates).toList();
      final result = await showModalBottomSheet<({String action, String name})>(
        context: context, isScrollControlled: true, showDragHandle: true,
        builder: (sheetContext) => SafeArea(child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .65,
          child: Column(children: [
            TradeSectionTitle(templates ? 'قوالب المؤشرات' : 'التخطيطات المحلية'),
            Padding(padding: const EdgeInsets.all(8), child: FilledButton.icon(
              key: const Key('chart-preset-save'),
              icon: const Icon(Icons.add), label: const Text('حفظ الإعدادات الحالية'),
              onPressed: () => Navigator.pop(sheetContext, (action: 'save', name: '')))),
            Expanded(child: names.isEmpty ? const Center(child: Text('لا توجد قوالب محفوظة')) :
              ListView.builder(itemCount: names.length, itemBuilder: (_, i) {
                final item = names[i];
                return ListTile(key: Key('chart-preset-item-${item.key}'),
                  title: Text(item.key),
                  subtitle: Text(item.value.indicatorOnly ? 'المؤشرات فقط' : item.value.kind!.label),
                  onTap: () => Navigator.pop(sheetContext, (action: 'apply', name: item.key)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'إعادة تسمية القالب', icon: const Icon(Icons.edit_outlined),
                      onPressed: () => Navigator.pop(sheetContext, (action: 'rename', name: item.key))),
                    IconButton(tooltip: 'حذف القالب', icon: const Icon(Icons.delete_outline),
                      onPressed: () => Navigator.pop(sheetContext, (action: 'delete', name: item.key))),
                  ]));
              })),
          ]),
        )),
      );
      if (!mounted || result == null) return;
      switch (result.action) {
        case 'save':
          await save(null);
        case 'rename':
          await save(result.name);
        case 'delete':
          if (await _confirmWorkspaceAction('حذف القالب', 'حذف هذا القالب المحلي فقط؟')) {
            library = library.remove(result.name);
            await _panelSettingsStorage.write(key: ChartLayoutLibrary.storageKey, value: library.encode());
            if (mounted) _drawingNotice('حُذف القالب');
          }
        case 'apply':
          final preset = library.items[result.name];
          if (preset != null && (preset.indicatorOnly || _mode != ChartMode.range)) {
            _applyPreset(preset);
            _drawingNotice('تم تطبيق القالب دون تغيير بيانات السوق');
          }
      }
    } catch (_) {
      if (mounted) _drawingNotice('تعذر تنفيذ العملية؛ تحقق من الاسم والتخزين المحلي.');
    } finally {
      _presetLibraryBusy = false;
    }
  }

  Future<void> _showUnavailableAnalysisAction(AnalysisHubAction action) async {
    await showDialog<void>(context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(action.label, textDirection: TextDirection.rtl),
        content: const Text(
          'هذه الوظيفة ظاهرة في المرجع، لكن TradeLab لا يملك محركًا '
          'جاهزًا لتنفيذها حاليًا. لم يتم حفظ مخطط أو إنشاء تنبيه أو '
          'تغيير بيانات السوق.',
          textDirection: TextDirection.rtl),
        actions: [TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('حسنًا'))],
      ));
  }

  Future<ChartStudyParameters?> _editStudyParameters(
      BuildContext sheetContext, ChartStudy study) {
    final initial = _parametersFor(study);
    var length = initial.length;
    var slow = initial.slow;
    var signal = initial.signal;
    return showDialog<ChartStudyParameters>(
      context: sheetContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) {
          final proposed = (length: length, slow: slow, signal: signal);
          Widget field(String id, String label, int value,
              ValueChanged<int> onChanged) => TextFormField(
            key: Key(id),
            initialValue: '$value',
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: label),
            onChanged: (text) => updateDialog(() =>
              onChanged(int.tryParse(text) ?? 0)),
          );
          return AlertDialog(
            title: Text(study.titleFor(initial)),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                field('study-length', study == ChartStudy.macd || study == ChartStudy.awesomeOscillator
                  ? 'الفترة السريعة' : 'الفترة', initial.length,
                  (value) => length = value),
                if (study == ChartStudy.macd || study == ChartStudy.stochastic || study == ChartStudy.awesomeOscillator)
                  field('study-slow', study == ChartStudy.stochastic ? 'تنعيم %K' : 'الفترة البطيئة', initial.slow,
                    (value) => slow = value),
                if (study == ChartStudy.macd || study == ChartStudy.dmi || study == ChartStudy.stochastic)
                  field('study-signal', study == ChartStudy.dmi
                    ? 'تنعيم ADX' : study == ChartStudy.stochastic ? 'تنعيم %D' : 'فترة الإشارة', initial.signal,
                    (value) => signal = value),
                if (!study.accepts(proposed))
                  const Text('تحقق من الفترات (1–500)، ومن أن السريعة أقل من البطيئة عند وجودهما.',
                    style: TextStyle(color: Colors.red)),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء')),
              FilledButton(key: const Key('study-apply'),
                onPressed: study.accepts(proposed)
                  ? () => Navigator.pop(dialogContext, proposed) : null,
                child: const Text('تطبيق')),
            ],
          );
        },
      ),
    );
  }

  Future<({int length, double factor})?> _editOverlay(
      BuildContext sheetContext, String name, int initialLength,
      {double? initialFactor, int minimumLength = 1}) {
    var length = initialLength;
    var factor = initialFactor ?? 3.0;
    return showDialog<({int length, double factor})>(
      context: sheetContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) {
          final valid = length >= minimumLength && ChartIndicatorPreferences.validLength(length) &&
              ChartIndicatorPreferences.validFactor(factor);
          return AlertDialog(
            title: Text(name),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                key: const Key('overlay-length'),
                initialValue: '$initialLength',
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: 'الفترة ($minimumLength–500)'),
                onChanged: (value) => updateDialog(() =>
                    length = int.tryParse(value) ?? 0),
              ),
              if (initialFactor != null)
                TextFormField(
                  key: const Key('overlay-factor'),
                  initialValue: '$initialFactor',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'المعامل'),
                  onChanged: (value) => updateDialog(() =>
                    factor = double.tryParse(value) ?? 0),
                ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء')),
              FilledButton(key: const Key('overlay-apply'),
                onPressed: valid ? () => Navigator.pop(dialogContext,
                  (length: length, factor: factor)) : null,
                child: const Text('تطبيق')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showIndicatorCatalog() async {
    await showModalBottomSheet<void>(context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: StatefulBuilder(
        builder: (context, updateSheet) => SingleChildScrollView(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const TradeSectionTitle('المؤشرات'),
            SwitchListTile(
              key: const Key('analysis-sma12-toggle'),
              title: Text('المتوسط المتحرك البسيط ($_smaLength)',
                textDirection: TextDirection.rtl),
              subtitle: const Text('مُحتسب من شموع السوق المعروضة فقط',
                textDirection: TextDirection.rtl),
              secondary: IconButton(key: const Key('sma-settings'),
                icon: const Icon(Icons.settings_outlined), tooltip: 'إعدادات SMA',
                onPressed: () async {
                  final result = await _editOverlay(sheetContext, 'SMA', _smaLength);
                  if (!mounted || result == null) return;
                  _indicatorChanged(() => _smaLength = result.length);
                  if (sheetContext.mounted) updateSheet(() {});
                }),
              value: _showIndicators,
              onChanged: (value) {
                _indicatorChanged(() => _showIndicators = value);
                updateSheet(() {});
              },
            ),
            SwitchListTile(
              key: const Key('analysis-ema14-toggle'),
              title: Text('المتوسط المتحرك الأسي (EMA $_emaLength)',
                textDirection: TextDirection.rtl),
              secondary: IconButton(key: const Key('ema-settings'),
                icon: const Icon(Icons.settings_outlined), tooltip: 'إعدادات EMA',
                onPressed: () async {
                  final result = await _editOverlay(sheetContext, 'EMA', _emaLength);
                  if (!mounted || result == null) return;
                  _indicatorChanged(() => _emaLength = result.length);
                  if (sheetContext.mounted) updateSheet(() {});
                }),
              value: _showEma,
              onChanged: (value) {
                _indicatorChanged(() => _showEma = value);
                updateSheet(() {});
              },
            ),
            SwitchListTile(
              key: const Key('analysis-supertrend-toggle'),
              title: Text('Supertrend (${_trendFactor.toStringAsFixed(_trendFactor == _trendFactor.roundToDouble() ? 0 : 2)}, $_trendLength)'),
              secondary: IconButton(key: const Key('supertrend-settings'),
                icon: const Icon(Icons.settings_outlined), tooltip: 'إعدادات Supertrend',
                onPressed: () async {
                  final result = await _editOverlay(sheetContext, 'Supertrend', _trendLength,
                    initialFactor: _trendFactor);
                  if (!mounted || result == null) return;
                  _indicatorChanged(() {
                    _trendLength = result.length;
                    _trendFactor = result.factor;
                  });
                  if (sheetContext.mounted) updateSheet(() {});
                }),
              value: _showSupertrend,
              onChanged: (value) {
                _indicatorChanged(() => _showSupertrend = value);
                updateSheet(() {});
              },
            ),
            SwitchListTile(
              key: const Key('analysis-bollinger-toggle'),
              title: Text('Bollinger Bands ($_bollingerLength, $_bollingerFactor)'),
              secondary: IconButton(key: const Key('bollinger-settings'),
                icon: const Icon(Icons.settings_outlined), tooltip: 'إعدادات Bollinger',
                onPressed: () async {
                  final result = await _editOverlay(sheetContext, 'Bollinger Bands',
                    _bollingerLength, initialFactor: _bollingerFactor, minimumLength: 2);
                  if (!mounted || result == null) return;
                  _indicatorChanged(() {
                    _bollingerLength = result.length;
                    _bollingerFactor = result.factor;
                  });
                  if (sheetContext.mounted) updateSheet(() {});
                }),
              value: _showBollinger,
              onChanged: (value) {
                _indicatorChanged(() => _showBollinger = value);
                updateSheet(() {});
              },
            ),
            SwitchListTile(
              key: const Key('analysis-source-volume-toggle'),
              title: Text(_volumeTitle, textDirection: TextDirection.rtl),
              subtitle: Text(_mode == ChartMode.range
                ? 'غير متاح لشموع المدى'
                : _selectedSymbol.source == TradeSource.ctrader
                  ? 'تيكات الوسيط للشموع المغلقة فقط'
                  : 'حجم الأصل في Binance للشموع المغلقة فقط',
                textDirection: TextDirection.rtl),
              value: _volumeVisible,
              onChanged: _mode == ChartMode.range ? null : (value) {
                _indicatorChanged(() => _showVolume = value);
                updateSheet(() {});
              },
            ),
            ListTile(key:const Key('overlay-open-style'),
              leading:const Icon(Icons.palette_outlined),title:const Text('مظهر مؤشرات السعر'),
              trailing:const Icon(Icons.chevron_left),onTap:()async{
                final result=await showDialog<ChartOverlayAppearance>(context:sheetContext,
                  builder:(_)=>ChartOverlayStyleDialog(initial:_overlayAppearance));
                if(!mounted||result==null)return;
                _indicatorChanged(()=>_overlayAppearance=result);
                if(sheetContext.mounted)updateSheet((){});
              }),
            ListTile(
              key:const Key('study-open-search-catalog'),
              leading:const Icon(Icons.search),
              title:const Text('البحث في مكتبة المؤشرات'),
              trailing:const Icon(Icons.chevron_left),
              onTap:()async{
                await Navigator.of(sheetContext).push(MaterialPageRoute<void>(
                  builder:(_)=>StudyCatalogPage(active:_activeStudies.toSet(),
                    favorites:_studyFavorites,onAdd:(study){
                      if(!_activeStudies.contains(study))_indicatorChanged(()=>_activeStudies.add(study));
                    },onFavorite:_toggleStudyFavorite)));
                if(sheetContext.mounted)updateSheet((){});
              }),
            DropdownButton<String>(
              key: const Key('analysis-native-study-picker'),
              isExpanded: true,
              value: 'none',
              items: [
                const DropdownMenuItem(value: 'none', child: Text('إضافة مؤشر مستقل')),
                for (final study in ChartStudy.values)
                  DropdownMenuItem(value: study.name,
                    enabled: !_activeStudies.contains(study),
                    child: Text(study.title)),
              ],
              onChanged: (value) {
                if (value == null || value == 'none') return;
                final study = ChartStudy.values.byName(value);
                if (_activeStudies.contains(study)) return;
                _indicatorChanged(() => _activeStudies.add(study));
                updateSheet(() {});
              },
            ),
            if (_activeStudies.isNotEmpty)
              ListTile(
                title: const Text('ارتفاع لوحات المؤشرات'),
                subtitle: Slider(key: const Key('study-pane-height'),
                  min: .15, max: .5, divisions: 7,
                  label: '${(_effectiveStudyFraction * 100).round()}%',
                  value: _effectiveStudyFraction,
                  onChanged: (value) {
                    _indicatorChanged(() => _studyFraction = value);
                    updateSheet(() {});
                  }),
                trailing: Text('${(_effectiveStudyFraction * 100).round()}%'),
              ),
            if (_activeStudies.isNotEmpty)
              Align(alignment: AlignmentDirectional.centerStart,
                child: Wrap(spacing: 6, runSpacing: 0, children: [
                  TextButton.icon(key: const Key('study-show-all'),
                    onPressed: _hiddenStudies.isEmpty ? null : () {
                      _changeStudyVisibility(_hiddenStudies.clear);
                      updateSheet(() {});
                    }, icon: const Icon(Icons.visibility_outlined, size: 17),
                    label: const Text('إظهار الكل')),
                  TextButton.icon(key: const Key('study-hide-all'),
                    onPressed: _visibleStudies.isEmpty ? null : () {
                      _changeStudyVisibility(() => _hiddenStudies.addAll(_activeStudies));
                      updateSheet(() {});
                    }, icon: const Icon(Icons.visibility_off_outlined, size: 17),
                    label: const Text('إخفاء الكل')),
                  TextButton.icon(key: const Key('study-reset-layout'),
                    onPressed: () {
                      _changeStudyVisibility(() {
                        _studyFraction = null;
                        _studyPaneHeights.clear();
                        _studyVerticalZoom.clear();
                      });
                      updateSheet(() {});
                    }, icon: const Icon(Icons.restart_alt, size: 17),
                    label: const Text('إعادة أحجام اللوحات')),
                ])),
            for (final study in _activeStudies)
              ListTile(
                key: Key('study-row-${study.name}'),
                title: Text(study.titleFor(_parametersFor(study)), maxLines: 2,
                  overflow: TextOverflow.ellipsis),
                onTap:()async{
                  final result=await showDialog<StudyAppearance>(context:sheetContext,
                    builder:(_)=>StudyAppearanceDialog(study:study,
                      initial:_studyAppearance[study]??StudyAppearance.standard));
                  if(!mounted||result==null)return;
                  _indicatorChanged((){
                    if(result.isDefault){_studyAppearance.remove(study);}
                    else{_studyAppearance[study]=result;}
                  });
                  if(sheetContext.mounted)updateSheet((){});
                },
                subtitle: Text(_hiddenStudies.contains(study) ? 'مخفي · الإعدادات محفوظة'
                  : (_studyAppearance[study]?.collapsed??false) ? 'مطوي · الإعدادات محفوظة'
                  : 'ارتفاع ${(_paneHeightFactor(study)*100).round()}%'),
                leading: IconButton(key: Key('study-visibility-${study.name}'),
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
                  padding: const EdgeInsets.all(6),
                  tooltip: _hiddenStudies.contains(study) ? 'إظهار المؤشر' : 'إخفاء المؤشر',
                  icon: Icon(_hiddenStudies.contains(study) ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 20),
                  onPressed: () {
                    _changeStudyVisibility(() {
                      if (!_hiddenStudies.add(study)) _hiddenStudies.remove(study);
                    });
                    updateSheet(() {});
                  }),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (_activeStudies.length > 1)
                    IconButton(key: Key('study-up-${study.name}'),
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 40),
                      padding: const EdgeInsets.all(6),
                      tooltip: 'نقل المؤشر للأعلى', icon: const Icon(Icons.arrow_upward, size: 18),
                      onPressed: _activeStudies.first == study ? null : () {
                        _indicatorChanged(() {
                          final i = _activeStudies.indexOf(study);
                          _activeStudies.removeAt(i);
                          _activeStudies.insert(i - 1, study);
                        });
                        updateSheet(() {});
                      }),
                  if (_activeStudies.length > 1)
                    IconButton(key: Key('study-down-${study.name}'),
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 40),
                      padding: const EdgeInsets.all(6),
                      tooltip: 'نقل المؤشر للأسفل', icon: const Icon(Icons.arrow_downward, size: 18),
                      onPressed: _activeStudies.last == study ? null : () {
                        _indicatorChanged(() {
                          final i = _activeStudies.indexOf(study);
                          _activeStudies.removeAt(i);
                          _activeStudies.insert(i + 1, study);
                        });
                        updateSheet(() {});
                      }),
                  IconButton(key: Key('study-settings-${study.name}'),
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 40),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'إعدادات المؤشر', icon: const Icon(Icons.settings_outlined),
                    onPressed: () async {
                      final settings = await _editStudyParameters(sheetContext, study);
                      if (!mounted || settings == null) return;
                      _indicatorChanged(() {
                        _studyParameters[study] = settings;
                        _studyVerticalZoom.remove(study);
                      });
                      if (sheetContext.mounted) updateSheet(() {});
                    }),
                  IconButton(key: Key('study-remove-${study.name}'),
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 40),
                    padding: const EdgeInsets.all(6),
                    tooltip: 'حذف المؤشر', icon: const Icon(Icons.close),
                    onPressed: () {
                      _indicatorChanged(() {
                        _activeStudies.remove(study);
                        _studyVerticalZoom.remove(study);
                        _studyPaneHeights.remove(study);
                        _hiddenStudies.remove(study);
                        _studyAppearance.remove(study);
                      });
                      updateSheet(() {});
                    }),
                ]),
              ),
          ]),
        )),
      )),
    );
  }

  Future<void> _showChartAppearance() async {
    // The reference settings page remains inside the chart tab so the chart,
    // fetched market history, Replay cursor and parent navigation survive.
    _momentum.stop();
    setState(() => _panelSettingsOpen = true);
  }

  String? get _drawingWorkspaceKey {
    if (_replay || _mode == ChartMode.range || _loading ||
        _actualTimestamps.isEmpty || _actualTimestamps.length != _actualCandles.length) return null;
    final source = _selectedSymbol.source;
    final account = widget.controller.accountId;
    if (source == TradeSource.ctrader && (account == null || account.isEmpty)) return null;
    return ChartDrawingWorkspace.storageKey(provider: source.name, symbol: _symbol,
      timeframe: _timeframe, account: account);
  }

  Future<bool> _confirmWorkspaceAction(String title, String message) async =>
    await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text(title), content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('تأكيد')),
      ],
    )) ?? false;

  Future<void> _saveDrawingWorkspace() async {
    final key = _drawingWorkspaceKey;
    if (key == null) return;
    final revision = _loadRevision;
    try {
      final existing = await _drawingFavoritesStorage.read(key: key);
      if (!mounted || revision != _loadRevision || key != _drawingWorkspaceKey) return;
      if (existing != null && !await _confirmWorkspaceAction('استبدال الرسومات المحفوظة',
          'سيتم استبدال النسخة المحلية المحفوظة لهذا الرمز والإطار فقط.')) return;
      if (!mounted || revision != _loadRevision || key != _drawingWorkspaceKey) return;
      final encoded = ChartDrawingWorkspace.encode(_snapshotDrawings(), _actualTimestamps, scope: key);
      await _drawingFavoritesStorage.write(key: key, value: encoded);
      if (mounted) _drawingNotice('حُفظت نسخة محلية من الرسومات');
    } catch (_) {
      if (mounted) _drawingNotice('تعذر حفظ الرسومات؛ لم نغيّر بيانات الشارت.');
    }
  }

  Future<void> _restoreDrawingWorkspace() async {
    final key = _drawingWorkspaceKey;
    if (key == null || _drawingsLocked) return;
    final revision = _loadRevision;
    try {
      final raw = await _drawingFavoritesStorage.read(key: key);
      if (!mounted || revision != _loadRevision || key != _drawingWorkspaceKey) return;
      if (raw == null) {
        _drawingNotice('لا توجد نسخة محفوظة لهذا الرمز والإطار');
        return;
      }
      if (_drawingObjectCount > 0 && !await _confirmWorkspaceAction('استعادة الرسومات',
          'ستُستبدل الرسومات الحالية بالنسخة المحفوظة. يمكنك التراجع.')) return;
      if (!mounted || revision != _loadRevision || key != _drawingWorkspaceKey || _drawingsLocked) return;
      // Resolve against the current verified source after any paging and
      // after confirmation. No closest-timestamp substitution.
      final restored = ChartDrawingWorkspace.decode(raw, _actualTimestamps, scope: key);
      setState(() {
        _saveDrawingUndo();
        _restoreDrawings(restored);
        _drawingsVisible = true;
      });
      _drawingNotice('تمت استعادة الرسومات المحفوظة');
    } on MissingDrawingTimestamp catch (_) {
      if (mounted) _drawingNotice('بعض الشموع الأصلية غير محمّلة. حمّل تاريخًا أقدم ثم أعد الاستعادة.');
    } catch (_) {
      if (mounted) _drawingNotice('تعذر استعادة النسخة دون تغيير الرسومات الحالية.');
    }
  }

  void _focusDrawing(int kind, int index, int? bar) {
    _momentum.stop();
    setState(() {
      _selectedLine = kind == 0 ? index : null;
      _selectedPattern = kind == 1 ? index : null;
      _selectedShort = kind == 2 ? index : null;
      _selectedRectangle = kind == 3 ? index : null;
      _drawingsVisible = true;
      _drawing = true;
      _pendingAnchor = null;
      _secondChannelAnchor = null;
      _placingShort = false;
      _placingRectangle = false;
      _eraserMode = false;
      _rulerMode = false;
      _crosshair = null;
      _studyCrosshairX = null;
      _manualPriceScale = null;
      if (bar != null) {
        _viewport = _viewport.focusBar(index: bar, plotWidth: _momentumPlotWidth,
          candleCount: _displayCandles.length);
      }
    });
  }

  /// Numeric edit preserves source anchors and full double precision.
  Future<void> _editObjectPrices(int kind, int index) async {
    if (_drawingsLocked) return;
    final original = switch (kind) {
      0 => _levels[index] as Object,
      1 => _patterns[index] as Object,
      2 => _shortPositions[index] as Object,
      _ => _rectangles[index] as Object,
    };
    final fields = switch (original) {
      ChartHorizontalLevel level => [('السعر', level.price)],
      ChartPattern p => [
        ('سعر البداية', p.start.price),
        if (!p.tool.oneAnchor) ('سعر النهاية', p.end.price),
        if (p.offsetAnchor != null) ('سعر النقطة الثالثة', p.offsetAnchor!.price),
      ],
      ChartShortPosition p => [('الدخول', p.entry), ('وقف الخسارة', p.stop), ('الهدف', p.target)],
      ChartPriceRectangle p => [('الحد الأعلى', p.upper), ('الحد الأدنى', p.lower)],
      _ => <(String, double)>[],
    };
    if (fields.isEmpty) return;
    final values = fields.map<double?>((f) => f.$2).toList();
    bool valid() {
      if (values.any((v) => v == null || !v.isFinite)) return false;
      if (original is ChartShortPosition) {
        final e = values[0]!, stop = values[1]!, target = values[2]!;
        return e > 0 && stop > 0 && target > 0 &&
          (original.isLong ? stop < e && e < target : target < e && e < stop);
      }
      if (original is ChartPriceRectangle) return values[0]! > values[1]! && values[1]! > 0;
      return true;
    }
    final revision = _loadRevision, replay = _replay;
    final confirmed = await showDialog<bool>(context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, update) => AlertDialog(
        title: const Text('تعديل الأسعار الدقيقة'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < fields.length; i++)
              TextFormField(key: Key('drawing-exact-price-$i'),
                initialValue: fields[i].$2.toString(),
                textDirection: TextDirection.ltr,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: fields[i].$1),
                onChanged: (text) => update(() => values[i] = double.tryParse(text))),
            if (!valid()) const Text('تحقق من ترتيب الأسعار والقيم المدخلة.'),
          ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('drawing-exact-price-apply'),
            onPressed: valid() ? () => Navigator.pop(dialogContext, true) : null,
            child: const Text('تطبيق')),
        ],
      )));
    if (confirmed != true || !mounted || !valid() || _drawingsLocked ||
        revision != _loadRevision || replay != _replay) return;
    final current = switch (kind) {
      0 => index < _levels.length ? _levels[index] : null,
      1 => index < _patterns.length ? _patterns[index] : null,
      2 => index < _shortPositions.length ? _shortPositions[index] : null,
      _ => index < _rectangles.length ? _rectangles[index] : null,
    };
    if (current != original) {
      _drawingNotice('تغيرت مواضع الرسومات أثناء التحرير. أعد المحاولة.');
      return;
    }
    setState(() {
      _saveDrawingUndo();
      switch (original) {
        case ChartHorizontalLevel level:
          _levels[index] = (price: values[0]!, hidden: level.hidden);
        case ChartPattern p:
          final start = ChartAnchor(p.start.index, values[0]!);
          final end = p.tool.oneAnchor ? start : ChartAnchor(p.end.index, values[1]!);
          final offset = p.offsetAnchor == null ? null :
            ChartAnchor(p.offsetAnchor!.index, values.last!);
          _patterns[index] = p.withAnchors(first: start, last: end, third: offset);
        case ChartShortPosition p:
          _shortPositions[index] = p.edited(entry: values[0], stop: values[1], target: values[2])!;
        case ChartPriceRectangle p:
          _rectangles[index] = p.edited(upper: values[0], lower: values[1])!;
      }
    });
  }

  Future<void> _showObjectTree() async {
    _momentum.stop();
    final revealedCount = _displayCandles.length;
    final objects = <({int kind, int index, String title, String detail, int? bar, bool hidden})>[
      for (var i = 0; i < _levels.length; i++)
        (kind: 0, index: i, title: 'خط أفقي', detail: _levels[i].price.toString(), bar: null, hidden: _levels[i].hidden),
      for (var i = 0; i < _patterns.length; i++)
        if (_patterns[i].visibleAt(revealedCount))
        (kind: 1, index: i, title: _patterns[i].tool.arabicLabel,
          detail: '${_patterns[i].start.price} — ${_patterns[i].end.price}',
          bar: _patterns[i].start.index, hidden: _patterns[i].hidden),
      for (var i = 0; i < _shortPositions.length; i++)
        if (_shortPositions[i].visibleAt(revealedCount))
        (kind: 2, index: i, title: _shortPositions[i].isLong ? 'مركز شراء' : 'مركز بيع',
          detail: 'دخول ${_shortPositions[i].entry}', bar: _shortPositions[i].startIndex,
          hidden: _shortPositions[i].hidden),
      for (var i = 0; i < _rectangles.length; i++)
        if (_rectangles[i].visibleAt(revealedCount))
        (kind: 3, index: i, title: 'مستطيل سعري',
          detail: '${_rectangles[i].lower} — ${_rectangles[i].upper}', bar: _rectangles[i].startIndex,
          hidden: _rectangles[i].hidden),
    ];
    final revision = _loadRevision;
    final replay = _replay;
    final rangeSource = _actualRange;
    final result = await showModalBottomSheet<({String action, int kind, int index, int? bar})>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheetContext) => SafeArea(child: SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .68,
        child: Column(children: [
          const TradeSectionTitle('شجرة الكائنات'),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
            Expanded(child: OutlinedButton.icon(key: const Key('drawing-workspace-save'),
              onPressed: _drawingWorkspaceKey == null ? null :
                () => Navigator.pop(sheetContext, (action: 'save', kind: 0, index: 0, bar: null)),
              icon: const Icon(Icons.save_outlined), label: const Text('حفظ'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(key: const Key('drawing-workspace-restore'),
              onPressed: _drawingWorkspaceKey == null || _drawingsLocked ? null :
                () => Navigator.pop(sheetContext, (action: 'restore', kind: 0, index: 0, bar: null)),
              icon: const Icon(Icons.restore), label: const Text('استعادة'))),
          ])),
          if (_drawingWorkspaceKey == null)
            const Padding(padding: EdgeInsets.all(8), child: Text(
              'حفظ الرسومات متاح بعد تحميل الشموع الزمنية، خارج Replay والرينج.')),
          Expanded(child: objects.isEmpty ? const Center(child: Text('لا توجد رسومات')) :
            ListView.builder(itemCount: objects.length, itemBuilder: (_, i) {
              final item = objects[i];
              return ListTile(key: Key('drawing-object-${item.kind}-${item.index}'),
                title: Text(item.title), subtitle: Text(item.detail, textDirection: TextDirection.ltr),
                leading: Icon(item.hidden ? Icons.visibility_off_outlined : Icons.layers_outlined),
                onTap: item.hidden ||
                  (item.bar != null && item.bar! >= _displayCandles.length) ? null :
                  () => Navigator.pop(sheetContext,
                    (action: 'focus', kind: item.kind, index: item.index, bar: item.bar)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    key: Key(item.kind == 1 ? 'drawing-object-visibility-${item.index}'
                        : 'drawing-object-visibility-${item.kind}-${item.index}'),
                    tooltip: item.hidden ? 'إظهار الرسم' : 'إخفاء الرسم',
                    icon: Icon(item.hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed:_drawingsLocked?null:()=>Navigator.pop(sheetContext,
                      (action:'visibility',kind:item.kind,index:item.index,bar:item.bar))),
                  IconButton(key: Key('drawing-object-edit-${item.kind}-${item.index}'),
                    tooltip: 'تعديل الأسعار', icon: const Icon(Icons.edit_outlined),
                    onPressed: _drawingsLocked ? null : () => Navigator.pop(sheetContext,
                      (action: 'edit', kind: item.kind, index: item.index, bar: item.bar))),
                  IconButton(key: Key('drawing-object-delete-${item.kind}-${item.index}'),
                    tooltip: 'حذف الرسم', icon: const Icon(Icons.delete_outline),
                    onPressed: _drawingsLocked ? null : () => Navigator.pop(sheetContext,
                      (action: 'delete', kind: item.kind, index: item.index, bar: item.bar))),
                ]),
              );
            })),
        ]),
      )),
    );
    if (result == null || !mounted || revision != _loadRevision || replay != _replay ||
        (_mode == ChartMode.range && !identical(rangeSource, _actualRange))) return;
    if (result.action == 'save') { await _saveDrawingWorkspace(); return; }
    if (result.action == 'restore') { await _restoreDrawingWorkspace(); return; }
    final size = switch (result.kind) {
      0 => _levels.length, 1 => _patterns.length, 2 => _shortPositions.length,
      3 => _rectangles.length, _ => 0,
    };
    if (result.index < 0 || result.index >= size) return;
    final stillVisible = switch (result.kind) {
      1 => _patterns[result.index].visibleAt(_displayCandles.length),
      2 => _shortPositions[result.index].visibleAt(_displayCandles.length),
      3 => _rectangles[result.index].visibleAt(_displayCandles.length),
      _ => true,
    };
    if (!stillVisible) return;
    bool hiddenDrawing(int kind, int index) => switch (kind) {
      0 => _levels[index].hidden,
      1 => _patterns[index].hidden,
      2 => _shortPositions[index].hidden,
      3 => _rectangles[index].hidden,
      _ => false,
    };
    if (result.action == 'visibility' && !_drawingsLocked) {
      final index = result.index;
      final hide = !hiddenDrawing(result.kind, index);
      setState(() {
        _saveDrawingUndo();
        switch (result.kind) {
          case 0:
            _levels[index] = (price: _levels[index].price, hidden: hide);
            if (hide && _selectedLine == index) _selectedLine = null;
          case 1:
            _patterns[index] = _patterns[index].styled(hidden: hide);
            if (hide && _selectedPattern == index) _selectedPattern = null;
          case 2:
            _shortPositions[index] = _shortPositions[index].edited(hidden: hide)!;
            if (hide && _selectedShort == index) _selectedShort = null;
          case 3:
            _rectangles[index] = _rectangles[index].edited(hidden: hide)!;
            if (hide && _selectedRectangle == index) _selectedRectangle = null;
        }
      });
      return;
    }
    if (result.action == 'edit') { await _editObjectPrices(result.kind, result.index); return; }
    if (result.action == 'focus') {
      if (hiddenDrawing(result.kind, result.index)) return;
      // Re-read the current object's index after any history prepend
      // that occurred while the sheet was open.
      final bar = switch (result.kind) {
        1 => _patterns[result.index].start.index,
        2 => _shortPositions[result.index].startIndex,
        3 => _rectangles[result.index].startIndex,
        _ => null,
      };
      _focusDrawing(result.kind, result.index, bar);
    } else if (result.action == 'delete' && !_drawingsLocked) {
      setState(() {
        _saveDrawingUndo();
        switch (result.kind) {
          case 0: _levels.removeAt(result.index);
          case 1: _patterns.removeAt(result.index);
          case 2: _shortPositions.removeAt(result.index);
          case 3: _rectangles.removeAt(result.index);
        }
        _restoreDrawings(_snapshotDrawings());
      });
    }
  }

  Future<void> _showMarketInformation() async {
    final source = _selectedSymbol.source == TradeSource.ctrader
        ? 'cTrader' : 'Binance';
    await showDialog<void>(context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('معلومات الشارت',
          textDirection: TextDirection.rtl),
        content: Text('الرمز: $_symbol\nالمصدر: $source\n'
          'الإطار: $_timeframe\nعدد الشموع المحمّلة: ${_displayCandles.length}\n'
          'Replay: ${_replay ? 'نشط' : 'غير نشط'}',
          textDirection: TextDirection.rtl),
        actions: [TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('إغلاق'))],
      ),
    );
  }

  Future<void> _showChartTypePicker() async {
    _momentum.stop();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      // The reference leaves the small chart header and system status bar
      // undimmed above this nearly full-height bottom sheet.
      barrierColor: Colors.transparent,
      builder: (sheetContext) => ChartTypeSheet(
        selected: _chartKind,
        onUnavailable: (kind) => showDialog<void>(
          context: sheetContext,
          builder: (dialogContext) => AlertDialog(
            title: Text(kind.label, textDirection: TextDirection.rtl),
            content: const Text(
              'هذا النوع ظاهر في المرجع البصري، لكن محركه غير منفذ في TradeLab بعد. '
              'لن يتم عرضه على أنه شموع عادية أو بيانات سوق وهمية.',
              textDirection: TextDirection.rtl,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('حسنًا'),
              ),
            ],
          ),
        ),
        onSelect: (kind) async {
          final nextMode = switch (kind) {
            ChartKind.heikinAshi => ChartMode.heikinAshi,
            ChartKind.range => ChartMode.range,
            _ => ChartMode.candles,
          };
          final reload = _mode.requiresHistoryReload(nextMode);
          if (nextMode != _mode || kind != _chartKind) {
            setState(() {
              _chartKind = kind;
              if (_mode != nextMode) _studyVerticalZoom.clear();
              _replayAnchorScope = null;
              _clearReplayIntrabarWindow();
              _mode = nextMode;
              _manualPriceScale = null;
              if (reload) {
                // Range has different bar identities; merely opening or
                // dismissing this sheet never resets zoom, Replay or cache.
                _viewport = _freshViewport();
                _resetDrawingObjects();
              }
            });
          }
          Navigator.pop(sheetContext);
          if (nextMode == ChartMode.range) {
            // Preserve the established BID tick sizing and fetch sequence.
            await _showRangeSettings(reloadOnChange: !reload);
          }
          if (mounted && reload && _liveRequested) _loadRealHistory();
        },
      ),
    );
  }

  Future<void> _showRangeSettings({bool reloadOnChange = true}) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const TradeSectionTitle('إعدادات شموع المدى'),
            const Text('حجم المدى بالنقاط حسب دقة تسعير الرمز. الحساب الحقيقي يستخدم تيكات BID من cTrader فقط.'),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final size in const [100, 250, 500, 1000, 2000, 5000])
                ChoiceChip(
                  label: Text('$size'),
                  selected: _rangeTicks == size,
                  onSelected: (_) {
                    final changed = _rangeTicks != size;
                    if (changed) {
                      setState(() {
                        _rangeTicks = size;
                        _viewport = _freshViewport();
                        _resetDrawingObjects();
                      });
                    }
                    Navigator.pop(sheetContext);
                    if (changed && reloadOnChange && _liveRequested) {
                      _loadRealHistory();
                    }
                  },
                ),
            ]),
            const SizedBox(height: 16),
          ]),
        ),
      ),
    );
  }

  Future<void> _loadDrawingRailExpanded() async {
    final revision = _drawingRailRevision;
    try {
      final value = await _drawingFavoritesStorage.read(key: _drawingRailExpandedKey);
      if (!mounted || revision != _drawingRailRevision ||
          (value != 'true' && value != 'false')) return;
      final next = value == 'true';
      if (next != _drawingRailExpanded) {
        setState(() => _drawingRailExpanded = next);
      }
    } catch (_) {
      // A preference failure must leave the drawing toolbar usable.
    }
  }

  void _toggleDrawingRail() {
    final next = !_drawingRailExpanded;
    _drawingRailRevision++;
    setState(() => _drawingRailExpanded = next);
    _drawingRailWrites = _drawingRailWrites.then((_) async {
      try {
        await _drawingFavoritesStorage.write(
          key: _drawingRailExpandedKey, value: '$next');
      } catch (_) {
        // Keep the in-session choice even when local storage is unavailable.
      }
    });
  }

  Future<void> _loadMagnetMode() async {
    final revision = _magnetRevision;
    try {
      final stored = await _drawingFavoritesStorage.read(key: _magnetModeKey);
      if (!mounted || revision != _magnetRevision) return;
      for (final mode in ChartMagnetMode.values) {
        if (mode.name != stored) continue;
        if (_magnetMode != mode) setState(() => _magnetMode = mode);
        break;
      }
    } catch (_) {
      // Leave magnet off if the setting cannot be loaded.
    }
  }

  void _selectMagnetMode(ChartMagnetMode next) {
    _magnetRevision++;
    if (_magnetMode != next) setState(() => _magnetMode = next);
    _magnetWrites = _magnetWrites.then((_) async {
      try {
        await _drawingFavoritesStorage.write(key: _magnetModeKey, value: next.name);
      } catch (_) {
        // A storage error must not disable the active drawing session.
      }
    });
  }

  Future<void> _showMagnetSettings() async {
    await showDialog<void>(context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('مغناطيس الأسعار', textDirection: TextDirection.rtl),
        children: [
          for (final option in const <(ChartMagnetMode, String)>[
            (ChartMagnetMode.off, 'إيقاف'),
            (ChartMagnetMode.weak, 'ضعيف'),
            (ChartMagnetMode.strong, 'قوي'),
          ]) SimpleDialogOption(
            key: Key('chart-magnet-${option.$1.name}'),
            onPressed: () {
              _selectMagnetMode(option.$1);
              Navigator.pop(dialogContext);
            },
            child: Semantics(
              key: Key('chart-magnet-selection-${option.$1.name}'),
              selected: _magnetMode == option.$1,
              child: Row(textDirection: TextDirection.rtl, children: [
                Expanded(child: Text(option.$2, textDirection: TextDirection.rtl)),
                if (_magnetMode == option.$1) const Icon(Icons.check, size: 18),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showDrawingTools() async {
    _momentum.stop();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (sheetContext) => DrawingToolsSheet(
        initialCategory: DrawingCategory.trend,
        favorites: _favoriteDrawingTools,
        showFavoriteShortcuts: _showFavoriteShortcuts,
        onShowFavoriteShortcutsChanged: (visible) {
          if (!mounted) return;
          setState(() => _showFavoriteShortcuts = visible);
          unawaited(_persistDrawingFavoriteVisibility());
        },
        onFavoritesChanged: (favorites) {
          if (!mounted) return;
          setState(() => _favoriteDrawingTools..clear()..addAll(favorites));
          unawaited(_persistDrawingFavorites());
        },
        onGeneralAction: (action) {
          Navigator.pop(sheetContext);
          _runGeneralDrawingAction(action);
        },
        onGeneralMore: (action) {
          Navigator.pop(sheetContext);
          // Only already-supported configuration flows are exposed. The
          // reference does not define additional menu items or delete scopes.
          if (action == DrawingGeneralAction.magnet) {
            _showMagnetSettings();
          } else {
            _runGeneralDrawingAction(action);
          }
        },
        onUnavailable: (tool) => showDialog<void>(
          context: sheetContext,
          builder: (dialogContext) => AlertDialog(
            title: Text(tool.label, textDirection: TextDirection.rtl),
            content: const Text(
              'هذه الأداة ظاهرة في المرجع، لكن محرك رسمها غير متوفر في TradeLab بعد. '
              'لن يتم وضع رسم وهمي على الشارت.',
              textDirection: TextDirection.rtl,
            ),
            actions: [TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('حسنًا'),
            )],
          ),
        ),
        onSelect: (tool) {
          Navigator.pop(sheetContext);
          _activateCatalogDrawingTool(tool);
        },
      ),
    );
  }

  void _activateCatalogDrawingTool(DrawingCatalogKind tool) {
    switch (tool) {
      case DrawingCatalogKind.fibonacciRetracement:
        _selectDrawingMode(tool: ChartDrawingTool.fibonacci);
      case DrawingCatalogKind.trendLine:
        _selectDrawingMode(tool: ChartDrawingTool.trendLine);
      case DrawingCatalogKind.infoLine:
        _selectDrawingMode(tool: ChartDrawingTool.infoLine);
      case DrawingCatalogKind.crossLine:
        _selectDrawingMode(tool: ChartDrawingTool.crossLine);
      case DrawingCatalogKind.fibonacciExtension:
        _selectDrawingMode(tool: ChartDrawingTool.fibonacciExtension);
      case DrawingCatalogKind.ellipse:
        _selectDrawingMode(tool: ChartDrawingTool.ellipse);
      case DrawingCatalogKind.fibonacciTimeZone:
        _selectDrawingMode(tool: ChartDrawingTool.fibonacciTimeZone);
      case DrawingCatalogKind.fibonacciTime:
        _selectDrawingMode(tool:ChartDrawingTool.trendFibTime);
      case DrawingCatalogKind.resistanceFan:
        _selectDrawingMode(tool:ChartDrawingTool.fibResistanceFan);
      case DrawingCatalogKind.resistanceArcs:
        _selectDrawingMode(tool:ChartDrawingTool.fibResistanceArcs);
      case DrawingCatalogKind.fibonacciCircles:
        _selectDrawingMode(tool:ChartDrawingTool.fibCircles);
      case DrawingCatalogKind.fibonacciChannel:
        _selectDrawingMode(tool: ChartDrawingTool.fibonacciChannel);
      case DrawingCatalogKind.flatTopBottom:
        _selectDrawingMode(tool: ChartDrawingTool.flatTopBottom);
      case DrawingCatalogKind.disjointChannel:
        _selectDrawingMode(tool: ChartDrawingTool.disjointChannel);
      case DrawingCatalogKind.pitchfork:
        _selectDrawingMode(tool: ChartDrawingTool.pitchfork);
      case DrawingCatalogKind.trendAngle:
        _selectDrawingMode(tool: ChartDrawingTool.trendAngle);
      case DrawingCatalogKind.modifiedSchiffPitchfork:
        _selectDrawingMode(tool: ChartDrawingTool.modifiedSchiffPitchfork);
      case DrawingCatalogKind.schiffPitchfork:
        _selectDrawingMode(tool:ChartDrawingTool.schiffPitchfork);
      case DrawingCatalogKind.ray:
        _selectDrawingMode(tool: ChartDrawingTool.ray);
      case DrawingCatalogKind.extendedLine:
        _selectDrawingMode(tool: ChartDrawingTool.extendedLine);
      case DrawingCatalogKind.horizontal:
        _selectDrawingMode(tool: ChartDrawingTool.horizontal);
      case DrawingCatalogKind.horizontalRay:
        _selectDrawingMode(tool: ChartDrawingTool.horizontalRay);
      case DrawingCatalogKind.verticalLine:
        _selectDrawingMode(tool: ChartDrawingTool.verticalLine);
      case DrawingCatalogKind.parallelChannel:
        _selectDrawingMode(tool: ChartDrawingTool.parallelChannel);
      case DrawingCatalogKind.shortPosition:
        _selectDrawingMode(short: true);
      case DrawingCatalogKind.longPosition:
        _selectDrawingMode(short: true, longPosition: true);
      case DrawingCatalogKind.priceRectangle:
        _selectDrawingMode(rectangle: true);
      case DrawingCatalogKind.magnet:
        _showMagnetSettings();
      default:
        // Unsupported reference entries are visible in the catalog only.
        break;
    }
  }

  void _drawingNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, textDirection: TextDirection.rtl),
      duration: const Duration(seconds: 2),
    ));
  }

  int get _drawingObjectCount => _levels.length + _patterns.length +
      _rectangles.length + _shortPositions.length;

  Future<void> _confirmDeleteDrawings() async {
    final count = _drawingObjectCount;
    if (count == 0) {
      _drawingNotice('لا توجد رسومات لحذفها');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف الرسومات', textDirection: TextDirection.rtl),
        content: Text('هل تريد حذف $count من الرسومات على هذا الشارت؟ '
            'يمكن التراجع عن الحذف من أدوات الرسم.',
            textDirection: TextDirection.rtl),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saveDrawingUndo();
      _restoreDrawings((<ChartHorizontalLevel>[], <ChartPattern>[],
          <ChartShortPosition>[], <ChartPriceRectangle>[]));
    });
    _drawingNotice('حُذفت الرسومات، ويمكن التراجع');
  }

  void _runGeneralDrawingAction(DrawingGeneralAction action) {
    switch (action) {
      case DrawingGeneralAction.ruler:
        setState(() {
          _drawing = true;
          _eraserMode = false;
          _rulerMode = true;
          _measureStart = null;
          _pendingAnchor = null;
        });
        _drawingNotice('المقياس: اختر نقطتين على شموع الشارت');
      case DrawingGeneralAction.eraser:
        setState(() {
          _eraserMode = true;
          _rulerMode = false;
          _drawing = true;
          _measureStart = null;
          _pendingAnchor = null;
        });
        _drawingNotice('الممحاة: المس رسمة لحذفها، ويمكن التراجع');
      case DrawingGeneralAction.continueDrawing:
        setState(() => _continueDrawing = !_continueDrawing);
        _drawingNotice(_continueDrawing
            ? 'استمر في الرسم: مفعّل' : 'استمر في الرسم: متوقف');
      case DrawingGeneralAction.hideDrawings:
        setState(() => _drawingsVisible = !_drawingsVisible);
        _drawingNotice(_drawingsVisible ? 'الرسومات ظاهرة' : 'الرسومات مخفية');
      case DrawingGeneralAction.lockDrawings:
        setState(() {
          _drawingsLocked = !_drawingsLocked;
          _eraserMode = false;
          _rulerMode = false;
          _measureStart = null;
        });
        _drawingNotice(_drawingsLocked
            ? 'تم قفل أدوات الرسم' : 'تم فتح قفل أدوات الرسم');
      case DrawingGeneralAction.magnet:
        _showMagnetSettings();
      case DrawingGeneralAction.deleteDrawings:
        unawaited(_confirmDeleteDrawings());
      case DrawingGeneralAction.zoomIn:
        _zoomBy(1.25);
      case DrawingGeneralAction.zoomOut:
        // The reference explicitly disables this catalog command.
        break;
    }
  }

  Widget _iconAction({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool active = false,
  }) => IconButton(
        tooltip: label,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 48),
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        icon: Container(width: 34, height: 34, alignment: Alignment.center,
          decoration: BoxDecoration(color: active ? TradeColors.blue.withValues(alpha: .10) : Colors.transparent,
            borderRadius: BorderRadius.circular(7)),
          child: Icon(icon, size: 21,
            color: active ? TradeColors.blue : Theme.of(context).colorScheme.onSurface)),
      );

  void _zoomBy(double factor) {
    _momentum.stop();
    final width = _momentumPlotWidth;
    final count = _displayCandles.length;
    final previous=_viewport;
    final anchor=_sharedCrosshairX??width/2;
    final next=previous.pinch(scale:factor,initialFocalX:anchor,
      currentFocalX:anchor,plotWidth:width,candleCount:count);
    if(next==previous)return;
    setState((){
      _remapInspection(previous,next,width,width,count);
      _viewport=next;
    });
  }

  _DrawingSnapshot _snapshotDrawings() => (
    List<ChartHorizontalLevel>.of(_levels), List<ChartPattern>.of(_patterns),
    List<ChartShortPosition>.of(_shortPositions),
    List<ChartPriceRectangle>.of(_rectangles));

  void _restoreDrawings(_DrawingSnapshot snapshot) {
    _levels..clear()..addAll(snapshot.$1);
    _patterns..clear()..addAll(snapshot.$2);
    _shortPositions..clear()..addAll(snapshot.$3);
    _rectangles..clear()..addAll(snapshot.$4);
    _selectedLine = null;
    _selectedPattern = null;
    _selectedShort = null;
    _selectedRectangle = null;
    _pendingAnchor = null;
    _secondChannelAnchor = null;
    _rectangleFirstCorner = null;
    _shortEntryAnchor = null;
    _shortStopPrice = null;
    _finishDrawingDrag();
  }

  void _saveDrawingUndo() {
    _lineUndo.add(_snapshotDrawings());
    if (_lineUndo.length > 30) _lineUndo.removeAt(0);
    _lineRedo.clear();
  }

  void _undoDrawing() {
    if (_drawingsLocked || _lineUndo.isEmpty) return;
    setState(() {
      _lineRedo.add(_snapshotDrawings());
      _restoreDrawings(_lineUndo.removeLast());
    });
  }

  void _redoDrawing() {
    if (_drawingsLocked || _lineRedo.isEmpty) return;
    setState(() {
      _lineUndo.add(_snapshotDrawings());
      _restoreDrawings(_lineRedo.removeLast());
    });
  }

  void _resetDrawingObjects() {
    _levels.clear();
    _patterns.clear();
    _shortPositions.clear();
    _rectangles.clear();
    _analysisLevels = [];
    _analysisPatterns = [];
    _analysisShortPositions = [];
    _analysisRectangles = [];
    _lineUndo.clear();
    _lineRedo.clear();
    _pendingAnchor = null;
    _secondChannelAnchor = null;
    _selectedLine = null;
    _selectedPattern = null;
    _selectedShort = null;
    _selectedRectangle = null;
    _placingShort = false;
    _shortEntryAnchor = null;
    _shortStopPrice = null;
    _placingRectangle = false;
    _rectangleFirstCorner = null;
  }

  Future<void> _showPriceAxisMenu() async {
    _momentum.stop();
    await showModalBottomSheet<void>(context: context, showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const TradeSectionTitle('مقياس السعر'),
          for (final mode in ChartScaleSettings.scaleModes)
            ListTile(
              key: Key('price-mode-$mode'),
              title: Text(mode),
              trailing: mode == _scaleSettings.scaleMode
                ? const Icon(Icons.check) : null,
              onTap: () {
                final updated = _scaleSettings.copyWith(scaleMode: mode);
                setState(() { _scaleSettings = updated; _manualPriceScale = null; });
                unawaited(_saveScaleSettings(updated));
                Navigator.pop(sheetContext);
              }),
          ListTile(
            key: const Key('price-mode-invert'),
            title: const Text('عكس المقياس'),
            trailing: _scaleSettings.inverted ? const Icon(Icons.check) : null,
            onTap: () {
              final updated = _scaleSettings.copyWith(inverted: !_scaleSettings.inverted);
              setState(() { _scaleSettings = updated; _manualPriceScale = null; });
              unawaited(_saveScaleSettings(updated));
              Navigator.pop(sheetContext);
            }),
          ListTile(
            key: const Key('price-scale-price-only'),
            title: const Text('تحجيم السعر فقط'),
            trailing: _scaleSettings.scalePriceOnly ? const Icon(Icons.check) : null,
            onTap: () {
              final updated =
                  _scaleSettings.copyWith(scalePriceOnly: !_scaleSettings.scalePriceOnly);
              setState(() { _scaleSettings = updated; _manualPriceScale = null; });
              unawaited(_saveScaleSettings(updated));
              Navigator.pop(sheetContext);
            }),
          ListTile(title: const Text('إعادة التحجيم التلقائي'),
            onTap: () {
              setState(() => _manualPriceScale = null);
              Navigator.pop(sheetContext);
            }),
        ]),
      )),
    );
  }

  bool get _sharedRuler => _visibleStudies.isNotEmpty && _displayCandles.isNotEmpty;

  int _marketReadoutDigits(ChartPriceScale scale) =>
      _symbolSettings.digitsForTickStep(ChartAxisTicks.decimals(
        ChartAxisTicks.interval(scale.minimum, scale.maximum)));

  ChartPriceScale _priceScale(List<TradeCandle> candles, double width, double height) {
    final h = math.max(1.0, height - (_sharedRuler ? 0 : ChartTimeRulerPainter.height));
    final manual = _manualPriceScale;
    if (manual != null && candles.isNotEmpty) return manual.withHeight(h);
    return _priceScaleMemo.valuesFor(candles, _viewport, width, h,
      topMarginPercent: _panelSettings.topMarginPercent,
      bottomMarginPercent: _panelSettings.bottomMarginPercent,
      smaValues: _scaleSettings.scalePriceOnly ? null :
          _overlayAppearance.visibleValues(ChartOverlayPlot.sma,_smaFor(candles)),
      emaValues: _scaleSettings.scalePriceOnly ? null :
          _overlayAppearance.visibleValues(ChartOverlayPlot.ema,_emaFor(candles)),
      overlays: _scaleSettings.scalePriceOnly ? const [] : [
        if (_supertrendFor(candles) case final value?) ...[
          if(_overlayAppearance.visible(ChartOverlayPlot.supertrendUp))value.up,
          if(_overlayAppearance.visible(ChartOverlayPlot.supertrendDown))value.down],
        if (_bollingerFor(candles) case final bands?) ...[
          if(_overlayAppearance.visible(ChartOverlayPlot.bollingerBasis))bands.basis,
          if(_overlayAppearance.visible(ChartOverlayPlot.bollingerUpper))bands.upper,
          if(_overlayAppearance.visible(ChartOverlayPlot.bollingerLower))bands.lower],
      ],
      logarithmic: _scaleSettings.scaleMode == 'لوغاريتمي',
      inverted: _scaleSettings.inverted,
      referenceMode: switch (_scaleSettings.scaleMode) {
        'النسبة المئوية' => ChartPriceReferenceMode.percent,
        'مؤشر 100' => ChartPriceReferenceMode.indexed100,
        _ => ChartPriceReferenceMode.price,
      });
  }

  int? _hitLine(double y, ChartPriceScale scale) {
    for (var index = _levels.length - 1; index >= 0; index--) {
      final level = _levels[index];
      if (!level.hidden && (scale.y(level.price) - y).abs() <= 18) return index;
    }
    return null;
  }

  int? get _selectedRenderedLine {
    final selected = _selectedLine;
    if (selected == null || selected >= _levels.length || _levels[selected].hidden) {
      return null;
    }
    return _levels.take(selected).where((level) => !level.hidden).length;
  }

  int? _hitPattern(Offset position, ChartPriceScale scale,
      double width, int visibleCount) {
    for (var i = _patterns.length - 1; i >= 0; i--) {
      final pattern = _patterns[i];
      if (!pattern.renderedAt(visibleCount)) continue;
      final x1 = _viewport.chartX(index: pattern.start.index,
          candleCount: visibleCount, plotWidth: width);
      final x2 = _viewport.chartX(index: pattern.end.index,
          candleCount: visibleCount, plotWidth: width);
      final y1 = scale.y(pattern.start.price);
      final y2 = scale.y(pattern.end.price);
      if (pattern.tool.fibonacciTool) {
        final offset = pattern.offsetAnchor;
        final from = pattern.tool == ChartDrawingTool.fibonacciExtension && offset != null
          ? _viewport.chartX(index: offset.index, candleCount: visibleCount, plotWidth: width)
          : math.min(x1, x2);
        final endX=pattern.tool==ChartDrawingTool.fibonacciExtension&&offset!=null
          ? from+(x2-x1).abs():math.max(x1,x2);
        final (left,right)=pattern.fibSettings.bounds(from,endX,width);
        if (position.dx >= left-15 && position.dx <= right+15 &&
            pattern.ratios.any((ratio) =>
              (scale.y(pattern.fibonacciPrice(ratio)) - position.dy).abs() < 17)) return i;
        if (pattern.tool == ChartDrawingTool.fibonacciExtension && offset != null) {
          final third = Offset(from, scale.y(offset.price));
          if (ChartLineGeometry.distanceToStroke(position,
            (start: Offset(x1, y1), end: Offset(x2, y2))) <= 17 ||
              ChartLineGeometry.distanceToStroke(position,
            (start: Offset(x2, y2), end: third)) <= 17) return i;
        }
      } else {
        final offset = pattern.offsetAnchor == null ? null : Offset(
          _viewport.chartX(index: pattern.offsetAnchor!.index,
              candleCount: visibleCount, plotWidth: width),
          scale.y(pattern.offsetAnchor!.price));
        final strokes = ChartLineGeometry.strokes(
          tool: pattern.tool,
          pitchforkSettings:pattern.pitchforkSettings,
          channelSettings:pattern.channelSettings,
          timeZoneSettings:pattern.timeZoneSettings,
          resistanceSettings:pattern.resistanceSettings,
          start: Offset(x1, y1),
          end: Offset(x2, y2),
          offset: offset,
          bounds: Rect.fromLTWH(0, 0, width, scale.height),
        );
        if (strokes.any(
            (stroke) => ChartLineGeometry.distanceToStroke(
                position, stroke) <= 17)) return i;
      }
    }
    return null;
  }

  ChartAnchorEndpoint? _hitSelectedHandle(Offset position,
      ChartPriceScale scale, double width, int visibleCount) {
    final index = _selectedPattern;
    if (index == null || index < 0 || index >= _patterns.length) return null;
    final pattern = _patterns[index];
    if (!pattern.renderedAt(visibleCount)) return null;
    final start = Offset(
      _viewport.chartX(index: pattern.start.index,
          candleCount: visibleCount, plotWidth: width),
      scale.y(pattern.start.price),
    );
    final end = Offset(
      _viewport.chartX(index: pattern.end.index,
          candleCount: visibleCount, plotWidth: width),
      scale.y(pattern.end.price),
    );
    final channelOffset = pattern.offsetAnchor;
    if (channelOffset != null) {
      final offsetHandle = Offset(
        _viewport.chartX(index: channelOffset.index,
            candleCount: visibleCount, plotWidth: width),
        scale.y(channelOffset.price),
      );
      if ((position - offsetHandle).distance <= 22) {
        return ChartAnchorEndpoint.offset;
      }
    }
    // Make the displayed selection handles accessible to a finger.
    if ((position - start).distance <= 22) return ChartAnchorEndpoint.start;
    if (pattern.tool.oneAnchor) return null;
    if ((position - end).distance <= 22) return ChartAnchorEndpoint.end;
    return null;
  }

  /// Price/viewport geometry is shared with the painter; only the small
  /// hit-target tolerance is expressed in logical screen units.
  (int, ShortPositionHandle)? _hitShortPosition(Offset point,
      ChartPriceScale scale, double plotWidth, int count) {
    for (var i = _shortPositions.length - 1; i >= 0; i--) {
      final item = _shortPositions[i];
      if (!item.renderedAt(count)) continue;
      final left = _viewport.chartX(index: item.startIndex,
          candleCount: count, plotWidth: plotWidth);
      final right = _viewport.chartX(index: item.endIndex,
          candleCount: count, plotWidth: plotWidth);
      final top = scale.y(item.stop);
      final entry = scale.y(item.entry);
      final bottom = scale.y(item.target);
      final targets = <(ShortPositionHandle, Offset)>[
        (ShortPositionHandle.stop, Offset(left, top)),
        (ShortPositionHandle.target, Offset(left, bottom)),
        (ShortPositionHandle.entry, Offset(left, entry)),
        (ShortPositionHandle.end, Offset(right, entry)),
      ];
      for (final target in targets) {
        if ((point - target.$2).distance <= 22) return (i, target.$1);
      }
      if (point.dx >= left - 12 && point.dx <= right + 12 &&
          point.dy >= math.min(top, bottom) && point.dy <= math.max(top, bottom)) {
        return (i, ShortPositionHandle.body);
      }
    }
    return null;
  }

  void _placeShortAt(ChartAnchor anchor) {
    if (_shortEntryAnchor == null) {
      if (!anchor.price.isFinite || anchor.price <= 0) return;
      _shortEntryAnchor = anchor;
      _shortStopPrice = null;
    } else if (_shortStopPrice == null) {
      if (anchor.price <= 0 || (_placingLongPosition
          ? anchor.price >= _shortEntryAnchor!.price
          : anchor.price <= _shortEntryAnchor!.price)) return;
      _shortStopPrice = anchor.price;
    } else {
      if (anchor.price <= 0 || (_placingLongPosition
          ? anchor.price <= _shortEntryAnchor!.price
          : anchor.price >= _shortEntryAnchor!.price)) return;
      _saveDrawingUndo();
      _shortPositions.add(ChartShortPosition(
        startIndex: math.min(_shortEntryAnchor!.index, anchor.index),
        endIndex: math.max(_shortEntryAnchor!.index, anchor.index),
        entry: _shortEntryAnchor!.price,
        stop: _shortStopPrice!,
        target: anchor.price, isLong: _placingLongPosition,
      ));
      _selectedShort = _shortPositions.length - 1;
      _placingShort = false;
      _shortEntryAnchor = null;
      _shortStopPrice = null;
    }
  }

  void _placeRectangleAt(ChartAnchor anchor) {
    final first = _rectangleFirstCorner;
    if (first == null) {
      _rectangleFirstCorner = anchor;
      return;
    }
    if (first.index == anchor.index || first.price == anchor.price) return;
    _saveDrawingUndo();
    _rectangles.add(ChartPriceRectangle(
      startIndex: math.min(first.index, anchor.index),
      endIndex: math.max(first.index, anchor.index),
      upper: math.max(first.price, anchor.price),
      lower: math.min(first.price, anchor.price),
    ));
    _selectedRectangle = _rectangles.length - 1;
    _placingRectangle = false;
    _rectangleFirstCorner = null;
  }

  void _updateRectangleDrag(Offset current, ChartPriceScale scale,
      double plotWidth, int count) {
    final index = _selectedRectangle;
    final original = _rectangleAtDragStart;
    if (!_draggingRectangle || index == null || original == null ||
        index >= _rectangles.length) return;
    if (!current.isFinite) return;
    if (current == Offset(_gestureFocalX, _gestureFocalY)) {
      _rectangles[index] = original;
      return;
    }
    ChartPriceRectangle? next;
    final handle = _rectangleDragHandle;
    if (handle != null) {
      final area = PriceRectangleGeometry.rect(
        original, _viewport, scale, count, plotWidth);
      final center = PriceRectangleGeometry.handles(area)[handle]!;
      final target = ChartDrawingDrag.translatedHandle(center,
        Offset(_gestureFocalX, _gestureFocalY), current);
      if (target == null) return;
      final bar = _viewport.indexAt(
        x: target.dx.clamp(0.0, plotWidth).toDouble(),
        plotWidth: plotWidth, candleCount: count);
      final price = scale.price(target.dy.clamp(0.0, scale.height).toDouble());
      if (bar == null) return;
      next = original.withHandle(handle, bar, _magneticPrice(bar, price, scale),
        inverted: scale.inverted);
    } else {
      final proposedBars = ((current.dx - _gestureFocalX) /
          _viewport.barWidth).round();
      final deltaBars = proposedBars.clamp(-original.startIndex,
          math.max(0, count - 1 - original.endIndex)).toInt();
      final dy = current.dy.clamp(0.0, scale.height).toDouble() -
          _gestureFocalY.clamp(0.0, scale.height).toDouble();
      final upper = scale.translatedPrice(original.upper, dy);
      final lower = scale.translatedPrice(original.lower, dy);
      if (upper != null && lower != null) {
        next = original.edited(startIndex: original.startIndex + deltaBars,
          endIndex: original.endIndex + deltaBars, upper: upper, lower: lower);
      }
    }
    if (next != null) _rectangles[index] = next;
  }

  void _updateShortDrag(Offset current, ChartPriceScale scale,
      double width, int count) {
    final index = _selectedShort;
    final handle = _draggingShortHandle;
    final original = _shortAtDragStart;
    if (index == null || handle == null || original == null ||
        index >= _shortPositions.length) return;
    if (!current.isFinite) return;
    if (current == Offset(_gestureFocalX, _gestureFocalY)) {
      _shortPositions[index] = original;
      return;
    }
    final anchorIndex = handle == ShortPositionHandle.end
        ? original.endIndex : original.startIndex;
    final anchorPrice = switch (handle) {
      ShortPositionHandle.stop => original.stop,
      ShortPositionHandle.target => original.target,
      _ => original.entry,
    };
    final anchorPoint = Offset(_viewport.chartX(index: anchorIndex,
      candleCount: count, plotWidth: width), scale.y(anchorPrice));
    final target = ChartDrawingDrag.translatedHandle(anchorPoint,
      Offset(_gestureFocalX, _gestureFocalY), current);
    if (target == null) return;
    final price = handle == ShortPositionHandle.body
        ? scale.price(current.dy.clamp(0, scale.height).toDouble())
        : ChartDrawingDrag.translatedPrice(anchorPrice, _gestureFocalY,
            current.dy, scale);
    if (price == null) return;
    final bar = _viewport.indexAt(x: target.dx.clamp(0, width).toDouble(),
        plotWidth: width, candleCount: count);
    ChartShortPosition? updated;
    switch (handle) {
      case ShortPositionHandle.stop:
        updated = original.edited(stop: price);
        break;
      case ShortPositionHandle.entry:
        updated = original.edited(entry: price);
        break;
      case ShortPositionHandle.target:
        updated = original.edited(target: price);
        break;
      case ShortPositionHandle.start:
        if (bar != null) updated = original.edited(startIndex: bar);
        break;
      case ShortPositionHandle.end:
        if (bar != null) updated = original.edited(endIndex: bar);
        break;
      case ShortPositionHandle.body:
        final dy = current.dy.clamp(0.0, scale.height).toDouble() -
            _gestureFocalY.clamp(0.0, scale.height).toDouble();
        final proposed = ((current.dx - _gestureFocalX) /
            _viewport.barWidth).round();
        final bars = proposed.clamp(-original.startIndex,
            math.max(0, count - 1 - original.endIndex)).toInt();
        final entry = scale.translatedPrice(original.entry, dy);
        final stop = scale.translatedPrice(original.stop, dy);
        final target = scale.translatedPrice(original.target, dy);
        if (entry != null && stop != null && target != null) {
          updated = original.edited(startIndex: original.startIndex + bars,
            endIndex: original.endIndex + bars, entry: entry, stop: stop, target: target);
        }
        break;
    }
    if (updated != null) _shortPositions[index] = updated;
  }

  void _selectDrawingMode({ChartDrawingTool? tool, bool short = false,
      bool rectangle = false, bool longPosition = false}) {
    setState(() {
      _drawing = true;
      _eraserMode = false;
      _rulerMode = false;
      _measureStart = null;
      _placingShort = short;
      _placingLongPosition = short && longPosition;
      _placingRectangle = rectangle;
      if (tool != null) _drawingTool = tool;
      _shortEntryAnchor = null;
      _shortStopPrice = null;
      _rectangleFirstCorner = null;
      _pendingAnchor = null;
      _secondChannelAnchor = null;
      _selectedShort = null;
      _selectedRectangle = null;
      _selectedLine = null;
      _selectedPattern = null;
    });
  }

  Widget _buildDrawingRail(double height) {
    final colors = Theme.of(context).colorScheme;
    final magnetActive = _magnetMode != ChartMagnetMode.off;
    Widget item({required Key key, required String title, required String short,
        required Widget glyph, required VoidCallback onPressed, bool active = false}) {
      return Tooltip(
        message: title,
        // The button's semantic name already contains the full description.
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          label: title,
          selected: active,
          excludeSemantics: true,
          onTap: onPressed,
          child: InkWell(
            key: key,
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 46, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 29,
                    height: 29,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: active
                          ? colors.primary : colors.outlineVariant),
                      color: active ? colors.primary.withValues(alpha: .10) : null,
                    ),
                    child: glyph,
                  ),
                  const SizedBox(height: 2),
                  Text(short, textDirection: TextDirection.rtl, textAlign: TextAlign.center,
                    maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 9, height: 1.05,
                      color: active ? colors.primary : colors.onSurface)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    String shortLabel(DrawingCatalogKind tool) => switch (tool) {
      DrawingCatalogKind.priceRectangle => 'مستطيل',
      DrawingCatalogKind.fibonacciRetracement => 'فيبوناتشي',
      DrawingCatalogKind.shortPosition => 'بيع',
      DrawingCatalogKind.longPosition => 'شراء',
      DrawingCatalogKind.fixedVolumeProfile => 'الحجم',
      _ => tool.label,
    };

    final measuredHeight = height - math.min(56.0, height * .11) - (_sharedRuler ? 8 : 32);
    // Keep an escape hatch even when the keyboard or landscape compresses the plot.
    if (measuredHeight < 48) return const SizedBox.shrink();
    return Positioned(
      left: 0, top: math.min(56.0, height * .11),
      bottom: _sharedRuler ? 8 : 32, width: _drawingRailWidth,
      child: Material(
        key: const Key('chart-drawing-rail'),
        color: colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(11)),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Column(children: [
          Expanded(child: SingleChildScrollView(
            child: Column(children: [
              const SizedBox(height: 3),
              item(key: const Key('drawing-rail-cursor'), title: 'تحريك الشارت',
                short: 'المؤشر', active: !_drawing,
                onPressed: () => setState(() {
                  _drawing = false;
                  _eraserMode = false;
                  _rulerMode = false;
                  _measureStart = null;
                  _placingShort = false;
                  _placingRectangle = false;
                  _pendingAnchor = null;
                  _secondChannelAnchor = null;
                  _rectangleFirstCorner = null;
                }),
                glyph: Icon(Icons.my_location, size: 17,
                  color: !_drawing ? colors.primary : colors.onSurface)),
              if (_showFavoriteShortcuts)
                for (final tool in DrawingFavoriteGroups.fromSelection(
                        _favoriteDrawingTools).values.expand((items) => items))
                  if (tool.implemented && tool != DrawingCatalogKind.magnet)
                    item(key: Key('drawing-rail-favorite-${tool.name}'),
                      title: tool.label, short: shortLabel(tool),
                      onPressed: () => _activateCatalogDrawingTool(tool),
                      glyph: SizedBox(width: 19, height: 19,
                        child: CustomPaint(painter: DrawingToolGlyphPainter(tool,
                          ink: colors.onSurface, anchorFill: colors.surface)))),
              item(key: const Key('drawing-rail-open-catalog'), title: 'أدوات الرسم',
                short: 'الأدوات', onPressed: _showDrawingTools,
                glyph: Icon(Icons.keyboard_arrow_down, size: 19, color: colors.onSurface)),
            ]),
          )),
          if (measuredHeight >= 110)
            item(key: const Key('drawing-rail-magnet'), title: 'مغناطيس الأسعار',
              short: 'مغناطيس', active: magnetActive, onPressed: _showMagnetSettings,
              glyph: SizedBox(width: 19, height: 19,
                child: CustomPaint(painter: DrawingToolGlyphPainter(
                  DrawingCatalogKind.magnet,
                  ink: colors.onSurface, anchorFill: colors.surface)))),
        ]),
      ),
    );
  }

  void _deleteSelectedShort() {
    final index = _selectedShort;
    if (index == null || index >= _shortPositions.length) return;
    setState(() {
      _saveDrawingUndo();
      _shortPositions.removeAt(index);
      _selectedShort = null;
    });
  }

  void _deleteSelectedRectangle() {
    final index = _selectedRectangle;
    if (index == null || index >= _rectangles.length) return;
    setState(() {
      _saveDrawingUndo();
      _rectangles.removeAt(index);
      _selectedRectangle = null;
    });
  }

  void _styleSelectedRectangle({double? strokeWidth, int? borderColor,
      int? fillColor}) {
    final index = _selectedRectangle;
    if (index == null || index >= _rectangles.length) return;
    final updated = _rectangles[index].edited(strokeWidth: strokeWidth,
      borderColorValue: borderColor, fillColorValue: fillColor);
    if (updated == null) return;
    setState(() {
      _saveDrawingUndo();
      _rectangles[index] = updated;
    });
  }

  Future<void> _rectangleProperties() async {
    if (_selectedRectangle == null) return;
    await showModalBottomSheet<void>(context: context, showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const TradeSectionTitle('خصائص المستطيل السعري'),
          const SizedBox(height: 12),
          const Align(alignment: AlignmentDirectional.centerStart,
            child: Text('سمك الحدود', textDirection: TextDirection.rtl)),
          Wrap(spacing: 10, children: [
            for (final px in const [1.0, 2.0, 3.0])
              OutlinedButton(onPressed: () {
                _styleSelectedRectangle(strokeWidth: px);
                Navigator.pop(sheetContext);
              }, child: Text('${px.toInt()}px', textDirection: TextDirection.ltr)),
          ]),
          const SizedBox(height: 8),
          const Align(alignment: AlignmentDirectional.centerStart,
            child: Text('لون الحدود', textDirection: TextDirection.rtl)),
          Wrap(spacing: 10, children: [
            for (final color in const [0xFFD5A63C, 0xFFFFA41D,
              0xFF2962FF, 0xFFE95454, 0xFF212121])
              IconButton(
                tooltip: 'تغيير لون الحدود',
                onPressed: () {
                  _styleSelectedRectangle(borderColor: color);
                  Navigator.pop(sheetContext);
                },
                icon: Icon(Icons.circle_outlined, color: Color(color), size: 27)),
          ]),
          const SizedBox(height: 8),
          const Align(alignment: AlignmentDirectional.centerStart,
            child: Text('لون التعبئة', textDirection: TextDirection.rtl)),
          Wrap(spacing: 10, children: [
            for (final color in const [0xFF5BAD6F, 0xFF4A9DE8,
              0xFFF2AB61, 0xFFE78BA1])
              IconButton(
                tooltip: 'تغيير لون التعبئة',
                onPressed: () {
                  _styleSelectedRectangle(fillColor: color);
                  Navigator.pop(sheetContext);
                },
                icon: Icon(Icons.circle, color: Color(color), size: 27)),
          ]),
        ]),
      )));
  }

  Widget _rectangleToolbarItem(Widget visual, String tooltip,
      VoidCallback callback, {double width = 38}) => SizedBox(
    width: width, height: 43,
    child: IconButton(
      key: ValueKey('rect-toolbar-$tooltip'), tooltip: tooltip,
      onPressed: callback, padding: EdgeInsets.zero,
      icon: visual,
    ),
  );

  Widget _rectangleUnderlinedIcon(IconData data, Color stripe) =>
      Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(data, size: 23, color: Theme.of(context).colorScheme.onSurface),
        Container(width: 20, height: 3, margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(color: stripe,
            borderRadius: BorderRadius.circular(2))),
      ]);

  Widget _buildRectangleFloatingToolbar(double width) {
    final selected = _selectedRectangle;
    final stroke = selected != null && selected < _rectangles.length
        ? _rectangles[selected].strokeWidth : 1.0;
    return Positioned(top: 12, left: 0,
      child: Container(
        constraints: BoxConstraints(maxWidth: width),
        height: 48,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Theme.of(context).dividerColor),
          boxShadow: const [BoxShadow(color: Colors.black12,
            blurRadius: 5, offset: Offset(0, 2))],
        ),
        child: SingleChildScrollView(scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _rectangleToolbarItem(const Icon(Icons.more_horiz, size: 24),
                'خصائص المستطيل', _rectangleProperties),
            _rectangleToolbarItem(const Icon(Icons.delete_outline, size: 25),
                'حذف المستطيل', _deleteSelectedRectangle),
            _rectangleToolbarItem(const _RectangleToolbarAngle(),
                'ضبط زوايا المستطيل', _rectangleProperties),
            _rectangleToolbarItem(const Icon(Icons.remove, size: 26),
                'تغيير لون الحدود', _rectangleProperties),
            _rectangleToolbarItem(Text('${stroke.toStringAsFixed(0)}px',
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 14)),
                'سمك الخط', _rectangleProperties, width: 40),
            _rectangleToolbarItem(_rectangleUnderlinedIcon(
                Icons.text_fields, TradeColors.shortLabelRed),
                'خصائص النص', _rectangleProperties),
            _rectangleToolbarItem(_rectangleUnderlinedIcon(
                Icons.format_color_fill_outlined,
                TradeColors.rectangleAccentGreen),
                'لون التعبئة', _rectangleProperties),
            _rectangleToolbarItem(_rectangleUnderlinedIcon(
                Icons.edit_outlined, TradeColors.rectangleAccentOrange),
                'لون القلم', _rectangleProperties),
            _rectangleToolbarItem(const Icon(Icons.grid_view_outlined, size: 24),
                'إضافة مستطيل', () => _selectDrawingMode(rectangle: true)),
          ])),
      ));
  }

  Future<void> _shortProperties() async {
    final index = _selectedShort;
    if (index == null || index >= _shortPositions.length) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TradeSectionTitle(_shortPositions[index].isLong ? 'خصائص مركز الشراء' : 'خصائص مركز البيع'),
          const SizedBox(height: 8),
          Text('الدخول: ${_shortPositions[index].entry.toStringAsFixed(5)}',
            textDirection: TextDirection.ltr),
          Text('وقف الخسارة: ${_shortPositions[index].stop.toStringAsFixed(5)}',
            textDirection: TextDirection.ltr),
          Text('الهدف: ${_shortPositions[index].target.toStringAsFixed(5)}',
            textDirection: TextDirection.ltr),
          Text('العائد / المخاطرة: ${_shortPositions[index].rewardRisk.toStringAsFixed(2)}',
            textDirection: TextDirection.ltr),
          const SizedBox(height: 8),
          const Text('هذه أداة رسم تحليلية، وليست أمر تداول أو نتيجة صفقة منفّذة.',
            textAlign: TextAlign.center),
          TextButton.icon(onPressed: () {
            setState(() => _showShortLabels = !_showShortLabels);
            Navigator.pop(sheetContext);
          }, icon: const Icon(Icons.text_fields),
            label: Text(_showShortLabels ? 'إخفاء التسميات' : 'إظهار التسميات')),
        ]),
      )),
    );
  }

  Widget _buildShortFloatingToolbar(double width) => Positioned(
    top: 12,
    left: math.max(4, (width - 296) / 2),
    child: Container(
      height: 48,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Theme.of(context).dividerColor),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 9,
          offset: Offset(0, 3))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _shortToolbarButton(Icons.more_horiz, 'خصائص المركز', _shortProperties),
        _shortToolbarButton(Icons.delete_outline, 'حذف المركز المحدد', _deleteSelectedShort),
        _shortToolbarButton(Icons.format_color_fill_outlined,
            'تفاصيل وقف الخسارة', _shortProperties,
            color: TradeColors.shortLabelRed),
        _shortToolbarButton(Icons.format_color_fill_outlined,
            'تفاصيل الهدف', _shortProperties,
            color: TradeColors.shortLabelBlue),
        _shortToolbarButton(Icons.text_fields,
            _showShortLabels ? 'إخفاء التسميات' : 'إظهار التسميات',
            () => setState(() => _showShortLabels = !_showShortLabels)),
        _shortToolbarButton(Icons.add_box_outlined, 'إضافة مركز مماثل',
            () => _selectDrawingMode(short: true,
              longPosition: _selectedShort != null && _shortPositions[_selectedShort!].isLong)),
        _shortToolbarButton(Icons.more_vert, 'المزيد', _shortProperties),
      ]),
    ),
  );

  Widget _shortToolbarButton(IconData icon, String tooltip,
      VoidCallback onPressed, {Color? color}) => SizedBox(
    width: 40, height: 44,
    child: IconButton(
      key: ValueKey('short-toolbar-$tooltip'),
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 22, color: color),
    ),
  );

  ChartAnchor? _anchorAt(Offset point, ChartPriceScale scale,
      double plotWidth, int count) {
    if (!point.isFinite) return null;
    final index = _viewport.indexAt(
        x: point.dx, plotWidth: plotWidth, candleCount: count);
    if (index == null) return null;
    final rawPrice = scale.price(point.dy.clamp(0.0, scale.height).toDouble());
    if (!rawPrice.isFinite) return null;
    return ChartAnchor(index, _magneticPrice(index, rawPrice, scale));
  }

  double _magneticPrice(int index, double price, ChartPriceScale scale) {
    final visible = _displayCandles;
    if (_magnetMode == ChartMagnetMode.off || index < 0 || index >= visible.length) {
      return price;
    }
    final bar = visible[index];
    return snapDrawingPriceByProjection(
      requestedPrice: price,
      ohlc: [bar.open, bar.high, bar.low, bar.close],
      mode: _magnetMode,
      projectY: scale.y,
      weakPixelTolerance: 12,
    );
  }

  Future<void> _editSelectedDrawing() async {
    if(_drawingsLocked)return;
    final selected = _selectedPattern;
    if (selected != null && selected < _patterns.length) {
      final pattern = _patterns[selected];
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled:true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, updateSheet) => SafeArea(
            child: SingleChildScrollView(child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const TradeSectionTitle('خصائص الرسم'),
                ListTile(key:const Key('drawing-hide-selected'),
                  leading:const Icon(Icons.visibility_off_outlined),
                  title:const Text('إخفاء هذا الرسم'),onTap:(){
                    if(_drawingsLocked||selected>=_patterns.length)return;
                    setState((){_saveDrawingUndo();
                      _patterns[selected]=_patterns[selected].styled(hidden:true);
                      _selectedPattern=null;
                    });
                    Navigator.pop(sheetContext);
                  }),
                const SizedBox(height: 12),
                Wrap(spacing: 10, children: [
                  for (final color in const <int>[
                    0xFF3467E9, 0xFF26A69A, 0xFFE34A4A, 0xFFE8A426,
                  ])
                    IconButton(
                      tooltip: 'تغيير لون الرسم',
                      onPressed: () {
                        setState(() {
                          _saveDrawingUndo();
                          _patterns[selected] = _patterns[selected].styled(
                              colorValue: color);
                        });
                        updateSheet(() {});
                      },
                      icon: Icon(Icons.circle, color: Color(color), size: 30),
                    ),
                ]),
                ListTile(
                  title: const Text('سماكة الخط'),
                  subtitle: Slider(
                    min: 1, max: 4, divisions: 6,
                    value: _patterns[selected].strokeWidth.clamp(1.0, 4.0).toDouble(),
                    onChangeStart: (_) => _saveDrawingUndo(),
                    onChanged: (value) {
                      setState(() => _patterns[selected] =
                          _patterns[selected].styled(strokeWidth: value));
                      updateSheet(() {});
                    },
                  ),
                ),
                Wrap(spacing:6,children:[
                  for(final style in ChartStrokeStyle.values)
                    ChoiceChip(key:Key('drawing-stroke-style-${style.name}'),
                      label:Text(switch(style){ChartStrokeStyle.solid=>'متصل',
                        ChartStrokeStyle.dashed=>'متقطع',ChartStrokeStyle.dotted=>'منقّط'}),
                      selected:_patterns[selected].strokeStyle==style,
                      onSelected:(value){
                        if(!value||_patterns[selected].strokeStyle==style)return;
                        setState((){_saveDrawingUndo();_patterns[selected]=_patterns[selected].styled(strokeStyle:style);});
                        updateSheet((){});
                      }),
                ]),
                ListTile(
                  title:Text('عتامة الخط: ${(_patterns[selected].strokeOpacity*100).round()}%'),
                  subtitle:Slider(key:const Key('drawing-stroke-opacity'),
                    min:0,max:1,divisions:100,value:_patterns[selected].strokeOpacity,
                    onChangeStart:(_)=>_saveDrawingUndo(),onChanged:(value){
                      setState(()=>_patterns[selected]=_patterns[selected].styled(strokeOpacity:value));
                      updateSheet((){});
                    }),
                ),
                ListTile(key:const Key('drawing-edit-coordinates'),
                  leading:const Icon(Icons.pin_drop_outlined),title:const Text('إحداثيات الرسم'),
                  onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision,count=_displayCandles.length;
                    final changed=await showDialog<ChartPattern>(context:sheetContext,
                      builder:(_)=>ChartDrawingCoordinates(pattern:before,revealedCount:count));
                    if(!mounted||!sheetContext.mounted||changed==null||revision!=_loadRevision||
                      count!=_displayCandles.length||selected>=_patterns.length||
                      !identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=changed;});
                    updateSheet((){});
                  }),
                if(pattern.tool.fibonacciTool)ListTile(
                  key:const Key('drawing-edit-fib-levels'),leading:const Icon(Icons.tune),
                  title:const Text('مستويات فيبوناتشي'),
                  onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision;
                    final settings=await showDialog<ChartFibSettings>(context:sheetContext,
                      builder:(_)=>ChartFibSettingsDialog(pattern:before));
                    if(!mounted||!sheetContext.mounted||settings==null||revision!=_loadRevision||
                      selected>=_patterns.length||!identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=before.styled(fibSettings:settings);});
                    updateSheet((){});
                  }),
                if(pattern.tool.pitchforkTool)Padding(
                  padding:const EdgeInsets.symmetric(horizontal:16),
                  child:DropdownButton<ChartDrawingTool>(
                    key:const Key('drawing-pitchfork-variant'),
                    isExpanded:true,value:_patterns[selected].tool,
                    items:const [
                      DropdownMenuItem(value:ChartDrawingTool.pitchfork,child:Text('Pitchfork')),
                      DropdownMenuItem(value:ChartDrawingTool.schiffPitchfork,child:Text('Schiff Pitchfork')),
                      DropdownMenuItem(value:ChartDrawingTool.modifiedSchiffPitchfork,child:Text('Modified Schiff Pitchfork')),
                    ],
                    onChanged:(next){
                      if(next==null||next==_patterns[selected].tool)return;
                      final changed=_patterns[selected].withPitchforkTool(next);
                      if(changed==null)return;
                      setState((){_saveDrawingUndo();_patterns[selected]=changed;});
                      updateSheet((){});
                    },
                  )),
                if(pattern.tool.pitchforkTool)ListTile(
                  key:const Key('drawing-edit-pitchfork-levels'),leading:const Icon(Icons.tune),
                  title:const Text('مستويات الشوكة والامتداد'),onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision;
                    final settings=await showDialog<ChartPitchforkSettings>(context:sheetContext,
                      builder:(_)=>ChartPitchforkSettingsDialog(initial:before.pitchforkSettings));
                    if(!mounted||!sheetContext.mounted||settings==null||revision!=_loadRevision||
                      selected>=_patterns.length||!identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=before.styled(pitchforkSettings:settings);});
                    updateSheet((){});
                  }),
                if(pattern.tool.configurableChannel)ListTile(
                  key:const Key('drawing-edit-channel-levels'),leading:const Icon(Icons.tune),
                  title:const Text('مستويات القناة والامتداد'),onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision;
                    final settings=await showDialog<ChartChannelSettings>(context:sheetContext,
                      builder:(_)=>ChartChannelSettingsDialog(pattern:before));
                    if(!mounted||!sheetContext.mounted||settings==null||revision!=_loadRevision||
                      selected>=_patterns.length||!identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=before.styled(channelSettings:settings);});
                    updateSheet((){});
                  }),
                if(pattern.tool.timeProjectionTool)ListTile(
                  key:const Key('drawing-edit-timezone-levels'),leading:const Icon(Icons.tune),
                  title:const Text('المستويات الزمنية'),onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision;
                    final settings=await showDialog<ChartTimeZoneSettings>(context:sheetContext,
                      builder:(_)=>ChartTimeZoneSettingsDialog(initial:before.timeZoneSettings,tool:before.tool));
                    if(!mounted||!sheetContext.mounted||settings==null||revision!=_loadRevision||
                      selected>=_patterns.length||!identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=before.styled(timeZoneSettings:settings);});
                    updateSheet((){});
                  }),
                if(pattern.tool.resistanceTool)ListTile(
                  key:const Key('drawing-edit-resistance-levels'),leading:const Icon(Icons.tune),
                  title:const Text('مستويات مقاومة فيبوناتشي'),onTap:()async{
                    final before=_patterns[selected],revision=_loadRevision;
                    final settings=await showDialog<ChartResistanceSettings>(context:sheetContext,
                      builder:(_)=>ChartResistanceSettingsDialog(pattern:before));
                    if(!mounted||!sheetContext.mounted||settings==null||revision!=_loadRevision||
                      selected>=_patterns.length||!identical(before,_patterns[selected]))return;
                    setState((){_saveDrawingUndo();_patterns[selected]=before.styled(resistanceSettings:settings);});
                    updateSheet((){});
                  }),
                if (pattern.tool.hasRatioLabels || pattern.tool.hasMeasurementLabels)
                  SwitchListTile(
                    title: const Text('إظهار تسميات الرسم'),
                    value: _patterns[selected].showLabels,
                    onChanged: (value) {
                      setState(() {
                        _saveDrawingUndo();
                        _patterns[selected] =
                            _patterns[selected].styled(showLabels: value);
                      });
                      updateSheet(() {});
                    },
                  ),
              ]),
            )),
          ),
        ),
      );
      return;
    }
    final index = _selectedLine;
    if (index == null || index >= _levels.length) return;
    final field = TextEditingController(text: _levels[index].price.toString());
    try {
      await showModalBottomSheet<void>(
        context: context, showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const TradeSectionTitle('سعر الخط الأفقي'),
              TextField(controller: field,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(labelText: 'السعر')),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () {
                  final value = double.tryParse(field.text);
                  if (value == null || !value.isFinite || value <= 0) return;
                  setState(() {
                    _saveDrawingUndo();
                    _levels[index] = (price: value, hidden: _levels[index].hidden);
                  });
                  Navigator.pop(sheetContext);
                },
                child: const Text('حفظ'),
              ),
            ]),
          ),
        ),
      );
    } finally {
      field.dispose();
    }
  }

  Widget _referenceChartHeader(List<TradeCandle> candles) {
    final hasVerifiedPrices = candles.isNotEmpty;
    final fetchingRangeTicks = _mode == ChartMode.range &&
        _loading && _liveRequested && !hasVerifiedPrices;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final source = _selectedSymbol.source == TradeSource.ctrader ? 'cTrader' : 'Binance';
    final quoteCurrency = _selectedSymbol.source == TradeSource.binance ? 'USDT' : 'USD';
    final verified = hasVerifiedPrices && !_ctraderTimeCandlesStale &&
      _refreshState.message == null && _loadError == null;
    final statusColor = fetchingRangeTicks ? TradeColors.blue : verified
      ? (isDark ? const Color(0xFF5ED6B7) : const Color(0xFF047660)) : TradeColors.negative;
    final active = _visibleStudies.length + (_showIndicators ? 1 : 0) +
      (_showEma ? 1 : 0) + (_showSupertrend ? 1 : 0) + (_showBollinger ? 1 : 0) + (_volumeVisible ? 1 : 0);
    Widget quickAction({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback action,
      required bool selected,
    }) => Semantics(
      selected: selected,
      child: SizedBox(
        width: 44,
        height: 48,
        child: IconButton(
          key: key,
          tooltip: label,
          onPressed: action,
          style: IconButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: selected ? scheme.primary : scheme.onSurface,
            backgroundColor: selected ? scheme.primary.withValues(alpha: .08) : null,
            side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          ),
          icon: Icon(icon, size: 21),
        ),
      ),
    );
    Widget indicatorAction(bool compact) => OutlinedButton.icon(
      key: const Key('chart-header-indicator-action'),
            onPressed: _showIndicatorCatalog,
            style: OutlinedButton.styleFrom(
              foregroundColor: active > 0 ? TradeColors.blue : scheme.onSurface,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(42, 26), padding: const EdgeInsets.symmetric(horizontal: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
            icon: const Icon(Icons.functions, size: 15),
            label: Text('المؤشرات ($active)', maxLines: compact ? 1 : null,
        overflow: compact ? TextOverflow.ellipsis : null,
        style: const TextStyle(fontSize: 11)),
    );
    Widget info(bool compact) => Column(children: [
        Expanded(child: Row(textDirection: TextDirection.ltr, children: [
          Container(
            key: const Key('chart-feed-status-badge'),
            height: 22, width: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: statusColor.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(5)),
            child: Icon(Icons.circle, size: 9, color: verified ? statusColor : scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 4),
          Container(key: const Key('chart-wave-badge'), width: 22, height: 22,
            decoration: BoxDecoration(color: scheme.outlineVariant.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(5)),
            child: Icon(Icons.waves, color: scheme.onSurfaceVariant, size: 17)),
          const SizedBox(width: 7),
          Expanded(child: GestureDetector(
            onTap: !_liveRequested ? (widget.onOpenAccount ?? _notifyUnconnected) : null,
            child: Tooltip(message: _marketEvidenceLabel, child: Text(
              hasVerifiedPrices ? (_ctraderTimeCandlesStale ? 'شموع $source · بيانات متأخرة' : 'شموع $source')
                : fetchingRangeTicks ? 'جارِ التحقق من تيكات BID · cTrader' : 'لا توجد أسعار موثقة · $source',
              key: const Key('chart-provenance-header'), textDirection: TextDirection.rtl,
              textAlign: TextAlign.left, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: statusColor, fontWeight: FontWeight.w600),
            )))),
          const SizedBox(width: 4),
          OutlinedButton.icon(onPressed: _showSymbolPicker,
            style: OutlinedButton.styleFrom(foregroundColor: scheme.onSurface,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(54, 28),
              padding: const EdgeInsets.symmetric(horizontal: 7),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
            icon: const Icon(Icons.keyboard_arrow_down, size: 14),
            label: Text(quoteCurrency, textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 11))),
        ])),
        Expanded(child: Row(textDirection: TextDirection.ltr, children: [
          if (compact)
            Expanded(child: Align(
              alignment: Alignment.centerLeft,
              child: indicatorAction(true),
            ))
          else ...[
            indicatorAction(false),
            const Spacer(),
          ],
          IconButton(key:const Key('chart-toggle-drawing-rail'),
            tooltip:_drawingRailExpanded?'طي شريط الرسم':'إظهار شريط الرسم',
            visualDensity:VisualDensity.compact,
            constraints:const BoxConstraints.tightFor(width:32,height:26),
            padding:EdgeInsets.zero,iconSize:18,
            onPressed: _toggleDrawingRail,
            icon:Icon(_drawingRailExpanded?Icons.view_sidebar_outlined:Icons.draw_outlined)),
          const SizedBox(width:5),
          Text(_replay ? 'REPLAY' : 'ANALYSIS',
            textDirection: TextDirection.ltr,
            style: TextStyle(fontSize: 10, letterSpacing: .7, fontWeight: FontWeight.w700,
              color: _replay ? TradeColors.blue : scheme.onSurfaceVariant)),
        ])),
    ]);
    return Container(
      key: const Key('chart-reference-header'),
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
      child: LayoutBuilder(builder: (context, constraints) {
        if (!hasVerifiedPrices || constraints.maxWidth < 280) return info(false);
        return Row(textDirection: TextDirection.ltr, children: [
          Expanded(child: info(true)),
          const SizedBox(width: 5),
          quickAction(
            key: const Key('chart-header-replay'),
            icon: Icons.replay_circle_filled_outlined,
            label: _replay ? 'إغلاق Replay من أعلى الشارت' : 'Replay من أعلى الشارت',
            action: _toggleReplay,
            selected: _replay,
          ),
          if (widget.onToggleChartFocus case final toggle?) ...[
            const SizedBox(width: 4),
            quickAction(
              key: const Key('chart-header-focus'),
              icon: widget.chartFocused ? Icons.fullscreen_exit : Icons.fullscreen,
              label: widget.chartFocused
                  ? 'خروج التركيز من أعلى الشارت' : 'تركيز الشارت من الأعلى',
              action: toggle,
              selected: widget.chartFocused,
            ),
          ],
        ]);
      }),
    );
  }

  bool get _hasSelectedDrawing => _drawing &&
      (_selectedLine != null || _selectedPattern != null ||
       _selectedShort != null || _selectedRectangle != null);

  void _deleteSelectedChartDrawing() {
    if (!_hasSelectedDrawing||_drawingsLocked) return;
    setState(() {
      _saveDrawingUndo();
      if (_selectedRectangle != null && _selectedRectangle! < _rectangles.length) {
        _rectangles.removeAt(_selectedRectangle!);
      } else if (_selectedShort != null && _selectedShort! < _shortPositions.length) {
        _shortPositions.removeAt(_selectedShort!);
      } else if (_selectedLine != null && _selectedLine! < _levels.length) {
        _levels.removeAt(_selectedLine!);
      } else if (_selectedPattern != null && _selectedPattern! < _patterns.length) {
        _patterns.removeAt(_selectedPattern!);
      }
      _selectedLine = null;
      _selectedPattern = null;
      _selectedShort = null;
      _selectedRectangle = null;
    });
  }

  // Guidance stays over the chart instead of adding a second footer below
  // the reference toolbar. Its overlay ignores input so chart gestures work.
  String? get _activeChartHint {
    if (_placingShort) {
      return _shortEntryAnchor == null
          ? '${_placingLongPosition ? "مركز شراء" : "مركز بيع"}: المس الشارت لتحديد سعر الدخول'
          : _shortStopPrice == null
              ? (_placingLongPosition ? 'حدد وقف الخسارة أسفل سعر الدخول' : 'حدد وقف الخسارة فوق سعر الدخول')
              : (_placingLongPosition ? 'حدد الهدف فوق سعر الدخول' : 'حدد الهدف أسفل سعر الدخول');
    }
    if (_placingRectangle) {
      return _rectangleFirstCorner == null
          ? 'المستطيل: اختر الزاوية الأولى على الشارت'
          : 'المستطيل: اختر الزاوية المقابلة لتحديد السعر والزمن';
    }
    if (_pendingAnchor != null && _drawing) {
      return _secondChannelAnchor != null
          ? (_drawingTool == ChartDrawingTool.fibonacciExtension
              ? 'امتداد فيبوناتشي: حدد نقطة بداية الإسقاط'
              : 'حدد النقطة الثالثة للرسم')
          : 'المس الشارت لتحديد النقطة الثانية للرسم';
    }
    if (_drawing && _selectedPattern != null) {
      return 'اسحب دائرة البداية أو النهاية لتعديل طرف الرسم فقط';
    }
    return null;
  }

  Widget _referenceChartToolbar(Color surface) => Container(
    key: const Key('chart-reference-toolbar'),
    decoration: BoxDecoration(color: surface,
      border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
    height: 54,
    child: Row(textDirection: TextDirection.ltr, children: [
      Expanded(child: LayoutBuilder(builder: (context, constraints) {
      const minSymbolWidth = 80.0;
      const timeframeWidth = 48.0;
      final width = constraints.maxWidth;
      final available = math.max(44.0, width - minSymbolWidth - timeframeWidth);
      final visibleSlots = (available / 44).floor();
      final slotWidth = (available / visibleSlots).clamp(44.0, 48.0).toDouble();
      final symbolWidth = math.max(minSymbolWidth,
          width - timeframeWidth - visibleSlots * slotWidth);
      Widget action({required IconData icon, required String label,
          required VoidCallback onPressed, bool active = false}) =>
        SizedBox(width: slotWidth, child: _iconAction(
          icon: icon, label: label, onPressed: onPressed, active: active));
      return SingleChildScrollView(
        key: const Key('chart-toolbar-scroll'),
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          SizedBox(width: symbolWidth, child: TextButton(
            key: const Key('symbol-picker'),
            onPressed: _showSymbolPicker,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 48)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(_selectedSymbol.kind == InstrumentKind.gold
                  ? 'GOLD' : _symbol,
                  textDirection: TextDirection.ltr, maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16,
                      color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w800)),
              if (_selectedSymbol.kind == InstrumentKind.gold)
                Text(_symbol, textDirection: TextDirection.ltr, maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10,
                        color: Color(0xFF9B9B9B))),
            ]),
          )),
          SizedBox(width: timeframeWidth, child: TextButton(
            key: const Key('timeframe-picker'),
            onPressed: _showTimeframePicker,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 48)),
            child: Semantics(
              liveRegion: _pendingReplayFrame != null,
              label: _pendingReplayFrame == null ? null
                  : 'جارٍ جلب إطار $_pendingReplayFrame للري بلاي',
              child: SizedBox(width: 40, height: 44, child: Stack(
                alignment: Alignment.center,
                children: [
                  Text(_timeframe == '1m' ? '1 دق' : _timeframe,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme.onSurface)),
                  if (_pendingReplayFrame != null)
                    Positioned(bottom: 1, child: Icon(Icons.hourglass_top,
                      key: const Key('replay-timeframe-pending'),
                      size: 11, color: Theme.of(context).colorScheme.primary)),
                ],
              )),
            ),
          )),
          // Whole action slots fit at rest in both directions; extra tools
          // remain available through the same horizontal scroll surface.
          action(icon: Icons.more_horiz,
              label: 'نوع الشموع', onPressed: _showChartTypePicker),
          action(icon: Icons.replay_circle_filled_outlined,
              label: _replay ? 'إغلاق Replay' : 'تشغيل Replay داخل الشارت',
              active: _replay, onPressed: _toggleReplay),
          action(icon: Icons.edit_outlined,
              label: 'أدوات الرسم', active: _drawing,
              onPressed: _showDrawingTools),
          action(icon: Icons.tune_outlined,
              label: 'محور التحليل', onPressed: _showAnalysisHub),
          action(icon: Icons.functions, label: 'المؤشرات',
              active: _showIndicators || _showEma || _showSupertrend || _showBollinger || _volumeVisible || _activeStudies.isNotEmpty,
              onPressed: _showIndicatorCatalog),
          action(icon: Icons.calendar_month_outlined,
              label: 'الانتقال إلى تاريخ', onPressed: _goToChartDate),
          if (!_replay && _totalBars > 1)
            action(icon: Icons.flag_outlined, label: 'اختيار بداية Replay من الشارت',
              active: _choosingReplayAnchor, onPressed: _chooseReplayAnchor),
          action(icon: Icons.table_chart_outlined,
              label: 'نافذة البيانات', onPressed: _showDataWindow),
          action(icon: Icons.layers_outlined,
              label: 'شجرة الكائنات', onPressed: _showObjectTree),
          if(!_replay&&_mode!=ChartMode.range)
            action(icon:Icons.bookmarks_outlined,label:'علامات الشارت',onPressed:_showBookmarks),
          if (_hasSelectedDrawing)
            action(icon: Icons.tune,
                label: 'خصائص الرسم المحدد',
                onPressed: _selectedRectangle != null ? _rectangleProperties :
                    _selectedShort != null ? _shortProperties : _editSelectedDrawing),
          if (_hasSelectedDrawing)
            action(icon: Icons.delete_outline,
                label: 'حذف الرسم المحدد', onPressed: _deleteSelectedChartDrawing),
          if (_lineUndo.isNotEmpty)
            action(icon: Icons.undo, label: 'تراجع',
                onPressed: _undoDrawing),
          if (_lineRedo.isNotEmpty)
            IconButton(
              key: const Key('drawing-redo'),
              tooltip: 'إعادة الرسم',
              onPressed: _redoDrawing,
              icon: const Icon(Icons.redo, size: 22)),
          if (_panelSettings.paneButtons == ChartButtonVisibility.always ||
              (_panelSettings.paneButtons == ChartButtonVisibility.onTap &&
                _panelChartTouched)) ...[
            action(icon: Icons.zoom_in_outlined,
                label: 'تكبير الشارت', onPressed: () => _zoomBy(1.25)),
            action(icon: Icons.zoom_out_outlined,
                label: 'تصغير الشارت', onPressed: () => _zoomBy(.8)),
          ],
          if (_panelSettings.navigationButtons == ChartButtonVisibility.always ||
              (_panelSettings.navigationButtons == ChartButtonVisibility.onTap &&
                _panelChartTouched))
            action(icon: Icons.last_page, label: 'العودة إلى أحدث شمعة',
                onPressed: () {
                  _momentum.stop();
                  setState(() {
                    _viewport = _viewport.jumpToLatest();
                    _crosshair = null;
                    _studyCrosshairX = null;
                  });
                }),
          if (widget.journal != null && !_replay)
            action(icon: Icons.add_chart, label: 'صفقة تجريبية',
                onPressed: _openPaperOrder),
          if (_mode == ChartMode.range)
            TextButton(onPressed: _showRangeSettings,
                child: Text('مدى $_rangeTicks')),
          if (!widget.chartFocused && widget.onToggleChartFocus != null)
            SizedBox(width: slotWidth, child: IconButton(
              key: const Key('chart-enter-focus'),
              tooltip: 'وضع تركيز الشارت',
              onPressed: widget.onToggleChartFocus,
              icon: const Icon(Icons.fullscreen),
            )),
        ]),
      );
      })),
      if (widget.chartFocused && widget.onToggleChartFocus != null)
        SizedBox(width: 48, height: 54, child: IconButton(
          key: const Key('chart-exit-focus'),
          tooltip: 'الخروج من وضع تركيز الشارت',
          onPressed: widget.onToggleChartFocus,
          icon: const Icon(Icons.fullscreen_exit),
        )),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    if (_symbolSettingsOpen || _scaleSettingsOpen || _panelSettingsOpen) {
      _barCloseClock.configure(null);
    }
    if (_symbolSettingsOpen) {
      return ChartSymbolSettingsPage(
        initial: _symbolSettings,
        onCancel: () => setState(() {
          _symbolSettingsOpen = false;
          _panelSettingsOpen = true;
        }),
        onApply: (updated) {
          // Redraw the same cached bars; never issue a data request here.
          setState(() {
            _symbolSettings = updated;
            _symbolSettingsOpen = false;
            _panelSettingsOpen = false;
          });
          unawaited(_saveSymbolSettings(updated));
        },
      );
    }
    if (_scaleSettingsOpen) {
      return ChartScaleSettingsPage(
        initial: _scaleSettings,
        onCancel: () => setState(() {
          _scaleSettingsOpen = false;
          _panelSettingsOpen = true;
        }),
        onApply: (updated) {
          // Presentation only: keep downloaded OHLC, viewport and Replay.
          setState(() {
            _scaleSettings = updated;
            _manualPriceScale = null;
            _scaleSettingsOpen = false;
            _panelSettingsOpen = false;
          });
          unawaited(_saveScaleSettings(updated));
        },
      );
    }
    if (_panelSettingsOpen) {
      return ChartPanelSettingsPage(
        initial: _panelSettings,
        onOpenScales: () => setState(() {
          _scaleSettingsOpen = true;
          _panelSettingsOpen = false;
        }),
        onOpenSymbol: () => setState(() {
          _symbolSettingsOpen = true;
          _panelSettingsOpen = false;
        }),
        onCancel: () => setState(() => _panelSettingsOpen = false),
        onApply: (updated) {
          setState(() {
            if (_panelSettings.topMarginPercent != updated.topMarginPercent ||
                _panelSettings.bottomMarginPercent != updated.bottomMarginPercent) {
              _manualPriceScale = null;
            }
            _panelSettings = updated;
            final previous = _viewport;
            final count = _displayCandles.length;
            final x = _sharedCrosshairX;
            final inspected = x != null && ChartCrosshairSnap.resolve(
              viewport: previous, touchX: x, plotWidth: _momentumPlotWidth,
              candleCount: count).index != null;
            _viewport = previous.withAdjustedRightMargin(
              updated.rightMarginBars.toDouble(), plotWidth: _momentumPlotWidth,
              candleCount: count, preserveInspection: inspected);
            if (_viewport != previous) {
              _remapInspection(previous, _viewport, _momentumPlotWidth,
                _momentumPlotWidth, count);
            }
            _panelSettingsOpen = false;
          });
          unawaited(_savePanelSettings(updated));
        },
      );
    }
    return Focus(
      autofocus: true,
      canRequestFocus: widget.active,
      onKeyEvent: _handleReplayKey,
      child: LayoutBuilder(builder: _buildChartScaffold),
    );
  }

  Widget _buildChartScaffold(BuildContext context, BoxConstraints bounds) {
    final colors = Theme.of(context).colorScheme;
    final candles = _displayCandles;
    final timestampsForReplayPick = _mode == ChartMode.range
      ? _rangeBarTimestamps : _actualTimestamps;
    final plotWidth = math.max(1.0, bounds.maxWidth - 61);
    // Synchronize once before building the price plot, legend and studies.
    _resizePlot(plotWidth, candles.length);
    final countdown = _barCloseClock.configure(_barCloseWindow())
        ? _barCloseClock : null;
    final surface = colors.surface;
    final chartHint = _activeChartHint;
    final studies = _visibleStudies;
    final sharedRuler = studies.isNotEmpty && candles.isNotEmpty;
    final expandedStudies=studies.where((s)=>!(_studyAppearance[s]?.collapsed??false)).length;
    final allCollapsed=sharedRuler&&expandedStudies==0;
    final rectangleIndex = _selectedRectangle;
    final selectedRectangle = _drawing && _drawingsVisible &&
        rectangleIndex != null && rectangleIndex >= 0 &&
        rectangleIndex < _rectangles.length &&
        _rectangles[rectangleIndex].renderedAt(candles.length)
        ? _rectangles[rectangleIndex] : null;
    return Column(children: [
      _referenceChartHeader(candles),
      _priceOverlayLegend(candles, plotWidth),
      if (_mode == ChartMode.range)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          color: TradeColors.blue.withValues(alpha: .07),
          child: Text(_liveRequested
              ? 'مدى $_rangeTicks نقطة · ${!_rangeSourceSupported ? 'غير مدعوم لهذا المصدر' : _loading && _actualRange.isEmpty ? 'تحميل صفحات BID الموثقة' : _actualRange.isEmpty ? 'لا توجد تيكات BID موثقة' : _closedRangeBarCount == 0 ? 'شمعة قيد التكوين من BID؛ جرّب مدى أصغر' : _rangeProjectionIndex != null ? 'تيكات BID من cTrader · آخر شمعة قيد التكوين' : 'شموع محسوبة من تيكات BID لـ cTrader'}'
              : 'مدى $_rangeTicks · اربط حساب cTrader للحصول على تيكات BID الحقيقية',
              style: const TextStyle(fontSize: 11, color: TradeColors.blue)),
        ),
      if (_choosingReplayAnchor)
        Material(color: colors.secondaryContainer, child: Semantics(
          liveRegion: true,
          child: Row(key: const Key('replay-anchor-picker'), children: [
            const SizedBox(width: 12),
            Expanded(child: Text(_replayAnchorWarning ?? (_replay
              ? 'المس شمعة ظاهرة لتعود إليها.'
              : 'المس شمعة لتبدأ Replay منها.'))),
            TextButton(key: const Key('replay-anchor-cancel'),
              onPressed: () => setState(() => _replayAnchorScope = null),
              child: const Text('إلغاء')),
          ]),
        )),
      if (_pendingAutoRangeFrame case final frame?)
        Material(color: colors.secondaryContainer, child: Row(children: [
          Expanded(child: Text('جارٍ التحقق من النطاق · $frame',
            textDirection: TextDirection.rtl)),
          TextButton(key: const Key('chart-auto-range-cancel'), onPressed: () {
            setState(() { _autoRangeRequest++; _pendingAutoRangeFrame = null; });
          }, child: const Text('إلغاء')),
        ])),
      if (_loading) const LinearProgressIndicator(minHeight: 2),
      if (_loadError != null && _liveRequested)
        MaterialBanner(content: Text(_loadError!), actions: [
          TextButton(onPressed: _loadRealHistory, child: const Text('إعادة المحاولة')),
        ]),
      if (_refreshState.message != null && _loadError == null && !_replay)
        Container(
          key: const Key('chart-refresh-warning'),
          color: Theme.of(context).colorScheme.errorContainer,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Expanded(child: Text(_refreshState.message!, maxLines: 2,
              overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))),
            TextButton(onPressed: _refreshState.blocked ? _loadRealHistory :
              () => _refreshMarketData(manual: true),
              child: Text(_refreshState.blocked ? 'إعادة تحميل التاريخ' : 'إعادة الاتصال')),
          ]),
        ),
      if (_olderLoading) const LinearProgressIndicator(minHeight: 2),
      if (_olderLoadError != null)
        Container(
          color: TradeColors.blue.withValues(alpha: .06),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(child: Text(_olderLoadError!, style: const TextStyle(fontSize: 12))),
            TextButton(onPressed: () {
              setState(() => _olderLoadError = null);
              unawaited(_mode == ChartMode.range
                  ? _loadOlderRangeHistory()
                  : _loadOlderHistory(manual: true));
            }, child: const Text('إعادة المحاولة')),
          ]),
        ),
      Expanded(
        flex: sharedRuler&&!allCollapsed ? ((1 - _effectiveStudyFraction) * 100).round() : 100,
        child: LayoutBuilder(builder: (context, constraints) {
          if (sharedRuler&&!allCollapsed) {
            _studyResizeExtent = constraints.maxHeight /
              (1 - _effectiveStudyFraction);
          }
          final priceScale = _priceScale(candles, plotWidth, constraints.maxHeight);
          final readout = ChartCandleReadout.resolve(candles, _viewport, plotWidth,
            touchX: _sharedCrosshairX);
          final timeRulerHeight = sharedRuler ? 0.0 : ChartTimeRulerPainter.height;
          final replayPickHeight = priceScale.height - timeRulerHeight;
          void previewReplay(Offset position) {
            if (_choosingReplayAnchor) _replayAnchorPointer.value = position;
          }
          return MouseRegion(
            onHover: _choosingReplayAnchor ? (e) => previewReplay(e.localPosition) : null,
            onExit: _choosingReplayAnchor ? (_) => _replayAnchorPointer.value = null : null,
            child: Listener(
            onPointerDown: (event) {
              _momentum.stop();
              _chartPointerOrigins[event.pointer] = event.localPosition;
              previewReplay(event.localPosition);
            },
            onPointerMove: _choosingReplayAnchor ? (e) => previewReplay(e.localPosition) : null,
            onPointerUp: (event) {
              _chartPointerOrigins.remove(event.pointer);
              if (_choosingReplayAnchor) _replayAnchorPointer.value = null;
            },
            onPointerCancel: (event) {
              _chartPointerOrigins.remove(event.pointer);
              if (_choosingReplayAnchor) _replayAnchorPointer.value = null;
            },
            child: Stack(children: [
          Positioned.fill(child: GestureDetector(
            key: const Key('chart-gesture-area'),
            behavior: HitTestBehavior.opaque,
            onScaleStart: (details) {
              _momentum.stop(); // A new gesture owns the chart immediately.
              if (!_panelChartTouched) setState(() => _panelChartTouched = true);
              // Begin a fresh gesture, independent of any earlier fling.
              // A later second-finger touch rebases the pinch on the viewport
              // the first finger has already moved to.
              _touchGesture = ChartTouchGesture();
              _gestureFocalX = details.localFocalPoint.dx;
              _gestureFocalY = details.localFocalPoint.dy;
              _finishDrawingDrag();
              if (!_choosingReplayAnchor && _drawing && !_drawingsLocked && _drawingsVisible &&
                  !_eraserMode && !_rulerMode && details.pointerCount == 1) {
                // ScaleStart arrives after touch slop. Hit-test the original
                // contact so a fast drag doesn't miss the small handle/line.
                final origin = _chartPointerOrigins.length == 1
                    ? _chartPointerOrigins.values.single : details.localFocalPoint;
                _gestureFocalX = origin.dx;
                _gestureFocalY = origin.dy;
                final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
                final rectangleHit = PriceRectangleGeometry.hitTest(
                    origin, _rectangles, _viewport,
                    scale, candles.length, plotWidth);
                final shortHit = rectangleHit == null
                    ? _hitShortPosition(origin,
                        scale, plotWidth, candles.length) : null;
                if (rectangleHit != null) {
                  _selectedRectangle = rectangleHit.$1;
                  _rectangleDragHandle = rectangleHit.$2;
                  _rectangleAtDragStart = _rectangles[rectangleHit.$1];
                  _draggingRectangle = true;
                  _selectedShort = null;
                  _selectedLine = null;
                  _selectedPattern = null;
                  _saveDrawingUndo();
                }
                _draggedEndpoint = rectangleHit == null && shortHit == null
                    ? _hitSelectedHandle(origin,
                        scale, plotWidth, candles.length) : null;
                if (shortHit != null) {
                  _selectedShort = shortHit.$1;
                  _draggingShortHandle = shortHit.$2;
                  _shortAtDragStart = _shortPositions[shortHit.$1];
                  _selectedLine = null;
                  _selectedPattern = null;
                  _saveDrawingUndo();
                }
                _selectedLine = rectangleHit == null && shortHit == null &&
                    _draggedEndpoint == null
                    ? _hitLine(origin.dy, scale) : null;
                _draggingLine = _selectedLine != null;
                _lineAtDragStart = _draggingLine ? _levels[_selectedLine!].price : null;
                if (_draggedEndpoint != null) {
                  _draggingPattern = true;
                } else {
                  _selectedPattern = rectangleHit != null || shortHit != null ||
                      _draggingLine ? null :
                      _hitPattern(origin, scale,
                          plotWidth, candles.length);
                  _draggingPattern = _selectedPattern != null;
                }
                _patternAtDragStart = _draggingPattern
                    ? _patterns[_selectedPattern!] : null;
                if (_draggingLine || _draggingPattern) _saveDrawingUndo();
              } else {
                _draggingLine = false;
                _draggingPattern = false;
                _draggedEndpoint = null;
              }
            },
            onScaleUpdate: (details) {
              final nextViewport = _touchGesture.update(
                viewport: _viewport,
                pointerCount: details.pointerCount,
                focalX: details.localFocalPoint.dx,
                scale: details.scale,
                deltaX: details.focalPointDelta.dx,
                plotWidth: plotWidth,
                candleCount: candles.length,
              );
              // Adding/removing a finger shifts Flutter's gesture centroid.
              // Do not reinterpret that shift as a candle pan, zoom or edit.
              if (_editingDrawing && ChartDrawingDrag.yieldsToNavigation(
                  details.pointerCount, _touchGesture.hadMultiTouch)) {
                _finishDrawingDrag();
              }
              if (details.pointerCount > 1 && _sharedCrosshairX != null) {
                setState(() { _crosshair = null; _studyCrosshairX = null; });
              }
              if (_touchGesture.ignoredPointerTransition ||
                  !details.localFocalPoint.isFinite) return;
              if (!_editingDrawing && !_drawing && details.pointerCount == 1 &&
                  _sharedCrosshairX != null) {
                setState(() {
                  _studyCrosshairX = null;
                  _crosshair = Offset(
                    details.localFocalPoint.dx.clamp(0.0, plotWidth).toDouble(),
                    details.localFocalPoint.dy.clamp(0.0, priceScale.height).toDouble());
                });
                return;
              }
              final movingDrawing = _editingDrawing;
              if (!movingDrawing && nextViewport == _viewport) return;
              setState(() {
              if (_draggingRectangle && details.pointerCount == 1) {
                final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
                _updateRectangleDrag(details.localFocalPoint, scale,
                    plotWidth, candles.length);
              } else if (_draggingShortHandle != null && details.pointerCount == 1) {
                final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
                _updateShortDrag(details.localFocalPoint, scale,
                    plotWidth, candles.length);
              } else if (_draggingLine && _selectedLine != null && details.pointerCount == 1) {
                final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
                final initial = _lineAtDragStart;
                if (initial != null) {
                  final next = ChartDrawingDrag.translatedPrice(initial,
                    _gestureFocalY, details.localFocalPoint.dy, scale);
                  if (next != null) {
                    final point = details.localFocalPoint;
                    final bar = _viewport.indexAt(x: point.dx,
                      plotWidth: plotWidth, candleCount: candles.length);
                    final returnedToStart = point == Offset(_gestureFocalX, _gestureFocalY);
                    _levels[_selectedLine!] = (
                      price: bar == null || returnedToStart
                          ? next : _magneticPrice(bar, next, scale),
                      hidden: false,
                    );
                  }
                }
              } else if (_draggingPattern && _selectedPattern != null &&
                  _patternAtDragStart != null && details.pointerCount == 1) {
                final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
                final original = _patternAtDragStart!;
                if (_draggedEndpoint != null) {
                  final grabbed = switch (_draggedEndpoint!) {
                    ChartAnchorEndpoint.start => original.start,
                    ChartAnchorEndpoint.end => original.end,
                    ChartAnchorEndpoint.offset => original.offsetAnchor,
                  };
                  if (grabbed != null) {
                    final center = Offset(_viewport.chartX(index: grabbed.index,
                      candleCount: candles.length, plotWidth: plotWidth),
                      scale.y(grabbed.price));
                    final target = ChartDrawingDrag.translatedHandle(center,
                      Offset(_gestureFocalX, _gestureFocalY), details.localFocalPoint);
                    if (details.localFocalPoint == Offset(_gestureFocalX, _gestureFocalY)) {
                      _patterns[_selectedPattern!] = original;
                    } else if (target != null) {
                      final anchor = _anchorAt(target, scale, plotWidth, candles.length);
                      if (anchor != null) {
                        _patterns[_selectedPattern!] = original.withEndpoint(
                          _draggedEndpoint!, anchor);
                      }
                    }
                  }
                } else {
                  final proposedBars = ((details.localFocalPoint.dx -
                      _gestureFocalX) / _viewport.barWidth).round();
                  final indices = [
                    original.start.index,
                    original.end.index,
                    if (original.offsetAnchor != null)
                      original.offsetAnchor!.index,
                  ];
                  final minIndex = indices.reduce(math.min);
                  final maxIndex = indices.reduce(math.max);
                  final barDelta = proposedBars.clamp(-minIndex,
                      math.max(0, candles.length - 1 - maxIndex));
                  final dy = details.localFocalPoint.dy.clamp(0.0, scale.height).toDouble() -
                      _gestureFocalY.clamp(0.0, scale.height).toDouble();
                  ChartAnchor? shift(ChartAnchor anchor) {
                    final p = scale.translatedPrice(anchor.price, dy);
                    return p == null ? null : ChartAnchor(anchor.index + barDelta.toInt(), p);
                  }
                  final start = shift(original.start), end = shift(original.end);
                  final offset = original.offsetAnchor == null ? null : shift(original.offsetAnchor!);
                  if (start != null && end != null && (original.offsetAnchor == null || offset != null)) {
                    _patterns[_selectedPattern!] = original.withAnchors(
                      first: start, last: end, third: offset);
                  }
                }
              } else if (details.pointerCount > 1 || _sharedCrosshairX == null || _drawing) {
                // Rebased, incremental touch transform; chart geometry and
                // source OHLC remain untouched.
                _viewport = nextViewport;
              }
              });
              // The same paging threshold also applies during momentum.
              if (_draggingShortHandle == null &&
                  !_draggingLine && !_draggingPattern && !_draggingRectangle) {
                _prefetchOlderAtEdge(plotWidth, candles.length);
              }
            },
            onScaleEnd: (details) {
              final editing = _editingDrawing;
              _finishDrawingDrag();
              final velocity = details.velocity.pixelsPerSecond.dx;
              if (chartShouldFling(
                  horizontalVelocity: velocity,
                  horizontalTravel: _touchGesture.horizontalTravel,
                  candleCount: candles.length,
                  multiTouch: _touchGesture.hadMultiTouch,
                  editingDrawing: editing || _sharedCrosshairX != null,
                  reducedMotion: MediaQuery.disableAnimationsOf(context))) {
                _startMomentum(velocity, plotWidth);
              }
            },
            // Drawing points must be committed immediately. A reset
            // double-tap recognizer delays ordinary taps and can consume two
            // nearby intentional anchors as a zoom reset.
            onDoubleTap: _choosingReplayAnchor || _drawing || _sharedCrosshairX != null ? null : () {
              _momentum.stop();
              setState(() { _viewport = _freshViewport(); _crosshair = null; _studyCrosshairX = null; });
            },
            onLongPressStart: (details) {
              if (_choosingReplayAnchor || candles.isEmpty || !details.localPosition.isFinite ||
                  details.localPosition.dx<0 || details.localPosition.dy<0 ||
                  details.localPosition.dx > plotWidth ||
                  details.localPosition.dy > priceScale.height) return;
              _momentum.stop();
              setState(() {
                _studyCrosshairX = null;
                _crosshair = details.localPosition;
              });
            },
            onLongPressMoveUpdate: (details) {
              if (_crosshair == null || !details.localPosition.isFinite) return;
              setState(() => _crosshair = Offset(
                details.localPosition.dx.clamp(0.0, plotWidth).toDouble(),
                details.localPosition.dy.clamp(0.0, priceScale.height).toDouble()));
            },
            onTapUp: (details) {
              if (_choosingReplayAnchor) {
                _pickReplayAnchor(position: details.localPosition,
                  plotWidth: plotWidth,
                  priceHeight: replayPickHeight,
                  displayCount: candles.length,
                  renderedTimestamps: timestampsForReplayPick);
                return;
              }
              // Inspection is dismissed by an explicit tap, not finger lift.
              if (_sharedCrosshairX != null) {
                setState(() { _crosshair = null; _studyCrosshairX = null; });
                if (!_drawing) return;
              }
              if (!_drawing || _drawingsLocked ||
                  details.localPosition.dx > plotWidth) return;
              final scale = _priceScale(candles, plotWidth, constraints.maxHeight);
              if (details.localPosition.dy > scale.height) return;
              if (_rulerMode) {
                final anchor = _anchorAt(details.localPosition,
                    scale, plotWidth, candles.length);
                if (anchor == null) return;
                if (_measureStart == null) {
                  setState(() => _measureStart = anchor);
                } else {
                  final start = _measureStart!;
                  final distance = anchor.price - start.price;
                  final percent = start.price == 0 ? 0.0
                      : distance / start.price * 100;
                  final bars = (anchor.index - start.index).abs();
                  setState(() {
                    _measureStart = null;
                    if (!_continueDrawing) {
                      _rulerMode = false;
                      _drawing = false;
                    }
                  });
                  _drawingNotice('المقياس: ${distance.toStringAsFixed(3)} '
                      '(${percent.toStringAsFixed(2)}%) · $bars شمعة');
                }
                return;
              }
              if (_eraserMode) {
                if (!_drawingsVisible) return;
                final rectangleHit = PriceRectangleGeometry.hitTest(
                    details.localPosition, _rectangles, _viewport,
                    scale, candles.length, plotWidth);
                final shortHit = _hitShortPosition(details.localPosition,
                    scale, plotWidth, candles.length);
                final lineHit = _hitLine(details.localPosition.dy, scale);
                final patternHit = _hitPattern(details.localPosition,
                    scale, plotWidth, candles.length);
                if (rectangleHit == null && shortHit == null &&
                    lineHit == null && patternHit == null) return;
                setState(() {
                  _saveDrawingUndo();
                  if (rectangleHit != null) {
                    _rectangles.removeAt(rectangleHit.$1);
                  } else if (shortHit != null) {
                    _shortPositions.removeAt(shortHit.$1);
                  } else if (lineHit != null) {
                    _levels.removeAt(lineHit);
                  } else if (patternHit != null) {
                    _patterns.removeAt(patternHit);
                  }
                  _selectedRectangle = null;
                  _selectedShort = null;
                  _selectedLine = null;
                  _selectedPattern = null;
                  if (!_continueDrawing) {
                    _eraserMode = false;
                    _drawing = false;
                  }
                });
                return;
              }
              if (!_drawingsVisible) return;
              final hit = _hitLine(details.localPosition.dy, scale);
              setState(() {
                final rectangleHit = PriceRectangleGeometry.hitTest(
                    details.localPosition, _rectangles, _viewport,
                    scale, candles.length, plotWidth);
                if (rectangleHit != null) {
                  _selectedRectangle = rectangleHit.$1;
                  _selectedShort = null;
                  _selectedLine = null;
                  _selectedPattern = null;
                  _pendingAnchor = null;
                  return;
                }
                if (_placingRectangle) {
                  final anchor = _anchorAt(details.localPosition,
                      scale, plotWidth, candles.length);
                  if (anchor != null) _placeRectangleAt(anchor);
                  return;
                }
                if (_selectedRectangle != null) {
                  _selectedRectangle = null;
                  return;
                }
                final shortHit = _hitShortPosition(details.localPosition,
                    scale, plotWidth, candles.length);
                if (shortHit != null) {
                  _selectedShort = shortHit.$1;
                  _selectedLine = null;
                  _selectedPattern = null;
                  _pendingAnchor = null;
                  return;
                }
                if (_placingShort) {
                  final anchor = _anchorAt(details.localPosition,
                      scale, plotWidth, candles.length);
                  if (anchor != null) _placeShortAt(anchor);
                  return;
                }
                if (hit != null) {
                  _selectedLine = hit;
                  _selectedPattern = null;
                  _selectedShort = null;
                  _pendingAnchor = null;
                  return;
                }
                final hitPattern = _hitPattern(details.localPosition,
                    scale, plotWidth, candles.length);
                if (hitPattern != null) {
                  _selectedPattern = hitPattern;
                  _selectedLine = null;
                  _selectedShort = null;
                  _pendingAnchor = null;
                  return;
                }
                if (_drawingTool != ChartDrawingTool.horizontal) {
                  final anchor = _anchorAt(details.localPosition, scale,
                      plotWidth, candles.length);
                  if (anchor == null) return;
                  if (_drawingTool.oneAnchor) {
                    _saveDrawingUndo();
                    _patterns.add(ChartPattern(
                      tool: _drawingTool, start: anchor, end: anchor));
                    _selectedPattern = _patterns.length - 1;
                    _selectedLine = null;
                    _selectedShort = null;
                    _pendingAnchor = null;
                    _secondChannelAnchor = null;
                  } else if (_pendingAnchor == null) {
                    _pendingAnchor = anchor;
                  } else if (_drawingTool.threeAnchors &&
                      _secondChannelAnchor == null) {
                    _secondChannelAnchor = anchor;
                  } else {
                    _saveDrawingUndo();
                    _patterns.add(ChartPattern(
                      tool: _drawingTool,
                      start: _pendingAnchor!,
                      end: _secondChannelAnchor ?? anchor,
                      offsetAnchor: _secondChannelAnchor == null
                          ? null : anchor,
                      resistanceSettings:_drawingTool==ChartDrawingTool.fibCircles?
                        ChartResistanceSettings.circleDefaults:ChartResistanceSettings.standard,
                    ));
                    _selectedPattern = _patterns.length - 1;
                    _selectedLine = null;
                    _selectedShort = null;
                    _pendingAnchor = null;
                    _secondChannelAnchor = null;
                  }
                  if (!_continueDrawing && _pendingAnchor == null &&
                      _secondChannelAnchor == null) _drawing = false;
                  return;
                }
                _saveDrawingUndo();
                final anchor = _anchorAt(details.localPosition,
                    scale, plotWidth, candles.length);
                if (anchor == null) return;
                _levels.add((price: anchor.price, hidden: false));
                _selectedLine = _levels.length - 1;
                _selectedPattern = null;
                _selectedShort = null;
                if (!_continueDrawing) _drawing = false;
              });
            },
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: _CandleChartPainter(
                  candles: candles,
                  kind: _chartKind,
                  timeframe: _timeframe,
                  rangeMode: _mode == ChartMode.range,
                  rangeProjectionIndex: _rangeProjectionIndex,
                  showTimeRuler: !sharedRuler,
                  timestamps: _mode == ChartMode.range
                      ? _rangeBarTimestamps : _actualTimestamps,
                  dark: Theme.of(context).brightness == Brightness.dark,
                  viewport: _viewport,
                  crosshair: _crosshair,
                  studyCrosshairX: _studyCrosshairX,
                  levels: _drawingsVisible ? [
                    for (final level in _levels)
                      if (!level.hidden) level.price,
                  ] : const [],
                  alertLevels: _replay || _mode == ChartMode.range
                    ? const [] : _priceAlerts.levels(_alertScope),
                  bookmarkMarks: _bookmarkMemo.valuesFor(_bookmarks,scope:_alertScope,
                    times:_actualTimestamps,count:candles.length,viewport:_viewport,
                    plotWidth:plotWidth,replay:_replay,range:_mode==ChartMode.range),
                  patterns: _drawingsVisible ? List<ChartPattern>.unmodifiable(_patterns) : const [],
                  shortPositions: _drawingsVisible ? List<ChartShortPosition>.unmodifiable(_shortPositions) : const [],
                  selectedLine: _drawing && _drawingsVisible ? _selectedRenderedLine : null,
                  selectedPattern: _drawing && _drawingsVisible ? _selectedPattern : null,
                  selectedShort: _drawing && _drawingsVisible ? _selectedShort : null,
                  showShortLabels: _showShortLabels,
                  smaValues: _smaFor(candles),
                  emaValues: _emaFor(candles),
                  supertrend: _supertrendFor(candles),
                  bollinger: _bollingerFor(candles), priceScale: priceScale,
                  overlayAppearance:_overlayAppearance,
                  panel: _panelSettings,
                  scaleSettings: _scaleSettings,
                  symbolSettings: _symbolSettings,
                  actualPriceCandles: _mode == ChartMode.range
                    ? const [] : _replay
                      ? CandlePrefix(_actualCandles, _visibleThrough)
                      : _actualCandles,
                  previousSessionClose: _mode == ChartMode.range
                    ? null : ChartAxisSourceLabels.previousSessionClose(
                      _actualBars, candles.length),
                  sourceQuote: _replay ? null
                    : widget.controller.recentQuoteFor(_selectedSymbol),
                  replayActive: _replay,
                  barCloseClock: countdown,
                  volumeLabel: _volumeVisible ? _volumeTitle : null,
                  closedVolumeCount: _volumeVisible
                    ? _closedDisplayedCandleCount(candles.length) : 0,
                ),
              ),
            ),
          )),
          if (_drawingsVisible && candles.isNotEmpty && _rectangles.isNotEmpty)
            Positioned.fill(child: IgnorePointer(child: RepaintBoundary(
              child: CustomPaint(
                painter: ChartPriceRectanglePainter(
                  drawings: List<ChartPriceRectangle>.unmodifiable(_rectangles),
                  selectedIndex: _drawing ? _selectedRectangle : null,
                  viewport: _viewport,
                  scale: priceScale,
                  candleCount: candles.length,
                  plotWidth: plotWidth,
                  dark: Theme.of(context).brightness == Brightness.dark,
                  showTimeTag: !sharedRuler,
                  timestamps: _mode == ChartMode.range
                      ? _rangeBarTimestamps : _actualTimestamps,
                ),
                size: Size.infinite,
              ),
            ))),
          if (candles.isEmpty)
            Positioned.fill(child: IgnorePointer(child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 30),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (_loading)
                    const CircularProgressIndicator(strokeWidth: 2),
                  if (_loading) const SizedBox(height: 14),
                  Text(_loading ? 'جارِ تحميل شموع السوق الفعلية…'
                    : !_liveRequested
                        ? 'اربط حساب cTrader من شاشة الحساب لعرض شموع الذهب والفوركس الحقيقية.'
                        : _loadError ?? 'لا توجد شموع متاحة من المصدر.',
                    key: const Key('chart-source-empty'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
                ]),
              ),
            ))),
          if (_choosingReplayAnchor)
            Positioned(left: 0, right: 61, top: 0, bottom: timeRulerHeight,
              child: IgnorePointer(child: ValueListenableBuilder<Offset?>(
                valueListenable: _replayAnchorPointer,
                builder: (context, position, _) {
                  final snap = position == null ? null : _resolveReplayAnchor(
                    position, plotWidth, replayPickHeight, candles.length);
                  final index = snap?.index;
                  if (snap == null || index == null || index >= _totalBars - 1 ||
                      index >= timestampsForReplayPick.length ||
                      timestampsForReplayPick[index] <= 0) return const SizedBox.shrink();
                  return Stack(clipBehavior: Clip.hardEdge, children: [
                    Positioned(top: 0, bottom: 0, left: snap.x - 1, width: 2,
                      child: const ColoredBox(key: Key('replay-cut-line'),
                        color: TradeColors.blue)),
                    Positioned(top: 30, left: snap.x - 10,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(color: TradeColors.blue,
                          borderRadius: BorderRadius.all(Radius.circular(3))),
                        child: SizedBox(width: 20, height: 18,
                          child: Icon(Icons.content_cut, size: 13, color: Colors.white)))),
                  ]);
                },
              ))),
          if (candles.isNotEmpty)
            Positioned(right: 0, top: 0,
              bottom: (sharedRuler ? 0 : ChartTimeRulerPainter.height) +
                (_manualPriceScale != null ? 36 : 0), width: 61,
              child: ChartPriceAxisGesture(
                key: const Key('chart-price-axis-gesture'),
                onStart: () {
                  _momentum.stop();
                  if (_crosshair != null || _studyCrosshairX != null) {
                    setState(() { _crosshair = null; _studyCrosshairX = null; });
                  }
                },
                onZoom: (dy, anchorY) {
                  final current = _priceScale(candles, plotWidth, constraints.maxHeight);
                  final next = current.dragPriceAxis(deltaY: dy, focalY: anchorY);
                  if (identical(current, next)) return;
                  setState(() => _manualPriceScale = next);
                },
                onReset: () {
                  _momentum.stop();
                  setState(() {
                    _crosshair = null;
                    _studyCrosshairX = null;
                    _manualPriceScale = null;
                  });
                },
                onMenu: _showPriceAxisMenu,
              )),
          if (candles.isNotEmpty && !sharedRuler)
            Positioned(left: 0, right: 61, bottom: 0,
              height: ChartTimeRulerPainter.height,
              child: _timeAxisGesture(plotWidth, candles.length,
                child: const SizedBox.expand())),
          if (candles.isNotEmpty && !sharedRuler)
            Positioned(right: 0, bottom: 0,
              width: ChartTimeRulerPainter.axisWidth,
              height: ChartTimeRulerPainter.height,
              child: _chartTimeZoneMenu(context)),
          // Keep Auto a sibling, not a descendant of the double-tap
          // recognizer. A reset tap must commit immediately.
          if (candles.isNotEmpty && _manualPriceScale != null)
            Positioned(right: 0, width: 61,
              bottom: sharedRuler ? 0 : ChartTimeRulerPainter.height,
              height: 36,
              child: TextButton(
                key: const Key('chart-reset-price-scale'),
                onPressed: () => setState(() => _manualPriceScale = null),
                style: TextButton.styleFrom(padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 24)),
                child: const Text('Auto', style: TextStyle(fontSize: 10)),
              )),
          if (readout != null && chartHint == null && constraints.maxHeight >= 100)
            Positioned(left: _drawingRailExpanded ? _drawingRailWidth + 6 : 6, top: 5, right: 65, child: IgnorePointer(
              child: Container(
                key: const Key('chart-ohlc-readout'),
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                decoration: BoxDecoration(
                  color: Color(_panelSettings.resolvedBackground(Theme.of(context).brightness==Brightness.dark)).withValues(alpha:.92),
                  borderRadius: BorderRadius.circular(2)),
                child: Builder(builder: (context) {
                  final c = readout.candle;
                  final digits = _marketReadoutDigits(priceScale);
                  String f(double value) => ChartPriceTextFormatter.price(value, digits);
                  final change = readout.change;
                  final percent = readout.percent;
                  final provisional =
                      readout.index >= _closedDisplayedCandleCount(candles.length);
                  return Text('${provisional ? 'قيد التكوين · ' : ''}'
                    'O ${f(c.open)}  H ${f(c.high)}  L ${f(c.low)}  C ${f(c.close)}'
                    '${change == null || percent == null ? "" : "  ${change >= 0 ? '+' : ''}${f(change)} (${percent.toStringAsFixed(2)}%)"}',
                    textDirection: TextDirection.ltr, maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 9, color: c.positive
                      ? (Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF5ED6B7) : const Color(0xFF047660))
                      : TradeColors.negative));
                }),
              ),
            )),
          if (candles.isNotEmpty && constraints.maxHeight >= 90 && _drawingRailExpanded)
            _buildDrawingRail(constraints.maxHeight),
          if (candles.isNotEmpty && chartHint != null)
            Positioned(
              top: 8, left: 78, right: 68,
              child: IgnorePointer(
                child: Container(
                  key: const Key('chart-interaction-hint-overlay'),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: surface.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: TradeColors.blue.withValues(alpha: .25)),
                  ),
                  child: Text(
                    chartHint,
                    key: _placingShort
                        ? const Key('short-position-placement-hint')
                        : _placingRectangle
                            ? const Key('price-rectangle-placement-hint')
                            : null,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: TradeColors.blue),
                  ),
                ),
              ),
            ),
          if (_drawing && _selectedShort != null &&
              _selectedShort! < _shortPositions.length && candles.isNotEmpty)
            _buildShortFloatingToolbar(constraints.maxWidth),
          if (_drawing && _selectedRectangle != null &&
              _selectedRectangle! < _rectangles.length && candles.isNotEmpty)
            _buildRectangleFloatingToolbar(constraints.maxWidth),
          ])));
        }),
      ),
      if (sharedRuler&&!allCollapsed) _studyResizeHandle(),
      if (sharedRuler)
        if(allCollapsed)
          SizedBox(height:math.min(108.0,studies.length*36.0),
            child:_studyStack(studies,candles,expandedStudies))
        else
          Expanded(flex: (_effectiveStudyFraction * 100).round(),
            child:_studyStack(studies,candles,expandedStudies)),
      if (sharedRuler)
        SizedBox(height: ChartTimeRulerPainter.height, width: double.infinity,
          key: const Key('chart-shared-time-ruler'),
          child: LayoutBuilder(builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            children: [
              _timeAxisGesture(
                math.max(1.0, constraints.maxWidth - ChartTimeRulerPainter.axisWidth),
                candles.length,
                child: RepaintBoundary(child: CustomPaint(
                  painter: ChartTimeRulerPainter(
                    viewport: _viewport, candleCount: candles.length,
                    timestamps: _mode == ChartMode.range
                        ? _rangeBarTimestamps : _actualTimestamps,
                    timeframe: _timeframe, rangeMode: _mode == ChartMode.range,
                    panel: _panelSettings, scaleSettings: _scaleSettings,
                    symbolSettings: _symbolSettings,
                    dark: Theme.of(context).brightness == Brightness.dark,
                    crosshairX: _sharedCrosshairX,
                    rectangleEndIndex: selectedRectangle?.endIndex,
                    rectangleCenterIndex: selectedRectangle == null ? null :
                      (selectedRectangle.startIndex + selectedRectangle.endIndex) / 2,
                  ),
                )),
              ),
              Positioned(right: 0, top: 0, bottom: 0,
                width: ChartTimeRulerPainter.axisWidth,
                child: _chartTimeZoneMenu(context)),
            ],
          ))),
      // The chart stays the dominant surface; its tool strip sits below the
      // time axis, as in the supplied mobile reference.
      // No broker-info or drawing-hint footer: chart tools meet navigation.
      // Active drawing guidance now overlays the chart without using height.
      _referenceChartToolbar(surface),
      if (_replay) _replayControls(context),
    ]);
  }

  Widget _chartTimeZoneMenu(BuildContext context) {
    final zone = _symbolSettings.timeZone;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopupMenuButton<ChartTimeZone>(
      key: const Key('chart-time-zone-menu'),
      tooltip: 'توقيت الشارت: ${zone.nameArabic}',
      initialValue: zone,
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      onOpened: _momentum.stop,
      onSelected: (selected) {
        if (!mounted || selected == _symbolSettings.timeZone) return;
        final updated = _symbolSettings.copyWith(timeZone: selected);
        // Time labels only: preserve source, view, drawings and Replay cursor.
        setState(() => _symbolSettings = updated);
        unawaited(_saveSymbolSettings(updated));
      },
      itemBuilder: (_) => [
        for (final option in ChartTimeZone.values)
          PopupMenuItem<ChartTimeZone>(
            key: Key('chart-time-zone-${option.name}'),
            value: option,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 18, child: option == zone
                  ? const Icon(Icons.check, size: 16) : null),
              const SizedBox(width: 8),
              Text(option.labelAt(DateTime.now().toUtc()),
                textDirection: TextDirection.rtl),
            ]),
          ),
      ],
      child: Align(alignment: Alignment.centerRight,
        child: Padding(padding: const EdgeInsets.only(right: 2),
          child: Icon(Icons.arrow_drop_down, size: 11,
            color: Color(_panelSettings.resolvedAxisInk(dark))))),
    );
  }

  bool get _canLoadReplayIntrabarWindow => _replay && !_loading && !_olderLoading &&
    _training.trades.isEmpty && _visibleThrough < _totalBars;

  void _selectReplayUpdateInterval(String selection) {
    if (selection == 'auto') {
      if (_hasReplayIntrabarInterval) setState(_cancelReplayPreview);
    } else if (selection != _replayUpdateInterval) {
      unawaited(_loadReplayIntrabarWindow(selection));
    }
  }

  Future<void> _loadReplayIntrabarWindow(String interval, {bool continueMode = false}) async {
    if (!_canLoadReplayIntrabarWindow || !_replayUpdateOptions.contains(interval)) return;
    final revision = _loadRevision, session = _trainingSessionId;
    final target = _visibleThrough;
    final parent = _actualBars[target];
    final request = _replayIntrabarRevision + 1;
    setState(() {
      if (!continueMode) _stopPlayback();
      _replayAnchorScope = null;
      _cancelReplayPreview(keepMode: true);
      _replayUpdateInterval = interval;
      _replayIntrabarLoading = true;
    });
    bool current() => mounted && _replay && revision == _loadRevision &&
      interval == _replayUpdateInterval && session == _trainingSessionId &&
      request == _replayIntrabarRevision &&
      _mode == ChartMode.candles && target == _visibleThrough &&
      target < _actualBars.length && identical(parent, _actualBars[target]);
    try {
      final window = await widget.controller.replayIntrabarWindow(
        _selectedSymbol, _timeframe, parent, interval: interval,
        previousChartTimestamp: target > 0 ? _actualBars[target - 1].timestamp : null);
      if (!current()) return;
      setState(() => _replayIntrabarWindow = window);
    } on MarketDataException catch (error) {
      if (mounted && current()) {
        setState(_stopPlayback);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('توقف Replay عند آخر شمعة مكتملة. ${error.message}')));
      }
    } finally {
      if (mounted && request == _replayIntrabarRevision) {
        setState(() => _replayIntrabarLoading = false);
      }
    }
  }

  /// Wait for a verified window without falling back to a full chart bar.
  /// The first N-1
  /// parts are shown but do not advance the closed-bar training ledger.
  /// The final step commits the original verified chart candle exactly once.
  void _advanceIntrabarReplay() {
    final window = _activeIntrabarWindow;
    if (window == null) return;
    final next = _replayIntrabarSteps + 1;
    if (next >= window.steps) {
      _seekReplay(_visibleThrough + 1, keepIntrabarInterval: true);
      if (_visibleThrough < _totalBars) {
        unawaited(_loadReplayIntrabarWindow(window.interval, continueMode: true));
      }
      return;
    }
    final confirmed = window.revealed(next)!;
    setState(() {
      _replayIntrabarSteps = next;
      _replayAnchorScope = null;
      _crosshair = null;
      _studyCrosshairX = null;
      if (next == 1) {
        _viewport = _viewport.afterReplaySeek(oldCount: _visibleThrough,
          newCount: _visibleThrough + 1, plotWidth: _momentumPlotWidth);
      }
      // Only append the already-verified partial bar to the closed prefix.
      // This view does not copy history or include any future parent bars.
      _replayIntrabarDisplay =
          CandlePrefix(_actualCandles, _visibleThrough, preview: confirmed);
    });
  }

  bool get _canReplayForward => _visibleThrough < _totalBars &&
    (!_hasReplayIntrabarInterval || _activeIntrabarWindow != null);

  KeyEventResult _handleReplayKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!_replay || !widget.active || !_alertForeground ||
        _choosingReplayAnchor || _editingDrawing ||
        ModalRoute.of(context)?.isCurrent != true ||
        !keyboard.isShiftPressed || keyboard.isControlPressed ||
        keyboard.isAltPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_playing || _canReplayForward) _togglePlay();
    } else if (_canReplayForward) {
      _replayForward();
    }
    return KeyEventResult.handled;
  }

  void _replayForward() {
    if (_hasReplayIntrabarInterval) {
      _advanceIntrabarReplay();
      return;
    }
    _seekReplay(_visibleThrough + 1);
  }

  bool get _hasReplayHistory => _liveRequested &&
    (_mode == ChartMode.range ? _rangeHistoryTicks.isNotEmpty : _actualBars.isNotEmpty);

  bool get _canRequestOlderReplay => _hasReplayHistory &&
    !_hasReplayIntrabarInterval &&
    !_olderLoading && !_historyExhausted &&
    (_mode != ChartMode.range ||
      (_training.trades.isEmpty && _rangeFirstTickIndex == 0));

  final _replayRandom = math.Random();

  int get _earliestRetainedReplayCutoff => _training.trades.fold<int>(1,
    (cutoff, trade) => math.max(cutoff,
      1 + math.max(trade.entryIndex, trade.exitIndex ?? trade.entryIndex)));

  bool get _canUseFirstReplayBar => _canChooseReplayAnchor &&
      _replay && _visibleThrough > 1 && !_replayCutoffWouldChangeTrades(1);

  bool get _canPickRandomReplayBar => _replay &&
    _earliestRetainedReplayCutoff < math.min(_visibleThrough, _totalBars);

  void _pickRandomReplayBar() {
    if (!_canPickRandomReplayBar) return;
    final cutoff = ChartNavigation.randomEarlierCutoff(
      visibleCount: math.min(_visibleThrough, _totalBars),
      earliestSafeCount: _earliestRetainedReplayCutoff, random: _replayRandom);
    if (cutoff != null) _seekReplay(cutoff, followCursor: true);
  }

  Future<void> _openReplayOptions() async {
    if (!_replay || _totalBars == 0) return;
    if (_choosingReplayAnchor) setState(() => _replayAnchorScope = null);
    _momentum.stop();
    if (_playing) {
      setState(_stopPlayback);
      _recordTraining();
    }
    final revision = _loadRevision;
    final session = _trainingSessionId;
    final count = _totalBars;
    final visible = _visibleThrough;
    final times = _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
    var destination = visible;
    final previousCheckpoint = _previousReplayCheckpoint;
    final result = await showModalBottomSheet<({String action, int? bar})>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: StatefulBuilder(
        builder: (context, update) {
          void select(String action, [int? bar]) =>
            Navigator.pop(sheetContext, (action: action, bar: bar));
          return RepaintBoundary(key: const Key('replay-options-evidence'),
            child: SingleChildScrollView(key: const Key('replay-options-sheet'),
              child: Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: const Text('خيارات Replay'),
                  subtitle: Text('الشمعة $destination من $count'),
                ),
                if (previousCheckpoint != null && !_trainingEverTraded)
                  FutureBuilder<ReplayCheckpoint?>(
                    future: previousCheckpoint,
                    builder: (context, snapshot) {
                      final checkpoint = snapshot.data;
                      final cutoff = checkpoint?.cutoffIn(_replayCheckpointScope, _actualBars);
                      if (checkpoint == null || cutoff == null || cutoff == visible) {
                        return const SizedBox.shrink();
                      }
                      return ListTile(
                        key: const Key('replay-continue-last'),
                        leading: const Icon(Icons.restore),
                        title: const Text('متابعة آخر جلسة'),
                        subtitle: Text('${_utcMinuteLabel(checkpoint.timestamp)} UTC'),
                        onTap: () => select('resume', cutoff),
                      );
                    },
                  ),
                if (count > 1)
                  Row(children: [
                    Expanded(child: Slider(
                      key: const Key('replay-position-slider'),
                      min: 1, max: count.toDouble(),
                      value: destination.toDouble(),
                      label: '$destination',
                      semanticFormatterCallback: (value) => 'الشمعة ${value.round()} من $count',
                      onChanged: (value) => update(() => destination = value.round()),
                    )),
                    TextButton(key: const Key('replay-position-apply'),
                      onPressed: destination == visible ||
                          _replayCutoffWouldChangeTrades(destination)
                        ? null : () => select('seek', destination),
                      child: const Text('انتقال')),
                  ]),
                if (destination < visible &&
                    _replayCutoffWouldChangeTrades(destination))
                  const Padding(
                    key: Key('replay-position-trade-warning'),
                    padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(_replayTradeCutoffWarning),
                    ),
                  ),
                ListTile(
                  key: const Key('replay-start-at-time'),
                  leading: const Icon(Icons.event_outlined),
                  title: const Text('اختيار بداية بتاريخ ووقت'),
                  enabled: _canChooseReplayAnchor,
                  onTap: _canChooseReplayAnchor ? () => select('date') : null,
                ),
                ListTile(
                  key: const Key('replay-first-available'),
                  leading: const Icon(Icons.first_page),
                  title: const Text('أول شمعة متاحة'),
                  subtitle: Text(_replayCutoffWouldChangeTrades(1)
                    ? 'لا يمكن الرجوع إليها دون تغيير صفقات التدريب'
                    : 'من البيانات المحمّلة على هذا الشارت'),
                  enabled: _canUseFirstReplayBar,
                  onTap: _canUseFirstReplayBar ? () => select('first') : null,
                ),
                ListTile(
                  key: const Key('replay-random-start'),
                  leading: const Icon(Icons.shuffle),
                  title: const Text('شمعة عشوائية'),
                  subtitle: Text(_canPickRandomReplayBar
                    ? 'من الشموع الظاهرة سابقًا'
                    : _visibleThrough <= 1 ? 'لا توجد شمعة أقدم ظاهرة'
                    : 'لا توجد شمعة أقدم متاحة دون تغيير صفقات التدريب'),
                  enabled: _canPickRandomReplayBar,
                  onTap: _canPickRandomReplayBar ? () => select('random') : null,
                ),
                if (_hasReplayIntrabarInterval && _activeIntrabarWindow == null &&
                    !_replayIntrabarLoading && _canLoadReplayIntrabarWindow)
                  ListTile(
                    key: const Key('replay-interval-retry'),
                    leading: const Icon(Icons.refresh),
                    title: const Text('إعادة تحميل بيانات فاصل التحديث'),
                    onTap: () => select('retry-interval'),
                  ),
                ListTile(
                  key: const Key('replay-practice-order'),
                  leading: const Icon(Icons.add_circle_outline),
                  title: const Text('صفقة تدريب'),
                  enabled: !_hasReplayIntrabarInterval,
                  onTap: !_hasReplayIntrabarInterval
                    ? () => select('order') : null,
                ),
                ListTile(
                  key: const Key('replay-practice-list'),
                  leading: const Icon(Icons.list_alt_outlined),
                  title: Text('صفقاتي (${_training.trades.length})'),
                  onTap: () => select('trades'),
                ),
                ListTile(
                  key: const Key('replay-practice-archive'),
                  leading: const Icon(Icons.archive_outlined),
                  title: const Text('الأرشيف'),
                  onTap: () => select('archive'),
                ),
                if (_hasReplayHistory)
                  ListTile(
                    key: const Key('replay-load-older'),
                    leading: const Icon(Icons.history),
                    title: Text(_mode == ChartMode.range && _rangeFirstTickIndex > 0
                      ? 'تاريخ أقدم: افتح جلسة شارت جديدة'
                      : _historyExhausted ? 'لا تتوفر شموع أقدم'
                      : _mode == ChartMode.range
                          ? 'تحميل تيكات مدى أقدم' : 'تحميل شموع أقدم'),
                    enabled: _canRequestOlderReplay,
                    onTap: _canRequestOlderReplay ? () => select('older') : null,
                  ),
                const Divider(height: 12),
                if (_viewport.scrollBars != 0)
                  ListTile(
                    key: const Key('replay-recenter-current'),
                    leading: const Icon(Icons.my_location_outlined),
                    title: const Text('إظهار شمعة Replay الحالية'),
                    onTap: () => select('recenter'),
                  ),
                ListTile(
                  key: const Key('replay-return-to-current'),
                  leading: const Icon(Icons.last_page),
                  title: const Text('إنهاء Replay والعودة للشارت الحالي'),
                  onTap: () => select('current'),
                ),
              ]))));
        },
      )));
    if (!mounted || !_replay || revision != _loadRevision ||
        session != _trainingSessionId || result == null) return;
    switch (result.action) {
      case 'seek':
        final current = _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
        // The sheet only represents the original source positions. An older
        // page can re-index a Range series while the sheet is open.
        if (result.bar != null && count == _totalBars && identical(times, current)) {
          _seekReplay(result.bar!);
        }
      case 'resume':
        final checkpoint = previousCheckpoint == null ? null : await previousCheckpoint;
        if (!mounted || !_replay || revision != _loadRevision ||
            session != _trainingSessionId || visible != _visibleThrough ||
            _trainingEverTraded || checkpoint == null) return;
        final cutoff = checkpoint.cutoffIn(_replayCheckpointScope, _actualBars);
        if (cutoff == null) return;
        _replaySpeed = checkpoint.speed;
        _previousReplayCheckpoint = null;
        _seekReplay(cutoff, followCursor: true);
      case 'date':
        await _chooseReplayStartByDate();
      case 'first':
        final current = _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
        if (count == _totalBars && visible == _visibleThrough &&
            identical(times, current) && _canUseFirstReplayBar) {
          _seekReplay(1, followCursor: true);
        }
      case 'recenter':
        _momentum.stop();
        setState(() {
          _viewport = _viewport.jumpToLatest();
          _crosshair = null;
          _studyCrosshairX = null;
        });
      case 'current':
        _toggleReplay();
      case 'random':
        final current = _mode == ChartMode.range ? _rangeBarTimestamps : _actualTimestamps;
        if (count == _totalBars && visible == _visibleThrough && identical(times, current)) {
          _pickRandomReplayBar();
        }
      case 'retry-interval':
        final interval = _replayUpdateInterval;
        if (interval != null && _activeIntrabarWindow == null && !_replayIntrabarLoading) {
          await _loadReplayIntrabarWindow(interval);
        }
      case 'order':
        await _openTrainingOrderDialog();
      case 'trades':
        await _showTrainingTrades();
      case 'archive':
        await _showTrainingArchive();
      case 'older':
        if (!_canRequestOlderReplay) return;
        if (_mode == ChartMode.range) {
          await _loadOlderRangeHistory();
        } else {
          await _loadOlderHistory(manual: true);
        }
    }
  }

  Widget _replayUpdatePicker(BuildContext context) {
    final interval = _replayUpdateInterval;
    final options = _replayUpdateOptions;
    final window = _activeIntrabarWindow;
    final colors = Theme.of(context).colorScheme;
    final label = interval ?? _timeframe;
    final canPick = options.isNotEmpty && _canLoadReplayIntrabarWindow;
    return Semantics(
      label: 'فاصل التحديث $label، الشمعة $_visibleThrough من $_totalBars'
        '${window == null ? '' : '، الخطوة $_replayIntrabarSteps من ${window.steps}'}',
      child: PopupMenuButton<String>(
        key: const Key('replay-update-interval'),
        tooltip: 'فاصل تحديث Replay',
        enabled: canPick || interval != null,
        initialValue: interval ?? 'auto',
        padding: EdgeInsets.zero,
        onSelected: _selectReplayUpdateInterval,
        itemBuilder: (_) => [
          PopupMenuItem(value: 'auto', key: const Key('replay-interval-auto'),
            child: Text('تلقائي (فاصل الشارت: $_timeframe)')),
          if (canPick)
            for (final option in options)
              PopupMenuItem(value: option, key: Key('replay-interval-$option'),
                child: Text(option, textDirection: TextDirection.ltr)),
        ],
        child: SizedBox(height: 48, child: Center(child: Text(
          _replayIntrabarLoading ? '$label…' : label,
          textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: interval != null ? colors.primary : colors.onSurfaceVariant)))),
      ),
    );
  }

  Widget _replayControls(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget control({Key? key, required String label, required IconData icon,
        required VoidCallback? onPressed, bool primary = false, required double width}) =>
      IconButton(key: key, tooltip: label, onPressed: onPressed,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          fixedSize: Size(width, 48),
          minimumSize: Size(width, 48),
          maximumSize: Size(width, 48),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
        ),
        icon: Icon(icon, size: primary ? 25 : 20),
        color: primary ? colors.primary : colors.onSurfaceVariant);
    return Material(color: colors.surface, child: Container(
      key: const Key('replay-compact-bar'),
      height: 49,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: colors.outlineVariant))),
      child: LayoutBuilder(builder: (context, bounds) {
        // Leave 44 logical pixels for the interval picker even when the shell
        // insets the compact chart on a 320px display.
        final actionWidth = ((bounds.maxWidth - 48 - 44) / 5).clamp(32.0, 44.0).toDouble();
        return Row(children: [
        control(width: actionWidth, key: const Key('replay-pick-in-session'),
          label: _choosingReplayAnchor ? 'إلغاء اختيار بداية Replay' : 'اختيار نقطة بداية Replay',
          icon: _choosingReplayAnchor ? Icons.flag : Icons.flag_outlined,
          onPressed: _canChooseReplayAnchor ? _chooseReplayAnchor : null),
        control(width: actionWidth, label: 'رجوع شمعة', icon: Icons.skip_previous,
          onPressed: _visibleThrough <= 1 ? null : () => _seekReplay(_visibleThrough - 1)),
        control(width: actionWidth, key: const Key('replay-play-pause'),
          label: _playing ? 'إيقاف' : 'تشغيل',
          icon: _playing ? Icons.pause_circle : Icons.play_circle_fill,
          primary: true, onPressed: _playing || _canReplayForward ? _togglePlay : null),
        control(width: actionWidth, label: switch (_replayUpdateInterval) {
          null => 'تقدم شمعة', '1m' => 'تقدم دقيقة', '1D' => 'تقدم يوم',
          final frame => 'تقدم $frame',
        },
          icon: Icons.skip_next,
          onPressed: _canReplayForward ? _replayForward : null),
        PopupMenuButton<ReplayPlaybackSpeed>(
          key: const Key('replay-speed-picker'),
          tooltip: 'سرعة Replay',
          initialValue: _replaySpeed,
          padding: EdgeInsets.zero,
          onSelected: _setReplaySpeed,
          itemBuilder: (_) => [
            for (final speed in ReplayPlaybackSpeed.values)
              PopupMenuItem(value: speed, child: Text(speed.label)),
          ],
          child: SizedBox(width: 48, height: 48,
            child: Center(child: FittedBox(fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_replaySpeed.label, textDirection: TextDirection.ltr,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
                const Icon(Icons.arrow_drop_down, size: 16),
              ]),
            ))),
        ),
        Expanded(child: _replayUpdatePicker(context)),
        control(width: actionWidth, key: const Key('replay-options'), label: 'المزيد في Replay',
          icon: Icons.more_horiz, onPressed: _openReplayOptions),
        ]);
      }),
    ));
  }
}

/// Line-only angle glyph; keeps the reference toolbar's outlined style.
class _RectangleToolbarAngle extends StatelessWidget {
  const _RectangleToolbarAngle();

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _RectangleAnglePainter(
      Theme.of(context).colorScheme.onSurface),
    size: const Size(25, 25));
}

class _RectangleAnglePainter extends CustomPainter {
  _RectangleAnglePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = color..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final base = size.height * .78;
    canvas.drawLine(Offset(2, base), Offset(size.width - 1, base), ink);
    canvas.drawLine(Offset(2, base),
      Offset(size.width * .78, size.height * .13), ink);
    canvas.drawArc(Rect.fromLTWH(4, size.height * .49, 10, 10),
      math.pi * 1.5, math.pi * .48, false, ink);
  }

  @override
  bool shouldRepaint(covariant _RectangleAnglePainter old) =>
    old.color != color;
}

class _CandleChartPainter extends CustomPainter {
  _CandleChartPainter({
    required this.candles,
    required this.kind,
    required this.timeframe,
    required this.rangeMode,
    required this.rangeProjectionIndex,
    required this.showTimeRuler,
    required this.timestamps,
    required this.dark,
    required this.viewport,
    required this.crosshair,
    required this.studyCrosshairX,
    required this.levels,
    required this.alertLevels,
    required this.bookmarkMarks,
    required this.patterns,
    required this.shortPositions,
    required this.selectedLine,
    required this.selectedPattern,
    required this.selectedShort,
    required this.showShortLabels,
    required this.smaValues,
    required this.emaValues,
    required this.supertrend,
    required this.bollinger,
    required this.overlayAppearance,
    required this.priceScale,
    required this.panel,
    required this.scaleSettings,
    required this.symbolSettings,
    required this.actualPriceCandles,
    required this.previousSessionClose,
    required this.sourceQuote,
    required this.replayActive,
    required this.barCloseClock,
    required this.volumeLabel,
    required this.closedVolumeCount,
  }) : super(repaint: barCloseClock);

  final List<TradeCandle> candles;
  final ChartKind kind;
  final List<int> timestamps;
  final String timeframe;
  final bool rangeMode;
  final int? rangeProjectionIndex;
  final bool showTimeRuler;
  final bool dark;
  final ChartViewport viewport;
  final Offset? crosshair;
  final double? studyCrosshairX;
  final List<double> levels;
  final List<double> alertLevels;
  final List<ChartBookmarkMark> bookmarkMarks;
  final List<ChartPattern> patterns;
  final List<ChartShortPosition> shortPositions;
  final int? selectedLine;
  final int? selectedPattern;
  final int? selectedShort;
  final bool showShortLabels;
  final List<double?>? smaValues;
  final List<double?>? emaValues;
  final ChartSupertrendValues? supertrend;
  final ChartBollingerValues? bollinger;
  final ChartOverlayAppearance overlayAppearance;
  final ChartPriceScale priceScale;
  final ChartPanelSettings panel;
  final ChartScaleSettings scaleSettings;
  final ChartSymbolSettings symbolSettings;
  final List<TradeCandle> actualPriceCandles;
  final double? previousSessionClose;
  final MarketQuote? sourceQuote;
  final bool replayActive;
  final ChartBarCloseClock? barCloseClock;
  final String? volumeLabel;
  final int closedVolumeCount;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Color(panel.resolvedBackground(dark));
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final axisInk = Color(panel.resolvedAxisInk(dark));
    final axis = size.width - 61;
    if (axis < 30 || size.height < 60 || candles.isEmpty) return;
    final chartHeight = size.height - (showTimeRuler ? ChartTimeRulerPainter.height : 0);
    final (start, ending) = viewport.visibleIndices(
      plotWidth: axis,
      candleCount: candles.length,
    );
    final scale = priceScale.withHeight(chartHeight);
    final maximum = scale.maximum;
    final minimum = scale.minimum;
    final y = scale.prepareYForFrame();
    // The grid and labels derive only from the visible verified price interval.
    final lowAxis = scale.axisValue(minimum), highAxis = scale.axisValue(maximum);
    final desiredIntervals = ChartAxisTicks.mobileIntervals(
      chartHeight, panel.axisTextSize.toDouble());
    final step = ChartAxisTicks.interval(lowAxis, highAxis,
      desiredIntervals: desiredIntervals);
    final decimals = scale.usesRelativeScale ? math.max(2, ChartAxisTicks.decimals(step))
      : symbolSettings.digitsForTickStep(ChartAxisTicks.decimals(step));
    final ticks = ChartAxisTicks.forScale(scale,
      desiredIntervals: desiredIntervals).toList(growable: false);
    // Draw the price grid now, but defer ordinary labels until the
    // crosshair, latest quote, indicators and drawing badges reserve space.
    for (final tick in ticks) {
      final py = y(tick);
      if (panel.horizontalGridVisible && py.isFinite && py >= 0 && py < chartHeight) {
        _configuredLine(canvas, Offset(0, py), Offset(axis, py),
          Color(panel.resolvedGrid(panel.horizontalGridColor,dark)), panel.horizontalGridStroke, .55);
      }
    }
    final sourceTimeMarks = ChartSourceTimeGrid.verified(viewport: viewport,
      plotWidth: axis, candleCount: candles.length, timestamps: timestamps);
    if (panel.verticalGridVisible) {
      for (final mark in sourceTimeMarks) {
        final x = mark.x;
        _configuredLine(canvas, Offset(x, 0), Offset(x, chartHeight),
          Color(panel.resolvedGrid(panel.verticalGridColor,dark)), panel.verticalGridStroke, .55);
      }
    }
    if (replayActive && panel.watermarkMode == ChartWatermarkMode.replay &&
        Color(panel.watermarkColor).a > 0) {
      _text(canvas, 'Replay', Offset(axis * .38, chartHeight * .40),
        Color(panel.watermarkColor), 30, bold: true);
    }
    if (panel.scaleLineColor != 0x00000000) {
      canvas.drawLine(Offset(axis, 0), Offset(axis, chartHeight), Paint()
        ..color = Color(panel.scaleLineColor)
        ..strokeWidth = .75);
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, axis, chartHeight));
    if (volumeLabel case final label?) {
      final columns = ChartVolumeLayout.visible(
        sourceCandles: actualPriceCandles, viewport: viewport,
        displayedCount: candles.length, closedCount: closedVolumeCount,
        plotWidth: axis);
      if (columns.isNotEmpty && chartHeight >= 100) {
        final height = math.min(82.0, chartHeight * .17);
        final half = viewport.barWidth * .35;
        final rising = Paint()..color = Color(symbolSettings.bodyBull).withValues(alpha: .32);
        final falling = Paint()..color = Color(symbolSettings.bodyBear).withValues(alpha: .32);
        for (final column in columns) {
          if (column.fraction <= 0) continue;
          canvas.drawRect(Rect.fromLTRB(column.x-half, chartHeight-column.fraction*height,
            column.x+half, chartHeight), column.rising ? rising : falling);
        }
        _text(canvas, label, Offset(45, chartHeight-height-14), axisInk, 9, rtl: true);
      }
    }
    final positiveWick = Paint()
      ..color = Color(symbolSettings.wickBull)
      ..strokeWidth = 1.0;
    final negativeWick = Paint()
      ..color = Color(symbolSettings.wickBear)
      ..strokeWidth = 1.0;
    final positiveBody = Paint()..color = Color(symbolSettings.bodyBull);
    final negativeBody = Paint()..color = Color(symbolSettings.bodyBear);
    final positiveBorder = Paint()
      ..color = Color(symbolSettings.borderBull)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    final negativeBorder = Paint()
      ..color = Color(symbolSettings.borderBear)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    Paint projectionPaint(Paint original, double opacity) => Paint()
      ..color = original.color.withValues(alpha: original.color.a * opacity)
      ..strokeWidth = original.strokeWidth
      ..style = original.style;
    if (ChartSeriesRenderer.handles(kind)) {
      ChartSeriesRenderer.paint(canvas, kind, candles, viewport, scale,
        symbolSettings, axis, start, ending);
    } else for (var i = start; i < ending; i++) {
      final candle = candles[i];
      final projecting = i == rangeProjectionIndex;
      final rising = symbolSettings.colorByPreviousClose && i > 0
          ? candle.close >= candles[i - 1].close : candle.positive;
      final centerX = viewport.chartX(
        index: i, candleCount: candles.length, plotWidth: axis);
      if (centerX < -viewport.barWidth || centerX > axis + viewport.barWidth) continue;
      if (symbolSettings.wickVisible) {
        final wick = rising ? positiveWick : negativeWick;
        canvas.drawLine(Offset(centerX, y(candle.high)), Offset(centerX, y(candle.low)),
          projecting ? projectionPaint(wick, .62) : wick);
      }
      final openY = y(candle.open);
      final closeY = y(candle.close);
      final bodyRect = Rect.fromLTRB(
        centerX - viewport.barWidth * .34, math.min(openY, closeY),
        centerX + viewport.barWidth * .34, math.max(openY + 1, closeY + 1),
      );
      if (symbolSettings.bodyVisible) {
        final body = rising ? positiveBody : negativeBody;
        canvas.drawRect(bodyRect, projecting ? projectionPaint(body, .35) : body);
      }
      if (symbolSettings.borderVisible) {
        final border = rising ? positiveBorder : negativeBorder;
        canvas.drawRect(bodyRect, projecting ? projectionPaint(border, .72) : border);
      }
    }
    final overlaySeries=<(ChartOverlayPlot,List<double?>?)>[
      (ChartOverlayPlot.sma,smaValues),(ChartOverlayPlot.ema,emaValues),
      (ChartOverlayPlot.bollingerBasis,bollinger?.basis),(ChartOverlayPlot.bollingerUpper,bollinger?.upper),
      (ChartOverlayPlot.bollingerLower,bollinger?.lower),
      (ChartOverlayPlot.supertrendUp,supertrend?.up),(ChartOverlayPlot.supertrendDown,supertrend?.down),
    ];
    final bands=bollinger;
    if(bands!=null&&overlayAppearance.showBandFill){
      for(final run in overlayBandRuns(bands.upper,bands.lower,start,ending)){
        final upper=<Offset>[],lower=<Offset>[];
        for(final i in run){
          final x=viewport.chartX(index:i,candleCount:candles.length,plotWidth:axis);
          upper.add(Offset(x,y(bands.upper[i]!)));lower.add(Offset(x,y(bands.lower[i]!)));
        }
        if(upper.any((p)=>!p.isFinite)||lower.any((p)=>!p.isFinite))continue;
        final path=Path()..addPolygon([...upper,...lower.reversed],true);
        canvas.drawPath(path,Paint()..color=Color(overlayAppearance.color(ChartOverlayPlot.bollingerUpper)).withValues(alpha:.08));
      }
    }
    for(final (plot,values) in overlaySeries){
      if(values==null||values.length!=candles.length||!overlayAppearance.visible(plot))continue;
      final path=Path();
      var started=false;
      for(var i=start;i<ending;i++){
        final value=values[i];
        if(value==null||!value.isFinite){started=false;continue;}
        final x=viewport.chartX(index:i,candleCount:candles.length,plotWidth:axis);
        final py=y(value);
        if(!x.isFinite||!py.isFinite){started=false;continue;}
        if(started){path.lineTo(x,py);}else{path.moveTo(x,py);started=true;}
      }
      canvas.drawPath(path,Paint()..color=Color(overlayAppearance.color(plot))
        ..strokeWidth=overlayAppearance.width(plot)..style=PaintingStyle.stroke);
    }
    for (var index = 0; index < levels.length; index++) {
      final levelY = y(levels[index]);
      final marker = Paint()..color = TradeColors.blue.withValues(alpha: .8)
        ..strokeWidth = selectedLine == index ? 2.4 : 1;
      canvas.drawLine(Offset(0, levelY), Offset(axis, levelY), marker);
    }
    for (var index = 0; index < patterns.length; index++) {
      final drawing = patterns[index];
      // Replay is strictly prefix-only: drawings ending in the future stay
      // invisible, even if their coordinates were created in analysis mode.
      if (!drawing.renderedAt(candles.length)) continue;
      final x1 = viewport.chartX(index: drawing.start.index,
          candleCount: candles.length, plotWidth: axis);
      final x2 = viewport.chartX(index: drawing.end.index,
          candleCount: candles.length, plotWidth: axis);
      final y1 = y(drawing.start.price);
      final y2 = y(drawing.end.price);
      final color = Color(drawing.colorValue);
      final selected = selectedPattern == index;
      final drawingPaint = Paint()
        ..color = color.withValues(alpha:color.a*drawing.strokeOpacity)
        ..strokeWidth = drawing.strokeWidth + (selected ? 1 : 0)
        ..strokeCap = drawing.strokeStyle==ChartStrokeStyle.dotted?StrokeCap.round:StrokeCap.butt
        ..style = PaintingStyle.stroke;
      void paintStrokes(Iterable<ChartStroke> strokes){
        for(final stroke in ChartLineGeometry.styledStrokes(strokes,drawing.strokeStyle,drawing.strokeWidth)){
          canvas.drawLine(stroke.start,stroke.end,drawingPaint);
        }
      }
      if (drawing.tool.fibonacciTool) {
        final extension = drawing.tool == ChartDrawingTool.fibonacciExtension;
        final offset = drawing.offsetAnchor;
        final fromX = extension && offset != null ? viewport.chartX(index: offset.index,
          candleCount: candles.length, plotWidth: axis) : math.min(x1, x2);
        if (extension && offset != null) {
          final ox = viewport.chartX(index: offset.index, candleCount: candles.length, plotWidth: axis);
          final bounds=Rect.fromLTWH(0,0,axis,chartHeight);
          paintStrokes([
            ...ChartLineGeometry.strokes(tool:ChartDrawingTool.trendLine,start:Offset(x1,y1),end:Offset(x2,y2),bounds:bounds),
            ...ChartLineGeometry.strokes(tool:ChartDrawingTool.trendLine,start:Offset(x2,y2),end:Offset(ox,y(offset.price)),bounds:bounds),
          ]);
        }
        final endX=extension&&offset!=null?fromX+(x2-x1).abs():math.max(x1,x2);
        final (left,right)=drawing.fibSettings.bounds(fromX,endX,axis);
        final clippedLeft=math.max(0.0,left),clippedRight=math.min(axis,right);
        if(clippedLeft<=clippedRight)for (final ratio in drawing.ratios) {
          final price = drawing.fibonacciPrice(ratio);
          final levelY = y(price);
          if(!levelY.isFinite||levelY<0||levelY>chartHeight)continue;
          paintStrokes([(start:Offset(clippedLeft,levelY),end:Offset(clippedRight,levelY))]);
          if (drawing.showLabels) {
            _text(canvas, '${(ratio * 100).toStringAsFixed(1)}% ${price.toStringAsFixed(decimals)}',
                Offset(clippedLeft + 5, levelY - 13), color, 10);
          }
        }
      } else {
        final offsetAnchor = drawing.offsetAnchor;
        final offset = offsetAnchor == null ? null : Offset(
          viewport.chartX(index: offsetAnchor.index,
              candleCount: candles.length, plotWidth: axis),
          y(offsetAnchor.price),
        );
        final strokes = ChartLineGeometry.strokes(
          tool: drawing.tool,
          pitchforkSettings:drawing.pitchforkSettings,
          channelSettings:drawing.channelSettings,
          timeZoneSettings:drawing.timeZoneSettings,
          resistanceSettings:drawing.resistanceSettings,
          start: Offset(x1, y1),
          end: Offset(x2, y2),
          offset: offset,
          bounds: Rect.fromLTWH(0, 0, axis, chartHeight),
        );
        if(offset!=null&&drawing.channelSettings.fill){
          final fill=ChartLineGeometry.channelFill(tool:drawing.tool,start:Offset(x1,y1),
            end:Offset(x2,y2),offset:offset,bounds:Rect.fromLTWH(0,0,axis,chartHeight),
            settings:drawing.channelSettings);
          if(fill.isNotEmpty)canvas.drawPath(Path()..addPolygon(fill,true),
            Paint()..color=Color(drawing.channelSettings.fillColor??drawing.colorValue)
              .withValues(alpha:drawing.channelSettings.fillOpacity));
        }
        if(drawing.tool.timeProjectionTool){
          for(final rect in ChartLineGeometry.timeZoneFill(Offset(x1,y1),Offset(x2,y2),
            Rect.fromLTWH(0,0,axis,chartHeight),drawing.timeZoneSettings,
            tool:drawing.tool,origin:offset)){
            canvas.drawRect(rect,Paint()..color=color.withValues(alpha:drawing.timeZoneSettings.opacity));
          }
        }
        paintStrokes(strokes);
        if(drawing.tool.resistanceTool&&drawing.showLabels){
          final settings=drawing.resistanceSettings;
          final a=settings.reverse?Offset(x2,y2):Offset(x1,y1);
          final b=settings.reverse?Offset(x1,y1):Offset(x2,y2);
          final delta=b-a;
          void ratioLabel(double ratio,Offset at){
            if(!at.isFinite||at.dx<0||at.dx>axis-24||at.dy<12||at.dy>chartHeight)return;
            _axisText(canvas,'${(ratio*100).toStringAsFixed(1)}%',at+const Offset(2,-12),color,9,math.max(1,axis-at.dx-2));
          }
          for(final ratio in settings.levels){
            ratioLabel(ratio,drawing.tool==ChartDrawingTool.fibResistanceFan?
              a+Offset(delta.dx,delta.dy*ratio):drawing.tool==ChartDrawingTool.fibCircles?
              a+delta/2+Offset(0,delta.dy.abs()*ratio/2):b-delta*ratio);
          }
          if(drawing.tool==ChartDrawingTool.fibResistanceFan){
            for(final ratio in settings.timeLevels.where((v)=>v!=1||!settings.levels.contains(1))){
              ratioLabel(ratio,a+Offset(delta.dx*ratio,delta.dy));
            }
          }
        }
        if (drawing.tool.timeProjectionTool && drawing.showLabels) {
          for (final mark in ChartLineGeometry.timeZoneMarks(Offset(x1,y1),Offset(x2,y2),drawing.timeZoneSettings,
            tool:drawing.tool,origin:offset)) {
            final tx=mark.x,ratio=mark.ratio;
            if (tx < 0 || tx > axis - 18) continue;
            final label=ratio==ratio.roundToDouble()?ratio.toInt().toString():ratio.toString();
            _axisText(canvas,label,Offset(tx+3,20),color,10,math.max(1,axis-tx-3));
          }
        }
        if (drawing.tool == ChartDrawingTool.fibonacciChannel &&
            drawing.showLabels && offset != null) {
          final displacement=ChartLineGeometry.channelDisplacement(Offset(x1,y1),Offset(x2,y2),offset);
          for (final ratio in drawing.channelSettings.ratiosFor(drawing.tool)) {
            final labelPoint = Offset(x1, y1) + displacement * ratio;
            if (labelPoint.dx < 0 || labelPoint.dx > axis - 25 ||
                labelPoint.dy < 14 || labelPoint.dy > chartHeight) continue;
            _text(canvas, '${(ratio * 100).toStringAsFixed(1)}%',
              labelPoint + const Offset(3, -14), color, 9);
          }
        }
        if(drawing.tool==ChartDrawingTool.trendAngle&&drawing.showLabels){
          final angle=ChartLineGeometry.trendAngle(Offset(x1,y1),Offset(x2,y2));
          if(angle!=null){
            final lx=math.max(4.0,math.min(x1,x2));
            final ly=math.max(2.0,math.min(y1,y2)-17);
            if(lx<axis-4)_axisText(canvas,'${angle.toStringAsFixed(1)}°',
              Offset(lx,ly),color,11,math.max(1,axis-lx-4));
          }
        }
        if (drawing.tool == ChartDrawingTool.infoLine && drawing.showLabels) {
          final percent = drawing.percentChange;
          final label = '${drawing.priceChange >= 0 ? "+" : ""}${_price(drawing.priceChange, decimals)}'
            '${percent == null ? "" : " (${percent.toStringAsFixed(2)}%)"} · ${drawing.barsBetween} bars';
          final lx = math.max(4.0, math.min(x1, x2));
          final ly = math.max(2.0, math.min(y1, y2) - 17);
          _axisText(canvas, label, Offset(lx, ly), color, 10, math.max(1, axis - lx - 4));
        }
      }
      if (selected) {
        final handle = Paint()..color = color;
        canvas.drawCircle(Offset(x1, y1), 4.2, handle);
        if (!drawing.tool.oneAnchor) {
          canvas.drawCircle(Offset(x2, y2), 4.2, handle);
        }
        final offsetAnchor = drawing.offsetAnchor;
        if (offsetAnchor != null) {
          canvas.drawCircle(Offset(
            viewport.chartX(index: offsetAnchor.index,
                candleCount: candles.length, plotWidth: axis),
            y(offsetAnchor.price)), 4.2, handle);
        }
      }
    }
    _paintShortPositions(canvas, scale, axis, candles.length, decimals);
    canvas.restore();
    // Bookmark guides are visual only and cannot expand the price domain.
    // Keep a compact bottom marker; avoid the time ruler and price labels.
    if(!replayActive&&!rangeMode&&bookmarkMarks.isNotEmpty){
      final ink=dark?const Color(0xFF64B5F6):const Color(0xFF2962FF);
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0,0,axis,chartHeight));
      var lastLabelRight=-1.0;
      for(final mark in bookmarkMarks){
        final x=viewport.chartX(index:mark.index,candleCount:candles.length,plotWidth:axis);
        if(!x.isFinite||x<0||x>axis)continue;
        _configuredLine(canvas,Offset(x,0),Offset(x,chartHeight),
          ink.withValues(alpha:.45),ChartGridStroke.dashed,.8);
        final marker=Path()..moveTo(x-4,chartHeight-10)..lineTo(x+4,chartHeight-10)
          ..lineTo(x+4,chartHeight-2)..lineTo(x,chartHeight-5)
          ..lineTo(x-4,chartHeight-2)..close();
        canvas.drawPath(marker,Paint()..color=ink);
        final left=(x+6).clamp(0.0,axis).toDouble();
        final labelWidth=math.min(90.0,axis-left);
        if(labelWidth<30||left<lastLabelRight)continue;
        final text=TextPainter(text:TextSpan(text:mark.name,
          style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),
          textDirection:TextDirection.ltr,maxLines:1,ellipsis:'…')
          ..layout(maxWidth:labelWidth);
        text.paint(canvas,Offset(left,chartHeight-15));
        lastLabelRight=left+text.width+6;
        text.dispose();
      }
      canvas.restore();
    }
    // All axis annotations are sourced from broker/market history already in
    // memory. Toggling settings never requests an additional OHLC candle.
    final occupiedAxis = ChartPriceLabelReservations(chartHeight);
    if (crosshair != null) {
      occupiedAxis.reserve(crosshair!.dy.clamp(0.0, chartHeight).toDouble(), 18);
    }
    void annotate(double price, Color color, ChartPriceLabelMode mode) {
      if (mode == ChartPriceLabelMode.hidden || !price.isFinite) return;
      final py = y(price);
      final top = occupiedAxis.reserve(py, 22,
        allowOverlap: !scaleSettings.avoidOverlappingLabels);
      if (top == null) return;
      if (mode == ChartPriceLabelMode.valueAndLine) {
        canvas.drawLine(Offset(0, py), Offset(axis, py),
          Paint()..color = color.withValues(alpha: .75)..strokeWidth = .7);
      }
      canvas.drawRect(Rect.fromLTWH(axis, top, 61, 22),
        Paint()..color = color);
      _axisText(canvas, scale.axisLabel(price, decimals), Offset(axis + 3, top + 4),
        Colors.white, math.max(9, panel.axisTextSize - 2).toDouble(), 55);
    }
    // Keep the last-close price authoritative. A second line, when shown,
    // counts to the current UTC interval boundary, never a fabricated price.
    final lastClose = candles.last.close;
    final lastY = y(lastClose);
    if (scaleSettings.symbolLabel != ChartPriceLabelMode.hidden &&
        lastY >= 0 && lastY <= chartHeight) {
      final barClose = barCloseClock?.label;
      final tagHeight = barClose == null ? 30.0 : 44.0;
      final tagY = occupiedAxis.reserve(lastY, tagHeight,
        allowOverlap: !scaleSettings.avoidOverlappingLabels);
      final lastColor = candles.last.positive
          ? Color(scaleSettings.symbolLabelColor)
          : Color(scaleSettings.symbolNegativeColor);
      if (scaleSettings.symbolLabel == ChartPriceLabelMode.valueAndLine) {
        final marker = Paint()..color = lastColor..strokeWidth = .9;
        for (var x = 0.0; x < axis; x += 6) {
          canvas.drawLine(Offset(x, lastY),
              Offset(math.min(axis, x + 2.2), lastY), marker);
        }
      }
      if (tagY != null) {
        canvas.drawRect(Rect.fromLTWH(axis, tagY, 61, tagHeight),
          Paint()..color = lastColor);
        _axisText(canvas, scale.axisLabel(lastClose, decimals),
          Offset(axis + 3, tagY + 7), Colors.white,
          panel.axisTextSize.toDouble(), 55);
        if (barClose != null) {
          _axisText(canvas, barClose, Offset(axis + 3, tagY + 26),
            Colors.white, 9, 55);
        }
      }
    }
    if (previousSessionClose != null) {
      annotate(previousSessionClose!, Color(scaleSettings.previousCloseColor),
        scaleSettings.previousClose);
    }
    if (scaleSettings.highLow != ChartPriceLabelMode.hidden) {
      final (visibleStart, visibleEnd) = viewport.visibleIndices(
        plotWidth: axis, candleCount: actualPriceCandles.length, overdraw: 0);
      final extremes = ChartAxisSourceLabels.visibleHighLow(
        actualPriceCandles, visibleStart, visibleEnd);
      if (extremes != null) {
        annotate(extremes.$1, Color(scaleSettings.highColor), scaleSettings.highLow);
        annotate(extremes.$2, Color(scaleSettings.lowColor), scaleSettings.highLow);
      }
    }
    for(final (plot,values) in overlaySeries){
      if(!overlayAppearance.visible(plot)||values==null||values.isEmpty)continue;
      final value=values.last;
      if(value!=null)annotate(value,Color(overlayAppearance.color(plot)),scaleSettings.indicatorLabels);
    }
    // Only a fresh verified quote received by an existing market request.
    // Replay does not display contemporary BID/ASK over historical candles.
    if (!replayActive && sourceQuote != null &&
        scaleSettings.bidAsk != ChartPriceLabelMode.hidden) {
      annotate(sourceQuote!.ask, Color(scaleSettings.askColor),
        scaleSettings.bidAsk);
      annotate(sourceQuote!.bid, Color(scaleSettings.bidColor),
        scaleSettings.bidAsk);
    }
    for (var i = 0; i < shortPositions.length; i++) {
      final item = shortPositions[i];
      if (!item.renderedAt(candles.length)) continue;
      annotate(item.stop, TradeColors.shortLabelRed, ChartPriceLabelMode.value);
      annotate(item.target, TradeColors.shortLabelBlue, ChartPriceLabelMode.value);
    }
    // Alert guides do not change the autoscale or the drawing workspace.
    // Render only in-range active targets, and reserve axis badge space
    // after the current-price/crosshair and other market annotations.
    const alertInk = Color(0xFFB45309);
    for (final price in alertLevels) {
      if (!price.isFinite || price < minimum || price > maximum) continue;
      final py = y(price);
      if (!py.isFinite || py < 0 || py > chartHeight) continue;
      _configuredLine(canvas, Offset(0, py), Offset(axis, py),
        alertInk, ChartGridStroke.dashed, .85);
      final at = occupiedAxis.reserve(py, 20);
      if (at == null) continue;
      canvas.drawRect(Rect.fromLTWH(axis, at, 61, 20), Paint()..color = alertInk);
      _axisText(canvas, scale.axisLabel(price, decimals),
        Offset(axis + 3, at + 3), Colors.white, 11, 55);
    }
    final tickHeight = math.max(16.0, panel.axisTextSize + 4.0);
    final tickMarks = <({double y, double price, bool major})>[];
    for (final tick in ticks) {
      final py = y(tick);
      if (!py.isFinite || py < tickHeight / 2 || py > chartHeight - tickHeight / 2) continue;
      final normalized = scale.axisValue(tick) / (step * 5);
      final major = normalized.isFinite &&
        (normalized - normalized.round()).abs() < 0.000001;
      tickMarks.add((y: py, price: tick, major: major));
    }
    for (final major in [true, false]) {
      for (final mark in tickMarks) {
        if (mark.major != major) continue;
        final top = occupiedAxis.reserve(mark.y, tickHeight);
        if (top == null) continue;
        _axisText(canvas, scale.axisLabel(mark.price, decimals),
          Offset(axis + 6, top + (tickHeight - panel.axisTextSize) / 2),
          axisInk, panel.axisTextSize.toDouble(), 53, bold: major);
      }
    }
    if (crosshair != null) {
      final selected = ChartCrosshairSnap.resolve(
        viewport: viewport, touchX: crosshair!.dx, plotWidth: axis,
        candleCount: candles.length);
      final location = Offset(selected.x,
        crosshair!.dy.clamp(0, chartHeight).toDouble());
      _configuredLine(canvas, Offset(location.dx, 0),
        Offset(location.dx, chartHeight), Color(panel.crosshairColor),
        panel.crosshairStroke, 1);
      _configuredLine(canvas, Offset(0, location.dy),
        Offset(axis, location.dy), Color(panel.crosshairColor),
        panel.crosshairStroke, 1);
      final crossPrice = scale.price(location.dy);
      final markerY = (location.dy - 9).clamp(0, chartHeight - 18).toDouble();
      canvas.drawRect(Rect.fromLTWH(axis, markerY, 61, 18),
          Paint()..color = TradeColors.blue);
      _axisText(canvas, scale.axisLabel(crossPrice, decimals),
          Offset(axis + 3, markerY + 2), Colors.white, 10, 55);
    }
    if (crosshair == null && studyCrosshairX != null) {
      final selected = ChartCrosshairSnap.resolve(viewport: viewport,
        touchX: studyCrosshairX!, plotWidth: axis, candleCount: candles.length);
      _configuredLine(canvas, Offset(selected.x, 0),
        Offset(selected.x, chartHeight), Color(panel.crosshairColor),
        panel.crosshairStroke, 1);
    }
    if (showTimeRuler) {
      canvas.save();
      canvas.translate(0, chartHeight);
      ChartTimeRulerPainter(
        viewport: viewport, candleCount: candles.length, timestamps: timestamps,
        timeframe: timeframe, rangeMode: rangeMode, panel: panel,
        scaleSettings: scaleSettings, symbolSettings: symbolSettings,
        dark: dark, crosshairX: crosshair?.dx ?? studyCrosshairX,
      ).paint(canvas, Size(size.width, ChartTimeRulerPainter.height));
      canvas.restore();
    }
  }

  static void _axisText(Canvas canvas, String value, Offset offset,
      Color color, double size, double width, {bool bold = false}) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], fontSize: size, color: color,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
      textDirection: TextDirection.ltr, maxLines: 1,
    )..layout();
    if (painter.width > 0) {
      canvas.save();
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(math.min(1.0, width / painter.width), 1.0);
      painter.paint(canvas, Offset.zero);
      canvas.restore();
    }
    painter.dispose();
  }

  static void _text(Canvas canvas, String value, Offset offset, Color color,
      double size, {bool bold = false, bool rtl = false}) {
    final painter = TextPainter(
      text: TextSpan(text: value,
          style: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], fontSize: size, color: color,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(canvas, offset);
    painter.dispose();
  }

  void _paintShortPositions(Canvas canvas, ChartPriceScale scale,
      double axis, int count, int decimals) {
    for (var i = 0; i < shortPositions.length; i++) {
      final item = shortPositions[i];
      if (!item.renderedAt(count)) continue;
      final x1 = viewport.chartX(index: item.startIndex,
          candleCount: count, plotWidth: axis);
      final x2 = viewport.chartX(index: item.endIndex,
          candleCount: count, plotWidth: axis);
      final left = math.min(x1, x2);
      final right = math.max(x1, x2);
      final yStop = scale.y(item.stop);
      final yEntry = scale.y(item.entry);
      final yTarget = scale.y(item.target);
      if (right < 0 || left > axis) continue;
      canvas.drawRect(Rect.fromLTRB(left, math.min(yStop, yEntry), right, math.max(yStop, yEntry)),
        Paint()..color = TradeColors.shortStopFill.withValues(alpha: .75));
      canvas.drawRect(Rect.fromLTRB(left, math.min(yEntry, yTarget), right, math.max(yEntry, yTarget)),
        Paint()..color = TradeColors.shortTargetFill.withValues(alpha: .75));
      canvas.drawLine(Offset(left, yEntry), Offset(right, yEntry),
          Paint()..color = TradeColors.shortHandle..strokeWidth = 1.4);
      if (selectedShort == i) {
        final outline = Paint()
          ..color = TradeColors.shortHandle
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
        canvas.drawRect(Rect.fromLTRB(left, math.min(yStop, yTarget), right, math.max(yStop, yTarget)), outline);
        for (final handle in <(Offset, bool)>[
          (Offset(left, yStop), false),
          (Offset(left, yEntry), true),
          (Offset(right, yEntry), false),
          (Offset(left, yTarget), false),
        ]) {
          canvas.drawRRect(RRect.fromRectAndRadius(
              Rect.fromCenter(center: handle.$1, width: 20, height: 20),
              Radius.circular(handle.$2 ? 10 : 5)),
              Paint()..color = Colors.white);
          canvas.drawRRect(RRect.fromRectAndRadius(
              Rect.fromCenter(center: handle.$1, width: 20, height: 20),
              Radius.circular(handle.$2 ? 10 : 5)),
              Paint()..color = TradeColors.shortHandle
                ..style = PaintingStyle.stroke..strokeWidth = 3);
        }
      }
      if (selectedShort != i || !showShortLabels) continue;
      final risk = _price(item.risk, decimals);
      final reward = _price(item.reward, decimals);
      _shortPill(canvas,
          'الإيقاف: \u2066$risk\u2069 (\u2066${item.riskPercent.toStringAsFixed(3)}%\u2069)',
          Offset(axis - 8, yStop < yEntry ? yStop - 39 : yStop + 19), TradeColors.shortLabelRed,
          axis, scale.height);
      _shortPill(canvas,
          'العائد المحتمل: \u2066$reward\u2069   نسبة العائد/المخاطرة: '
          '\u2066${item.rewardRisk.toStringAsFixed(2)}\u2069',
          Offset(axis - 8, yEntry + 20), TradeColors.shortLabelBlue,
          axis, scale.height,
          twoLines: true);
      _shortPill(canvas,
          'الهدف: \u2066$reward\u2069 (\u2066${item.rewardPercent.toStringAsFixed(3)}%\u2069)',
          Offset(axis - 8, yTarget < yEntry ? yTarget - 39 : yTarget + 19), TradeColors.shortLabelBlue,
          axis, scale.height);
    }
  }

  static void _shortPill(Canvas canvas, String value, Offset location,
      Color fill, double axis, double chartHeight, {bool twoLines = false}) {
    final span = TextSpan(text: value, style: const TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], 
      fontSize: 11, color: Colors.white, height: 1.18));
    final painter = TextPainter(
      text: span, textDirection: TextDirection.rtl,
      textAlign: TextAlign.center,
      maxLines: twoLines ? 2 : 1,
    )..layout(maxWidth: math.max(40, axis - 16));
    final rectWidth = painter.width + 12;
    final left = (location.dx - rectWidth + 10)
        .clamp(3.0, math.max(3.0, axis - rectWidth - 3)).toDouble();
    final top = location.dy.clamp(1.0,
        math.max(1.0, chartHeight - painter.height - 9)).toDouble();
    canvas.drawRRect(RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, rectWidth, painter.height + 8),
      const Radius.circular(4)), Paint()..color = fill);
    painter.paint(canvas, Offset(left + 6, top + 4));
    painter.dispose();
  }

  static void _configuredLine(Canvas canvas, Offset from, Offset to,
    Color color, ChartGridStroke stroke, double width) {
    final paint = Paint()..color = color..strokeWidth = width;
    if (stroke == ChartGridStroke.solid) {
      canvas.drawLine(from, to, paint);
      return;
    }
    final delta = to - from;
    final distance = delta.distance;
    if (distance < .01) return;
    final direction = delta / distance;
    for (var at = 0.0; at < distance; at += 8) {
      canvas.drawLine(from + direction * at,
        from + direction * math.min(at + 4, distance), paint);
    }
  }

  static String _price(double value, int digits) =>
      ChartPriceTextFormatter.price(value, digits);

  @override
  bool shouldRepaint(covariant _CandleChartPainter old) =>
      old.candles != candles || old.timestamps != timestamps || old.kind != kind ||
      old.dark != dark || old.viewport != viewport ||
      old.timeframe != timeframe || old.rangeMode != rangeMode ||
      old.rangeProjectionIndex != rangeProjectionIndex ||
      old.showTimeRuler != showTimeRuler ||
      old.panel != panel ||
      old.scaleSettings != scaleSettings ||
      old.symbolSettings != symbolSettings ||
      old.actualPriceCandles != actualPriceCandles ||
      old.previousSessionClose != previousSessionClose ||
      old.sourceQuote != sourceQuote ||
      old.replayActive != replayActive || old.barCloseClock != barCloseClock ||
      old.volumeLabel != volumeLabel || old.closedVolumeCount != closedVolumeCount ||
      old.crosshair != crosshair || old.studyCrosshairX != studyCrosshairX ||
      !identical(old.smaValues, smaValues) ||
      !identical(old.emaValues, emaValues) ||
      !identical(old.supertrend, supertrend) || !identical(old.bollinger, bollinger) ||
      old.overlayAppearance!=overlayAppearance ||
      old.priceScale.minimum != priceScale.minimum || old.priceScale.maximum != priceScale.maximum ||
      old.priceScale.height != priceScale.height || old.priceScale.inverted != priceScale.inverted ||
      old.priceScale.logarithmic != priceScale.logarithmic ||
      old.priceScale.referenceMode != priceScale.referenceMode || old.priceScale.referencePrice != priceScale.referencePrice ||
      !listEquals(old.levels, levels) ||
      !listEquals(old.alertLevels, alertLevels) ||
      !listEquals(old.bookmarkMarks, bookmarkMarks) ||
      !listEquals(old.patterns, patterns) ||
      !listEquals(old.shortPositions, shortPositions) ||
      old.selectedLine != selectedLine || old.selectedPattern != selectedPattern ||
      old.selectedShort != selectedShort || old.showShortLabels != showShortLabels;
}

enum _ChartDateDestination {
  day(), minute(), range(), replayStart(),
  halfHour(Duration(minutes: 30), 'آخر 30 دقيقة'),
  fourHours(Duration(hours: 4), 'آخر 4 ساعات'),
  dayWindow(Duration(days: 1), 'آخر 24 ساعة'),
  fiveDays(Duration(days: 5), 'آخر 5 أيام');

  const _ChartDateDestination([this.duration, this.label]);
  final Duration? duration;
  final String? label;
}

const _chartInvalidTime = 'اكتب تاريخًا ووقتًا صالحين كما في المثال.';

({DateTime? instant, String? error}) _readChartInputMinute(
    String raw, ChartTimeZone zone) {
  final fields = ChartNavigation.parseUtcMinute(raw);
  if (fields == null) return (instant: null, error: _chartInvalidTime);
  final candidates = zone.utcCandidatesForWallMinute(fields);
  return switch (candidates.length) {
    0 => (instant: null, error: 'هذا الوقت غير موجود في هذا التوقيت. جرّب UTC.'),
    1 => (instant: candidates.single, error: null),
    _ => (instant: null, error: 'هذا الوقت يتكرر في هذا التوقيت. استخدم UTC لتحديد الشمعة.'),
  };
}

class _ChartInputClock extends StatelessWidget {
  const _ChartInputClock({required this.chartZone, required this.useChartZone,
    required this.onChanged});
  final ChartTimeZone chartZone;
  final bool useChartZone;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    if (chartZone == ChartTimeZone.utc) return const SizedBox.shrink();
    return TextButton(
      key: const Key('chart-input-clock'),
      onPressed: onChanged,
      child: Text(useChartZone
        ? 'إدخال الوقت: ${chartZone.nameArabic} · بدّل إلى UTC'
        : 'إدخال الوقت: UTC · استخدم ${chartZone.nameArabic}',
        textAlign: TextAlign.center),
    );
  }
}

class _ChartMinuteDialog extends StatefulWidget {
  const _ChartMinuteDialog({required this.chartZone});
  final ChartTimeZone chartZone;

  @override
  State<_ChartMinuteDialog> createState() => _ChartMinuteDialogState();
}

class _ChartMinuteDialogState extends State<_ChartMinuteDialog> {
  final _input = TextEditingController();
  bool _useChartZone = false;
  String? _error;

  ChartTimeZone get _zone => _useChartZone ? widget.chartZone : ChartTimeZone.utc;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _apply() {
    final result = _readChartInputMinute(_input.text, _zone);
    if (result.instant == null) {
      setState(() => _error = result.error);
      return;
    }
    Navigator.pop(context, result.instant);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('تاريخ ووقت محدد (${_zone.nameArabic})'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      _ChartInputClock(chartZone: widget.chartZone, useChartZone: _useChartZone,
        onChanged: () => setState(() {
          _useChartZone = !_useChartZone;
          _error = null;
        })),
      TextField(key: const Key('chart-minute-input'), controller: _input,
        textDirection: TextDirection.ltr, textInputAction: TextInputAction.go,
        onSubmitted: (_) => _apply(),
        onChanged: (_) { if (_error != null) setState(() => _error = null); },
        decoration: InputDecoration(labelText: 'التاريخ والوقت',
          hintText: '2026-01-01 12:30', errorText: _error, errorMaxLines: 3)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(key: const Key('chart-minute-go'), onPressed: _apply,
        child: const Text('انتقال')),
    ],
  );
}

class _ChartDateRangeDialog extends StatefulWidget {
  const _ChartDateRangeDialog({required this.chartZone});
  final ChartTimeZone chartZone;

  @override
  State<_ChartDateRangeDialog> createState() => _ChartDateRangeDialogState();
}

class _ChartDateRangeDialogState extends State<_ChartDateRangeDialog> {
  final _start = TextEditingController();
  final _end = TextEditingController();
  bool _useChartZone = false;
  String? _error;

  ChartTimeZone get _zone => _useChartZone ? widget.chartZone : ChartTimeZone.utc;

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _apply() {
    final from = _readChartInputMinute(_start.text, _zone);
    final to = _readChartInputMinute(_end.text, _zone);
    final start = from.instant, end = to.instant;
    if (start == null || end == null || end.isBefore(start)) {
      final error = from.error ?? to.error;
      setState(() => _error = error == _chartInvalidTime
        ? 'اكتب التاريخ والوقت كما في المثال.'
        : error ?? 'وقت النهاية يجب ألا يسبق البداية.');
      return;
    }
    Navigator.pop(context, (start: start, end: end));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('نطاق مخصص (${_zone.nameArabic})'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('اكتب وقت البداية والنهاية ضمن الشموع المحمّلة.'),
      _ChartInputClock(chartZone: widget.chartZone, useChartZone: _useChartZone,
        onChanged: () => setState(() {
          _useChartZone = !_useChartZone;
          _error = null;
        })),
      TextField(key: const Key('chart-range-start'), controller: _start,
        textDirection: TextDirection.ltr, textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'من', hintText: '2026-01-01 12:00')),
      TextField(key: const Key('chart-range-end'), controller: _end,
        textDirection: TextDirection.ltr, onSubmitted: (_) => _apply(),
        decoration: const InputDecoration(labelText: 'إلى', hintText: '2026-01-01 12:30')),
      if (_error case final error?) Padding(padding: const EdgeInsets.only(top: 8),
        child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error))),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(key: const Key('chart-range-go'), onPressed: _apply,
        child: const Text('عرض النطاق')),
    ],
  );
}

/// The requested minute and actual candle can differ on sparse sessions.
class _ReplayStartTimeDialog extends StatefulWidget {
  const _ReplayStartTimeDialog({required this.timestamps,
    required this.offeredCount, required this.chartZone, required this.rangeMode,
    required this.closeAt, required this.blocked});
  final List<int> timestamps;
  final int offeredCount;
  final ChartTimeZone chartZone;
  final bool rangeMode;
  final String Function(int) closeAt;
  final bool Function(int) blocked;

  @override
  State<_ReplayStartTimeDialog> createState() => _ReplayStartTimeDialogState();
}

class _ReplayStartTimeDialogState extends State<_ReplayStartTimeDialog> {
  final _input = TextEditingController();
  int? _candidate;
  String? _error;

  bool _useChartZone = false;
  bool _snapped = false;
  ChartTimeZone get _zone => _useChartZone ? widget.chartZone : ChartTimeZone.utc;

  String _label(int index, {ChartTimeZone? zone, bool exact = false}) =>
    (zone ?? _zone).displayDate(widget.timestamps[index]).toIso8601String()
      .substring(0, exact && widget.rangeMode ? 23 : 16).replaceFirst('T', ' ');

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _preview(int? index, {String? error, bool snapped = false}) => setState(() {
    _candidate = null;
    _snapped = false;
    if (index == null) {
      _error = error ?? 'الوقت خارج الشموع الظاهرة المتاحة للاختيار.';
    } else if (widget.blocked(index)) {
      _error = _ChartScreenState._replayTradeCutoffWarning;
    } else {
      _candidate = index;
      _snapped = snapped;
      _error = null;
    }
  });

  void _previewTypedTime() {
    final result = _readChartInputMinute(_input.text, _zone);
    final instant = result.instant;
    if (instant == null) {
      _preview(null, error: result.error == _chartInvalidTime
        ? 'اكتب التاريخ والوقت كما في المثال.' : result.error);
      return;
    }
    final index = ChartNavigation.nearestLoadedIndex(
      widget.timestamps, widget.offeredCount, instant);
    final requestedMs = instant.millisecondsSinceEpoch;
    _preview(index, snapped: index != null &&
      widget.timestamps[index] ~/ 60000 != requestedMs ~/ 60000);
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    key: const Key('replay-time-dialog-evidence'),
    child: AlertDialog(
    scrollable: true,
    title: Text('بداية Replay بالتاريخ (${_zone.nameArabic})'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('تُعرض أقرب شمعة متاحة قبل تأكيد الاختيار.'),
      _ChartInputClock(chartZone: widget.chartZone, useChartZone: _useChartZone,
        onChanged: () => setState(() {
          _useChartZone = !_useChartZone;
          _input.clear();
          _candidate = null;
          _error = null;
        })),
      TextField(key: const Key('replay-time-input'), controller: _input,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: 'التاريخ والوقت', hintText: _label(0)),
        onChanged: (_) => setState(() { _candidate = null; _error = null; }),
        onSubmitted: (_) => _previewTypedTime()),
      Wrap(spacing: 8, children: [
        TextButton(key: const Key('replay-time-preview'), onPressed: _previewTypedTime,
          child: const Text('معاينة')),
        TextButton(key: const Key('replay-time-first'), onPressed: () {
          _input.text = _label(0);
          _preview(0);
        }, child: const Text('أقدم شمعة متاحة')),
      ]),
      if (_candidate case final index?) ...[
        if (_snapped) const Text('لا توجد شمعة في الدقيقة المدخلة. هذه أقرب شمعة متاحة.',
          key: Key('replay-time-snapped')),
        Text(_label(index, exact: true),
          key: const Key('replay-time-observed'), textDirection: TextDirection.ltr),
        if (_zone != ChartTimeZone.utc)
          Text('${_label(index, zone: ChartTimeZone.utc, exact: true)} UTC',
            key: const Key('replay-time-utc'), textDirection: TextDirection.ltr),
        Text('إغلاق الشمعة: ${widget.closeAt(index)}',
          key: const Key('replay-time-close'), textDirection: TextDirection.rtl),
      ],
      if (_error case final error?) Text(error,
        style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(key: const Key('replay-time-confirm'),
        onPressed: _candidate == null ? null : () => Navigator.pop(context, _candidate),
        child: const Text('اختيار الشمعة')),
    ],
  ));
}
