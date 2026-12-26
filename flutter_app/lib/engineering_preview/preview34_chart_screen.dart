import 'dart:async';
import '../chart/chart_price_alerts_page.dart';
import 'ep40_spot_alerts.dart';
import 'ep40_mtf_layout.dart';
import 'preview34_chart_research.dart';
import 'preview34_quant_local_research.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_workspace_deck.dart';
import 'preview34_quant_paper_desk.dart';
import '../paper/paper_desk_execution.dart' show deskPaperSymbols;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import '../data/binance_trade_range.dart';
import '../data/binance_trade_tpo_rest.dart';
import 'preview34_tpo_pilot.dart';
import 'preview34_paper_journal.dart';
import 'preview34_binance_range.dart';
import 'preview34_binance_footprint.dart';
import 'preview34_spot_depth.dart';
import 'preview34_spot_ticker_feed.dart' show PreviewTickerOpener, openPreviewTickerSocket;
import 'preview34_volume_candles.dart';

import '../chart/chart_type_sheet.dart' show ChartKind, ChartKindGlyphPainter;
import '../chart/chart_series_renderer.dart' show ChartPriceInput, ChartSeriesRenderer;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../data/tradelab_data.dart';
import '../paper/paper_journal_controller.dart';
import '../paper/paper_journal_store.dart';
import '../paper/paper_ledger.dart';
import '../paper/paper_order_sheet.dart';
import '../paper/paper_trade_service.dart';
import '../data/market_api.dart' show MarketBar;
import '../pine_runtime/pine_chart_adapter.dart' show PineChartCandle;
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_run_logs.dart';
import '../pine_runtime/pine_editor_diagnostic_lease.dart';
import '../pine_runtime/pine_embedded_index_report.dart';
import '../pine_runtime/pine_preview_diagnostics.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_workspace.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import '../pine_runtime/pine_strategy_editor.dart';
import 'preview_fixture.dart';
import 'preview34_session.dart';
import 'preview34_closed_candles.dart' show Preview34ClosedCandles, preview34Timeframes;
import 'preview34_closed_bar_replay.dart';
import 'preview34_timeframe_favorites.dart';
import 'preview34_chart_style_memory.dart';
import 'preview34_chart_interval_memory.dart';
import 'preview34_history_window.dart';
import 'preview34_history_jump.dart';
import 'preview34_public_history.dart';
import 'preview34_deep_replay.dart';
import 'preview34_ctrader.dart';
import 'preview_ctrader_foreground.dart';
import 'preview34_strategy_results.dart';
import 'preview34_broker_markers.dart';
import 'preview_operation_metrics.dart';
import 'preview_strategy_intake.dart';
import 'preview34_private_strategy_panel.dart';
import 'preview34_ui.dart';
import 'preview34_line_break_panel.dart';
import 'preview34_line_break_preferences.dart';
import 'preview34_point_figure_preferences.dart';
import 'preview34_kagi_preferences.dart';
import 'preview34_symbol_picker.dart';
import 'preview34_symbol_details.dart';
import 'preview34_market_compare.dart';
import 'preview34_quant_workspace.dart';
import 'preview34_quant_launcher.dart';
import 'preview34_quant_native_entry.dart';
import 'preview34_quant_native_report_store.dart';
import 'preview_deep_backtest.dart' show PreviewDeepReportAccess;
import 'preview34_quant_saved_runs.dart';
import 'preview34_full_replay_ipc.dart';
import 'preview34_full_replay_pane.dart';
import 'preview34_replay_transport.dart';
import 'preview34_indicator_library.dart';
import 'preview34_indicator_studies.dart';
import 'preview34_study_frame.dart';
import 'preview34_live_candles.dart' show Preview34LivePair;
import 'preview34_live_spot.dart';
import 'preview34_indicator_controls.dart';
import 'preview34_active_indicators.dart';

typedef PreviewMarketLoader = Future<PreviewFixture> Function(
  TradeSymbol,
  String,
);
typedef PreviewMarketHistoryLoader = Future<PreviewFixture> Function(
  TradeSymbol,
  String,
  int,
);
typedef PreviewStrategyEditor = Future<PineWorkspaceScript?> Function(
  BuildContext,
  PineWorkspaceSnapshot,
  PineWorkspaceScript?,
  PineDiagnostic?,
);

typedef PreviewQuoteCapabilityIssuer = Future<PreviewQuoteCapability?> Function(
  Preview34CTrader connection,
  TradeSymbol symbol,
);

/// One chart tab for candles, Pine overlays and causal Replay. Tools open
/// sheets on top of this same tab rather than another editor/chart stack.
class Preview34ChartScreen extends StatefulWidget {
  const Preview34ChartScreen({
    super.key,
    required this.active,
    required this.symbols,
    this.spotCatalog = const [],
    required this.onAccount,
    required this.onImmersive,
    this.loadMarket,
    this.alertClock = DateTime.now,
    this.loadRange,
    this.openDepth,
    this.loadTpo,
    this.cTrader,
    this.issueQuoteCapability,
    this.loadOlderMarket,
    this.openDeepReplay,
    this.openPine,
    this.editScript,
    this.importLocal,
    this.researchWorkspace,
    this.quantLauncher,
    this.paperQuoteProvider,
    this.paperJournalStore,
    this.frameFavoriteStore = const Preview34FrameFavoriteStore(),
    this.intervalMemoryStore,
  });

  final bool active;
  final PreviewQuantWorkspace? researchWorkspace;
  final PreviewQuantNativeLauncher? quantLauncher;
  final ValueNotifier<TradeSymbol?> symbols;
  final List<TradeSymbol> spotCatalog;
  final VoidCallback onAccount;
  final ValueChanged<bool> onImmersive;

  // Injected for deterministic host acceptance, never by the Android entrypoint.
  final PreviewMarketLoader? loadMarket;
  final DateTime Function() alertClock;
  final PreviewTickerOpener? openDepth;
  final Future<BinanceTradeRange> Function(TradeSymbol)? loadRange;
  final Preview34TpoLoader? loadTpo;
  final Preview34CTrader? cTrader;
  // Optional read-only capability port. It is separate from all OAuth tokens.
  final PreviewQuoteCapabilityIssuer? issueQuoteCapability;
  final PreviewMarketHistoryLoader? loadOlderMarket;
  final Preview34DeepReplayDriver Function(TradeSymbol, String)? openDeepReplay;
  final Future<Preview34PineSession> Function()? openPine;
  final PaperQuoteProvider? paperQuoteProvider;
  final PaperJournalStore? paperJournalStore;
  final Preview34FrameFavoriteStore frameFavoriteStore;
  final Preview34ChartIntervalStore? intervalMemoryStore;
  final PreviewStrategyEditor? editScript;
  final Future<PreviewFixture?> Function(PreviewPrivateStrategy)? importLocal;

  @override
  State<Preview34ChartScreen> createState() => _Preview34ChartState();
}

enum _PreviewMarketIssue {
  ctraderDisabled,
  ctraderUnavailable,
  ctraderTimeframe,
  binanceUnavailable,
}

final class _PrivatePreviewAttempt {
  bool evaluating = false;
}

final class _PreviewHistoryRequest {
  _PreviewHistoryRequest(this.automatic);
  final bool automatic;
}

class _Preview34ChartState extends State<Preview34ChartScreen>
    with WidgetsBindingObserver {
  final _api = Preview34ClosedCandles();
  final _metrics = PreviewOperationMetrics();
  PaperJournalController? _paperJournal;
  bool _paperOpening = false;
  TradeSymbol _symbol = tradeSymbols.firstWhere(
    (item) => item.code == 'BTCUSDT',
  );
  ChartKind _priceStyle = ChartKind.candles;
  double _baselineLevel = .5;
  final _priceInputs = <ChartKind, ChartPriceInput>{};
  ChartPriceInput get _priceInput => _priceInputs[_priceStyle] ?? ChartPriceInput.close;
  String _interval = '5m';
  PreviewFixture? _fixture;
  Preview34PineSession? _native;
  Future<Preview34PineSession>? _starting;
  PineWorkspaceSnapshot? _workspace;
  List<PineWorkspaceLane> _retainedLanes = const [];
  PineRunLogLease? _editorLogLease;
  PineEditorDiagnosticLease? _editorDiagnosticLease;

  void _retireEditorRunEvidence() {
    _editorLogLease?.retire();
    _editorDiagnosticLease?.retire();
  }
  List<PineWorkspaceLane> get _lanes => _retainedLanes;
  set _lanes(List<PineWorkspaceLane> next) {
    _retireEditorRunEvidence();
    _retainedLanes = next;
  }
  PineReplayPlayback? _replay;
  Preview34ClosedBarReplay? _replayPriceSource;
  bool _replayPriceOnly = false;
  Completer<void>? _indexCancel;
  _PrivatePreviewAttempt? _privatePreview;
  int _context = 0;
  int _calculation = 0;
  bool _fullSynthetic = false;
  Preview34DeepReplayDriver? _deepReplay;
  bool _loading = false;
  _PreviewHistoryRequest? _historyRequest;
  bool get _loadingHistory => _historyRequest != null;
  bool _historicalPage = false;
  int? _olderHistoryAttempted;
  bool _calculating = false;
  final _strategyCandleFocus = ValueNotifier<PineChartCandle?>(null);
  bool _saving = false;
  bool _immersive = false;
  bool _advancedRecording = false;
  int _presetRevision = 0;
  Preview34StudyHeight _studyHeight = Preview34StudyHeight.compact;
  double? _scrub;
  Timer? _playTimer;
  int _playSpeed = 1;
  bool _playing = false;
  String? _status;
  Completer<void>? _compareRetirement;
  Completer<void>? _rangeRequest;
  bool get _rangeLoading => _rangeRequest != null;
  _PreviewMarketIssue? _marketIssue;

  (Preview34CTrader, int, bool)? _ctraderReadState;
  final _spotAlerts = ep40SpotAlertBook();
  late final Future<void> _alertsReady = _spotAlerts.restore();

  bool get _spotAlertContext {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted && (state == null || state == AppLifecycleState.resumed) &&
        _mayUseSavedStyle && !_historicalPage && !_loadingHistory &&
        _resumeClose == null && _canKeepRawSpot(_fixture);
  }

  Ep40SpotCloses? _spotCloses() => !_spotAlertContext ? null
      : Ep40SpotCloses.read(_symbol, _interval, _fixture,
          widget.alertClock().millisecondsSinceEpoch);

  Future<void> _observeAlertCloses() async {
    if (!_spotAlertContext) return;
    final stamp = _context;
    final observed = _fixture;
    await _alertsReady;
    if (!mounted || !_current(stamp) || !identical(observed, _fixture) ||
        !_spotAlerts.hasActive('BINANCE:${_symbol.code}:$_interval')) return;
    final snapshot = _spotCloses();
    if (snapshot == null) return;
    final result = snapshot.observe(_spotAlerts);
    if (result.fired.isEmpty && result.paused == 0) return;
    final details = <String>[
      if (result.fired.isNotEmpty)
        previewLabel(context, 'تحقق ${result.fired.length} عند الإغلاق ${result.fired.first.triggeredPrice}',
            '${result.fired.length} triggered at close ${result.fired.first.triggeredPrice}'),
      if (result.paused > 0)
        previewLabel(context, 'توقف ${result.paused} لتعذر التحقق من الإغلاق السابق',
            '${result.paused} paused due to unverified previous closes'),
    ];
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      key: const Key('ep40-spot-alert-notice'),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 60),
      hitTestBehavior: HitTestBehavior.deferToChild,
      content: Text('${_symbol.code} · $_interval · ${details.join(' · ')}'),
    ));
  }

  Future<void> _openSpotAlerts() async {
    if (!_spotAlertContext) return;
    final stamp = _context;
    final scope = 'BINANCE:${_symbol.code}:$_interval';
    await _alertsReady;
    if (!mounted || !_current(stamp) || !_spotAlertContext) return;
    final symbol = _symbol.code;
    final interval = _interval;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (panel) => ChartPriceAlertsPage(
        book: _spotAlerts, scope: scope, symbol: symbol, timeframe: interval,
        english: Localizations.localeOf(panel).languageCode == 'en',
        baseline: () {
          if (!mounted || !_current(stamp)) return null;
          final current = _spotCloses();
          return current != null && current.scope == scope ? current.bars.last : null;
        },
      ),
    ));
  }

  void _ctraderChanged() {
    final connection = widget.cTrader;
    final next = connection == null
        ? null
        : (connection, connection.generation, connection.canRead);
    if (next == _ctraderReadState) return;
    _ctraderReadState = next;
    if (!mounted ||
        _symbol.source != TradeSource.ctrader ||
        _fixture?.script != null ||
        _fullSynthetic)
      return;
    if (widget.active) {
      unawaited(_market());
    } else {
      _context++;
      setState(() {
        _invalidate();
        _fixture = null;
        _loading = false;
        _historyRequest = null;
        _historicalPage = false;
        _olderHistoryAttempted = null;
        _marketIssue = _PreviewMarketIssue.ctraderDisabled;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.symbols.addListener(_chooseFromMarkets);
    _detachQuantLauncher = widget.quantLauncher?.attach(_openDirectQuant,
        openHistory: _openDirectQuantSavedRuns);
    if (widget.cTrader case final connection?) {
      _ctraderReadState = (connection, connection.generation, connection.canRead);
      connection.addListener(_ctraderChanged);
    }
    if (widget.active) unawaited(_market(restoreInterval: true));
  }

  @override
  void didUpdateWidget(covariant Preview34ChartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quantLauncher != widget.quantLauncher) {
      _quantRetirement?.value = true;
      _detachQuantLauncher?.call();
      _detachQuantLauncher = widget.quantLauncher?.attach(_openDirectQuant,
        openHistory: _openDirectQuantSavedRuns);
    }
    if (oldWidget.symbols != widget.symbols) {
      _marketSelectionEpoch++;
      oldWidget.symbols.removeListener(_chooseFromMarkets);
      widget.symbols.addListener(_chooseFromMarkets);
    }
    if (oldWidget.cTrader != widget.cTrader) {
      oldWidget.cTrader?.removeListener(_ctraderChanged);
      widget.cTrader?.addListener(_ctraderChanged);
      if (_symbol.source == TradeSource.ctrader &&
          _fixture?.script == null && !_fullSynthetic) {
        // Retire the preceding account's visible and pending bars before
        // painting the replacement controller's first frame.
        _context++;
        _invalidate();
        _fixture = null;
        _historyRequest = null;
        _historicalPage = false;
        _olderHistoryAttempted = null;
        _loading = widget.active && widget.cTrader?.canRead == true;
        _marketIssue = _loading ? null : _PreviewMarketIssue.ctraderDisabled;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctraderChanged();
      });
    }
    if (oldWidget.active && !widget.active) {
      _captureReplayBoundary();
      if (_resumeClose != null) _fixture = null;
      _marketSelectionEpoch++;
      _context++;
      _api.cancel();
      _invalidate();
      _loading = false;
      _historyRequest = null;
      _fullSynthetic = false;
    }
    if (!oldWidget.active && widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active || _loading) return;
        if (_fixture == null ||
            (_symbol.source == TradeSource.ctrader &&
                _fixture?.script == null)) {
          unawaited(_market(restoreInterval: _fixture == null));
        } else {
          unawaited(_evaluate());
        }
      });
    }
  }

  int _marketSelectionEpoch = 0;

  /// Only a currently admitted, read-only public candle workspace may survive
  /// tab navigation. Request epochs still retire every asynchronous operation.
  bool get _researchAvailable => !_saving && !_calculating && _canKeepRawSpot(_fixture) &&
      !_loading && _marketIssue == null && !_fullSynthetic &&
      _deepReplay == null && _privatePreview == null &&
      (_replay == null || (_scrub == null && _replay?.busy == false &&
        _replay?.failed == false && _replay?.frame != null &&
        _replay?.frame?.cursor == _replay?.requestedCursor));

  bool _canKeepRawSpot(PreviewFixture? fixture) {
    if (fixture == null || _symbol.source != TradeSource.binance ||
        fixture.symbol != 'BINANCE:${_symbol.code}' || fixture.script != null ||
        fixture.feeds.isNotEmpty || fixture.candles.isEmpty ||
        !fixture.candles.last.confirmed) return false;
    final minutes = preview34Timeframes[_interval];
    final frame = _interval == '1D' ? _interval : '$minutes';
    return minutes != null && (fixture.timeframe == frame ||
      (widget.loadMarket != null && fixture.timeframe == _interval));
  }

  void _chooseFromMarkets() {
    final requested = widget.symbols.value;
    if (requested == null) return;
    final selection = ++_marketSelectionEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active || selection != _marketSelectionEpoch) return;
      final sameSpot = requested.source == TradeSource.binance &&
          _symbol.source == requested.source && _symbol.code == requested.code &&
          _marketIssue == null && !_loading && !_fullSynthetic &&
          _deepReplay == null && _replay == null && _privatePreview == null &&
          _canKeepRawSpot(_fixture);
      if (!sameSpot) {
        unawaited(_selectSymbol(requested));
      } else if (requested.spotCatalogAdmitted &&
          (_symbol.spotPriceDigits != requested.spotPriceDigits ||
          _symbol.spotQuantityDigits != requested.spotQuantityDigits)) {
        // A newly admitted catalogue row may refine labels for this same
        // source. Do not refetch candles or reset the viewport just for that.
        setState(() => _symbol = requested);
      }
    });
    // The parent clears its notifier after each intent. Do not re-read the
    // value here, and don't dispatch multiple choices from the same frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  PineWorkspaceSnapshot? get _activeWorkspace {
    final privateScript = _fixture?.script;
    return privateScript == null
        ? _workspace
        : PineWorkspaceSnapshot([privateScript]);
  }

  bool _current(int revision) =>
      mounted && widget.active && revision == _context;

  void _retireRangeRequest() {
    final request = _rangeRequest;
    _rangeRequest = null;
    if (request != null && !request.isCompleted) request.complete();
  }

  void _cancelRangeRequest() {
    if (_rangeRequest == null) return;
    setState(() {
      _retireRangeRequest();
      _status = previewLabel(context, 'أُلغي جلب عينة الصفقات.',
        'Trade snapshot request canceled.');
    });
  }

  void _invalidate() {
    _clearLevels();
    final comparison = _compareRetirement;
    _compareRetirement = null;
    if (comparison != null && !comparison.isCompleted) comparison.complete();
    _retireRangeRequest();
    _historicalEventView = null;
    _binanceTradeView = null;
    _binanceTradeBand = null;
    _deepReplay = null;
    _calculation++;
    _calculating = false;
    _privatePreview = null;
    _native?.invalidate();
    _lanes = const [];
    _discardReplay();
    _cancelIndex();
  }

  // A rewind is visible as soon as the slider moves. A forward drag is
  // never permission to view candles beyond the last requested position.
  int _visibleReplayLimit(PineReplayPlayback lane) {
    final requested = lane.requestedCursor ?? 0;
    final preview = _scrub?.round();
    return preview != null && preview < requested ? preview : requested;
  }

  // Carry a UTC close, never an ordinal, through overlapping market loads.
  int? _resumeClose;
  bool _resumePriceOnly = false;
  bool _noReplayBar = false;

  void _captureReplayBoundary() {
    final lane = _replay;
    final fixture = _fixture;
    if (lane == null || fixture == null || fixture.script != null || _fullSynthetic) return;
    final requested = _visibleReplayLimit(lane);
    final rendered = lane.frame?.cursor ?? requested;
    final limit = requested < rendered ? requested : rendered;
    _resumeClose = limit > 0 && limit <= fixture.candles.length
        ? fixture.candles[limit - 1].closeUtcMs : -1;
    _resumePriceOnly = _replayPriceOnly;
  }

  void _discardReplay() {
    _stopPlaying();
    _replay?.dispose();
    _replay = null;
    _replayPriceSource = null;
    _replayPriceOnly = false;
    _scrub = null;
  }

  void _cancelIndex() {
    final token = _indexCancel;
    _indexCancel = null;
    if (token != null && !token.isCompleted) token.complete();
  }

  Map<String, int> _intervalsFor(TradeSymbol symbol) =>
      symbol.source == TradeSource.ctrader
          ? Preview34CTrader.fixedFrames
          : preview34Timeframes;

  Preview34ChartIntervalStore? get _intervalMemory =>
      widget.intervalMemoryStore ?? (widget.loadMarket == null
          ? const Preview34ChartIntervalStore() : null);

  Future<void> _selectSymbol(TradeSymbol symbol) => _market(
    requested: symbol,
    restoreInterval: _symbol.source != symbol.source || _symbol.code != symbol.code,
  );

  bool _rememberableFrame(PreviewFixture? fixture, TradeSymbol symbol, String frame) {
    if (fixture == null || symbol.source != TradeSource.binance ||
        fixture.symbol != 'BINANCE:${symbol.code}' || fixture.script != null ||
        fixture.feeds.isNotEmpty || fixture.candles.isEmpty ||
        fixture.candles.length > 256 || _replay != null ||
        _privatePreview != null || _deepReplay != null || _fullSynthetic) return false;
    final minutes = preview34Timeframes[frame];
    if (minutes == null) return false;
    final timeframe = frame == '1D' ? frame : '$minutes';
    final duration = minutes * 60000;
    return fixture.timeframe == timeframe && fixture.candles.every((row) =>
      row.confirmed && row.openUtcMs >= 0 && row.openUtcMs % duration == 0 &&
      row.closeUtcMs - row.openUtcMs == duration);
  }

  Future<void> _rememberInterval(Preview34ChartIntervalStore store, String symbol,
      String frame, bool Function() owns) async {
    try {
      await store.remember(symbol, frame, owns);
    } on Object {
      // Preference persistence cannot replace chart data or change the frame.
    }
  }

  Future<void> _market({TradeSymbol? requested, String? selectedInterval,
      bool restoreInterval = false, bool rememberInterval = false}) async {
    _captureReplayBoundary();
    _noReplayBar = false;
    final stamp = ++_context;
    _api.cancel();
    final symbol = requested ?? _symbol;
    final store = symbol.source == TradeSource.binance ? _intervalMemory : null;
    final readInterval = _resumeClose == null && restoreInterval && selectedInterval == null &&
        store != null && _replay == null && _privatePreview == null &&
        _fixture?.script == null && _deepReplay == null && !_fullSynthetic;
    final fallback = selectedInterval ?? (readInterval ? '5m' : _interval);
    var interval = _intervalsFor(symbol).containsKey(fallback) ? fallback : '5m';
    // All callers, including tab reactivation and returning from synthetic
    // Replay, go through this source decision before metrics or any loader.
    final canLoadBinanceHistory = symbol.source == TradeSource.binance;
    final connection = widget.cTrader;
    final canLoadCTraderHistory =
        !canLoadBinanceHistory &&
        connection != null &&
        connection.canRead &&
        connection.supports(symbol, interval);
    final canLoad = canLoadBinanceHistory || canLoadCTraderHistory;
    setState(() {
      _invalidate();
      if (_symbol.code != symbol.code || _symbol.source != symbol.source || _interval != interval) {
        _studyHeight = Preview34StudyHeight.compact;
      }
      _presetRevision++;
      _symbol = symbol;
      _interval = interval;
      _fixture = null;
      _loading = canLoad;
      _historyRequest = null;
      _historicalPage = false;
      _olderHistoryAttempted = null;
      _marketIssue = canLoad
          ? null
          : connection?.canRead == true
          ? _PreviewMarketIssue.ctraderTimeframe
          : _PreviewMarketIssue.ctraderDisabled;
      _status = null;
    });
    if (!canLoad) return;
    try {
      if (readInterval) {
        try {
          final raw = await store.read().timeout(const Duration(milliseconds: 400));
          final saved = Preview34ChartIntervalMemory.decode(raw)[symbol.code];
          if (saved != null) interval = saved;
        } on Object {
          // Missing, old or malformed preferences fall back to the usual 5m.
        }
        if (!_current(stamp)) return;
        if (interval != _interval) {
          setState(() {
            _studyHeight = Preview34StudyHeight.compact;
            _interval = interval;
          });
        }
      }
      final fixture = canLoadCTraderHistory
          ? await connection.load(symbol, interval)
          : await _metrics.measure(
              'binance_history',
              () =>
                  widget.loadMarket?.call(symbol, interval) ??
                  preview34LoadMarket(symbol, interval, _api),
            );
      if (!_current(stamp)) return;
      final cutoff = _resumeClose;
      if (cutoff != null) {
        final venue = canLoadBinanceHistory ? 'BINANCE' : 'CTRADER';
        final minutes = _intervalsFor(symbol)[interval];
        final frame = interval == '1D' || interval == '1W' ? interval : '$minutes';
        if (fixture.symbol != '$venue:${symbol.code}' ||
            (fixture.timeframe != frame && fixture.timeframe != interval) ||
            fixture.script != null || fixture.feeds.isNotEmpty) {
          throw const FormatException('Replay market mismatch');
        }
        final count = fixture.candles.takeWhile((row) =>
            row.confirmed && row.closeUtcMs <= cutoff).length;
        setState(() {
          _loading = false;
          _noReplayBar = true;
          if (count > 0) {
            _fixture = fixture;
            _enterReplay(priceOnly: _resumePriceOnly, start: count);
            if (_replay == null) {
              _fixture = null;
            } else {
              _resumeClose = null;
              _noReplayBar = false;
            }
          }
        });
        return;
      }
      setState(() {
        _fixture = fixture;
        _loading = false;
      });
      unawaited(_observeAlertCloses());
      if (_mayUseSavedStyle && widget.loadMarket == null) {
        final revision = _presetRevision;
        unawaited(Preview34StudyPresets.read(symbol.code, interval).then((saved) {
          if (saved != null && _current(stamp) && revision == _presetRevision &&
              _mayUseSavedStyle && _symbol.code == symbol.code && _interval == interval &&
              _studyHeight != saved) setState(() => _studyHeight = saved);
        }));
      }
      if (rememberInterval && store != null &&
          _rememberableFrame(fixture, symbol, interval)) {
        bool owns() => _current(stamp) && identical(_intervalMemory, store) &&
            identical(_fixture, fixture) && _interval == interval &&
            _rememberableFrame(fixture, symbol, interval);
        unawaited(_rememberInterval(store, symbol.code, interval, owns));
      }
      await _evaluate();
    } on Object {
      if (!_current(stamp)) return;
      setState(() {
        _loading = false;
        _marketIssue = canLoadBinanceHistory
            ? _PreviewMarketIssue.binanceUnavailable
            : _PreviewMarketIssue.ctraderUnavailable;
      });
    }
  }

  bool _hasMarketHistory(PreviewFixture? fixture) {
    if (!widget.active ||
        _replay != null ||
        _fullSynthetic ||
        fixture == null ||
        fixture.script != null ||
        fixture.candles.isEmpty)
      return false;
    if (_symbol.source == TradeSource.binance) {
      return fixture.symbol == 'BINANCE:${_symbol.code}' &&
          (widget.loadMarket == null || widget.loadOlderMarket != null);
    }
    final connection = widget.cTrader;
    return fixture.symbol == 'CTRADER:${_symbol.code}' &&
        connection != null &&
        connection.canRead &&
        connection.supports(_symbol, _interval);
  }

  Future<void> _loadOlder({bool automatic = false}) async {
    final previous = _fixture;
    if (!_hasMarketHistory(previous) ||
        _loadingHistory ||
        _privatePreview != null) {
      return;
    }
    final stamp = _context;
    final first = previous!.candles.first.openUtcMs;
    if (automatic && _olderHistoryAttempted == first) return;
    final symbol = _symbol;
    final interval = _interval;
    final broker = symbol.source == TradeSource.ctrader ? widget.cTrader : null;
    final brokerGeneration = broker?.generation;
    final request = _PreviewHistoryRequest(automatic);
    bool ownsRequest() =>
        _current(stamp) &&
        identical(_historyRequest, request) &&
        identical(_fixture, previous) &&
        (broker == null ||
            (identical(widget.cTrader, broker) &&
                broker.canRead &&
                broker.generation == brokerGeneration));
    setState(() {
      _historyRequest = request;
      _olderHistoryAttempted = first;
      _status = null;
    });
    try {
      final page = await _metrics.measure(
        broker == null ? 'binance_history' : 'ctrader_history',
        () => broker != null
            ? broker.load(symbol, interval, beforeUtcMs: first)
            : (widget.loadOlderMarket?.call(symbol, interval, first) ??
                  preview34LoadMarket(
                    symbol,
                    interval,
                    _api,
                    beforeUtcMs: first,
                  )),
      );
      if (!ownsRequest() || !_hasMarketHistory(previous)) {
        return;
      }
      if (page.symbol != previous.symbol ||
          page.timeframe != previous.timeframe ||
          page.script != null ||
          page.feeds.isNotEmpty) {
        throw const FormatException('Invalid adjacent historical page');
      }
      final window = prependPreview34History(
        current: previous.candles,
        older: page.candles,
        durationMs: _intervalsFor(symbol)[interval]! * 60000,
        allowClosedSessionGaps: broker != null,
      );
      setState(() {
        // Preserve the chart identity. The retained prefix objects are the
        // renderer's verified anchor; the new engine evaluation gets a token.
        _invalidate();
        _fixture = PreviewFixture(
          page.label,
          page.symbol,
          page.timeframe,
          window,
          const [],
          null,
        );
        _historicalPage = true;
        _historyRequest = null;
      });
      await _evaluate();
    } on Object {
      if (ownsRequest()) {
        setState(() {
          _status = previewLabel(
            context,
            'تعذّر التحقق من شموع أقدم. بقيت الصفحة الحالية.',
            'Could not verify older candles. Current page kept.',
          );
        });
      }
    } finally {
      if (ownsRequest()) {
        setState(() => _historyRequest = null);
      }
    }
  }

  void _cancelDragOlder() {
    if (_historyRequest?.automatic != true) return;
    _api.cancel();
    setState(() {
      _historyRequest = null;
      // A user who returns to the old edge after moving away can try again.
      _olderHistoryAttempted = null;
    });
  }

  Future<void> _jumpHistory() async {
    final initial = _fixture;
    final symbol = _symbol;
    final interval = _interval;
    final stamp = _context;
    if (!_hasMarketHistory(initial) ||
        _loadingHistory ||
        _privatePreview != null ||
        widget.loadMarket != null ||
        !preview34SupportsHistoryJump(symbol, interval))
      return;
    final target = await showPreview34HistoryJump(context, interval: interval);
    if (target == null ||
        !_current(stamp) ||
        !identical(_fixture, initial) ||
        !_hasMarketHistory(initial) ||
        _loadingHistory ||
        _privatePreview != null)
      return;
    final request = _PreviewHistoryRequest(false);
    bool owns() =>
        _current(stamp) &&
        identical(_historyRequest, request) &&
        identical(_fixture, initial) &&
        _hasMarketHistory(initial);
    setState(() {
      _historyRequest = request;
      _status = null;
    });
    try {
      final selected = await _metrics.measure(
        'binance_history_date',
        () => loadPreview34BinanceHistoryJump(
          symbol,
          interval,
          _api,
          target,
          current: initial,
        ),
      );
      if (!owns()) return;
      setState(() {
        // A disjoint window resets navigation through changed timestamps,
        // not a new widget identity. UTC drawings and script settings belong
        // to the same source/symbol/interval and stay attached.
        _invalidate();
        _fixture = selected;
        _historicalPage = true;
        _historyRequest = null;
        _olderHistoryAttempted = null;
      });
      await _evaluate();
    } on Object {
      if (owns()) {
        setState(
          () => _status = previewLabel(
            context,
            'تعذّر التحقق من الشمعة المطلوبة. بقيت النافذة الحالية.',
            'The requested candle could not be verified. Current window kept.',
          ),
        );
      }
    } finally {
      if (identical(_historyRequest, request) && _current(stamp)) {
        setState(() => _historyRequest = null);
      }
    }
  }

  Widget _historyNavigation(PreviewFixture fixture) {
    final firstDate = DateTime.fromMillisecondsSinceEpoch(
      fixture.candles.first.openUtcMs,
      isUtc: true,
    ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$firstDate UTC',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          PreviewAction(
            key: const Key('preview34-history-older'),
            label: previewLabel(context, 'شموع أقدم', 'Older candles'),
            icon: Icons.history,
            showLabel: true,
            visibleLabel: previewLabel(context, 'أقدم', 'Older'),
            onPressed: _loadingHistory || _privatePreview != null
                ? null
                : _loadOlder,
          ),
          if (widget.loadMarket == null &&
              preview34SupportsHistoryJump(_symbol, _interval))
            PreviewAction(
              key: const Key('preview34-history-date'),
              label: previewLabel(context, 'تاريخ سابق', 'Go to date'),
              icon: Icons.calendar_today_outlined,
              onPressed: _loadingHistory || _privatePreview != null
                  ? null
                  : _jumpHistory,
            ),
          if (defaultTargetPlatform == TargetPlatform.android &&
              widget.loadMarket == null &&
              _interval == '1m' &&
              const {'BTCUSDT', 'ETHUSDT'}.contains(_symbol.code))
            PreviewAction(
              key: const Key('preview34-history-reviewed'),
              label: previewLabel(
                context,
                'أرشيف Binance الموثّق',
                'Reviewed Binance archive',
              ),
              icon: Icons.cloud_download_outlined,
              onPressed: _loadingHistory || _privatePreview != null
                  ? null
                  : () => unawaited(
                      showPreview34PublicHistory(
                        context,
                        initialSymbol: _symbol.code,
                        openWorker: () async {
                          final session = await _session();
                          if (session is! NativePreview34PineSession) {
                            throw const Preview34LoadError(
                              'Public archive unavailable',
                            );
                          }
                          return session.openPublicHistory();
                        },
                      ),
                    ),
            ),
          if (_historicalPage)
            PreviewAction(
              key: const Key('preview34-history-newest'),
              label: previewLabel(context, 'أحدث الشموع', 'Latest candles'),
              icon: Icons.update,
              showLabel: true,
              visibleLabel: previewLabel(context, 'الأحدث', 'Latest'),
              onPressed: _loadingHistory ? null : _market,
            ),
        ],
      ),
    );
  }

  static const _previewLiveSpot = bool.fromEnvironment(
    'TRADELAB_PREVIEW_34_LIVE_SPOT',
  );

  Widget? _liveSpot(PreviewFixture? fixture) {
    if (!_previewLiveSpot ||
        !widget.active ||
        widget.loadMarket != null ||
        _loading ||
        _loadingHistory ||
        _historicalPage ||
        _replay != null ||
        fixture == null ||
        fixture.script != null ||
        fixture.candles.isEmpty ||
        fixture.symbol != 'BINANCE:${_symbol.code}' ||
        !Preview34LivePair.supports(_symbol, _interval)) {
      return null;
    }
    final pair = Preview34LivePair(_symbol, _interval);
    final stamp = _context;
    return Preview34LiveSpot(
      key: ValueKey(('preview34-live-spot', stamp, _symbol.code, _interval)),
      pair: pair,
      onRecover: _metrics.recordBinanceSequenceRecovery,
      initialClosed: [
        for (final candle in fixture.candles)
          MarketBar(candle.openUtcMs, candle.candle),
      ],
      onClosed: (rows) {
        final current = _fixture;
        if (!_current(stamp) ||
            _replay != null ||
            _fullSynthetic ||
            _loadingHistory ||
            _historicalPage ||
            current == null ||
            current.script != null ||
            rows.isEmpty ||
            rows.last.timestamp <= current.candles.last.openUtcMs) {
          return;
        }
        // This is an exchange-confirmed close, not a forming quote. Retire
        // obsolete Pine output rather than overlaying it on a new candle window.
        setState(() {
          _calculation++;
          _native?.invalidate();
          _cancelIndex();
          _lanes = const [];
          _fixture = PreviewFixture(
            current.label,
            current.symbol,
            current.timeframe,
            List.unmodifiable([
              for (final row in rows)
                PineChartCandle(
                  row.candle,
                  row.timestamp,
                  row.timestamp + pair.durationMs,
                ),
            ]),
            const [],
            null,
          );
        });
        unawaited(_observeAlertCloses());
        unawaited(_evaluate());
      },
    );
  }

  Future<Preview34PineSession> _session() {
    if (_native case final ready?) return Future.value(ready);
    Future<Preview34PineSession> start() async {
      final result =
          await (widget.openPine?.call() ?? NativePreview34PineSession.start());
      try {
        final workspace = await result.load();
        if (!mounted) throw const PineCancelled();
        _native = result;
        _workspace = workspace;
        return result;
      } catch (_) {
        await result.close();
        rethrow;
      } finally {
        _starting = null;
      }
    }

    return _starting ??= start().whenComplete(() {
      _starting = null;
    });
  }

  Future<void> _evaluate() async {
    final session = _native;
    final workspace = _activeWorkspace;
    final fixture = _fixture;
    if (!mounted ||
        !widget.active ||
        session == null ||
        workspace == null ||
        fixture == null ||
        workspace.enabled.isEmpty ||
        _privatePreview?.evaluating == true ||
        _replay != null)
      return;
    final stamp = _context;
    final run = ++_calculation;
    _retireEditorRunEvidence();
    setState(() => _calculating = true);
    try {
      final lanes = await _metrics.measure(
        'pine_chart_evaluate',
        () => session.evaluate(fixture, workspace),
      );
      if (!_current(stamp) || run != _calculation || _replay != null) return;
      setState(() {
        _lanes = lanes;
        _status = lanes.any((lane) => lane.error != null)
            ? 'تعذّر تشغيل بعض السكربتات. افتح Pine لعرض الخطأ.'
            : null;
      });
    } on PineCancelled {
      // A context or input change retired this generation.
    } on Object {
      if (_current(stamp) && run == _calculation) {
        setState(() {
          _lanes = const [];
          _status = 'تعذّر تشغيل Pine لهذا السياق.';
        });
      }
    } finally {
      if (_current(stamp) && run == _calculation)
        setState(() => _calculating = false);
    }
  }

  Future<void> _store(PineWorkspaceSnapshot next) async {
    final session = _native;
    if (session == null || _saving || !mounted) return;
    setState(() => _saving = true);
    try {
      await session.save(next);
      if (!mounted) return;
      setState(() {
        _invalidate();
        _workspace = next;
        _status = null;
      });
      await _evaluate();
    } on Object {
      if (mounted) setState(() => _status = 'تعذّر حفظ مكتبة Pine المحلية.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  PineDiagnostic? _errorFor(PineWorkspaceScript script) {
    if (!script.enabled || _calculating || _replay != null) return null;
    for (final lane in _lanes) {
      final error = lane.error;
      if (identical(lane.script, script) && error is PineDiagnostic) return error;
    }
    return null;
  }

  Future<void> _edit(PineWorkspaceScript? script) async {
    final workspace = _workspace;
    if (workspace == null || !mounted || _saving) return;
    final diagnostic = script == null ? null : _errorFor(script);
    final stamp = _context;
    final run = _calculation;
    final fixture = _fixture;
    final lanes = _lanes;
    PineRunLogLease? logLease;
    PineEditorDiagnosticLease? diagnosticLease;
    bool ownsRun() => _current(stamp) && run == _calculation && !_calculating &&
        _replay == null && identical(_fixture, fixture) && identical(_lanes, lanes);
    if (script != null && widget.editScript == null) {
      logLease = PineRunLogLease(() {
        if (!ownsRun()) return null;
        for (final lane in lanes) {
          if (!identical(lane.script, script)) continue;
          final evaluated = lane.run;
          if (evaluated == null || !evaluated.matchesInputs(script.inputs)) return null;
          return PineRunLogTail.fromRun(evaluated.result);
        }
        return null;
      });
      if (diagnostic != null) {
        diagnosticLease = PineEditorDiagnosticLease(
          () => ownsRun() && identical(_errorFor(script), diagnostic)
              ? diagnostic
              : null,
        );
      }
      _retireEditorRunEvidence();
      _editorLogLease = logLease;
      _editorDiagnosticLease = diagnosticLease;
    }
    try {
      final edited =
          await (widget.editScript?.call(
                context,
                workspace,
                script,
                diagnostic,
              ) ??
              showPineStrategyEditor(
                context,
                workspace: workspace,
                script: script,
                diagnostic: diagnostic,
                diagnosticLease: diagnosticLease,
                logLease: logLease,
              ));
      if (!mounted || edited == null) return;
      await _store(_workspace!.upsert(edited));
    } on Object {
      if (mounted)
        setState(() => _status = 'تعذّر إضافة السكربت. راجع الحد أو البيانات.');
    } finally {
      if (identical(_editorLogLease, logLease)) _editorLogLease = null;
      if (identical(_editorDiagnosticLease, diagnosticLease)) {
        _editorDiagnosticLease = null;
      }
      logLease?.dispose();
      diagnosticLease?.dispose();
    }
  }

  Future<void> _openBuiltInIndicators() async {
    final workspace = _workspace;
    if (workspace == null ||
        !widget.active ||
        _saving ||
        _fixture?.script != null ||
        _deepReplay != null || _fullSynthetic || _replay != null)
      return;
    final stamp = _context;
    final selected = await showPreviewIndicatorLibrary(context, workspace);
    if (selected == null ||
        !_current(stamp) ||
        !widget.active ||
        _saving ||
        _fixture?.script != null ||
        _deepReplay != null || _fullSynthetic || _replay != null)
      return;
    final current = _workspace!;
    final updated = mergePreviewIndicatorSelection(
      workspace,
      current,
      selected,
    );
    if (updated == null) return;
    try {
      await _store(current.upsert(updated));
    } on ArgumentError {
      if (mounted) {
        setState(
          () => _status = previewLabel(
            context,
            'بلغت حد السكربتات؛ عطّل مسارًا قبل إضافة مؤشر.',
            'Workspace limit reached; disable a lane before adding an indicator.',
          ),
        );
      }
    }
  }

  Future<void> _manageIndicators() async {
    final workspace = _workspace;
    if (workspace == null ||
        !widget.active ||
        _saving ||
        _fixture?.script != null ||
        _replay != null ||
        _deepReplay != null || _fullSynthetic)
      return;
    final stamp = _context;
    final changed = await showPreviewPanel<Preview34IndicatorChanges>(
      context,
      previewLabel(context, 'إدارة المؤشرات', 'Manage indicators'),
      Preview34ActiveIndicators(workspace: workspace, height: _studyHeight,
          pinnedActions: true),
      fitContent: true,
      bodyOwnsScroll: true,
    );
    if (changed == null ||
        !widget.active ||
        !_current(stamp) ||
        _saving ||
        !identical(_workspace, workspace) ||
        _fixture?.script != null ||
        _replay != null ||
        _deepReplay != null || _fullSynthetic)
      return;
    if (changed.height != _studyHeight) {
      _presetRevision++;
      setState(() => _studyHeight = changed.height);
      if (_mayUseSavedStyle && widget.loadMarket == null) {
        unawaited(Preview34StudyPresets.save(_symbol.code, _interval, changed.height));
      }
    }
    if (!identical(changed.workspace, workspace)) {
      await _store(changed.workspace);
    }
  }

  Future<void> _openScripts() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _session();
    } on Object {
      if (mounted)
        setState(() {
          _saving = false;
          _status = 'محرك Pine المحلي غير متاح.';
        });
      return;
    }
    if (!mounted || !widget.active) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    setState(() => _saving = false);
    unawaited(_evaluate());
    final workspace = _workspace!;
    final action = await showPreviewPanel<Object>(
      context,
      previewLabel(
        context,
        'المؤشرات والاستراتيجيات',
        'Indicators & strategies',
      ),
      Builder(
        builder: (sheet) => Column(
          children: [
            if (_fixture?.script == null && _replay == null)
              PreviewRow(
                key: const Key('preview34-indicator-library'),
                title: previewLabel(
                  sheet,
                  'مكتبة المؤشرات',
                  'Indicator library',
                ),
                onTap: () => Navigator.pop(sheet, 'built-in-indicators'),
              ),
            if (_fixture?.script == null && _replay == null && !_fullSynthetic)
              PreviewRow(
                key: const Key('preview34-manage-indicators'),
                title: previewLabel(
                  sheet,
                  'إدارة المؤشرات',
                  'Manage indicators',
                ),
                onTap: () => Navigator.pop(sheet, 'manage-indicators'),
              ),
            if (_researchAvailable)
              PreviewRow(
                key: const Key('preview34-research-assistant'),
                title: previewLabel(sheet, 'مساعد الشارت', 'Chart assistant'),
                onTap: () => Navigator.pop(sheet, 'chart-research'),
              ),
            PreviewRow(
              key: const Key('preview34-add-pine'),
              title: previewLabel(sheet, 'سكربت جديد', 'New script'),
              onTap: () => Navigator.pop(sheet, 'new'),
            ),
            PreviewRow(
              title: previewLabel(
                sheet,
                'مكتبة الملفات الخاصة',
                'Private script library',
              ),
              onTap: () => Navigator.pop(sheet, 'private'),
            ),
            if (_fixture?.script != null)
              PreviewRow(
                title: previewLabel(
                  sheet,
                  'المصدر المحلي للعرض فقط',
                  'Local source is display-only',
                ),
              ),
            for (final script in workspace.scripts)
              PreviewRow(
                title: script.title,
                subtitle: _errorFor(script) != null
                    ? previewLabel(
                        sheet,
                        'اضغط لعرض الخطأ',
                        'Open to view script error',
                      )
                    : script.kind == PineLaneKind.indicator
                    ? previewLabel(sheet, 'مؤشر', 'Indicator')
                    : previewLabel(sheet, 'استراتيجية', 'Strategy'),
                onTap: () => Navigator.pop(sheet, script),
                trailing: PreviewAction(
                  label: script.enabled
                      ? previewLabel(sheet, 'إخفاء السكربت', 'Hide script')
                      : previewLabel(sheet, 'تشغيل السكربت', 'Enable script'),
                  icon: script.enabled
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  selected: script.enabled,
                  onPressed: () =>
                      Navigator.pop(sheet, (script, !script.enabled)),
                ),
              ),
          ],
        ),
      ),
    );
    if (!mounted || !widget.active) return;
    if (action == 'chart-research' && _researchAvailable) {
      await _chartResearch();
    } else if (action == 'built-in-indicators') {
      await _openBuiltInIndicators();
    } else if (action == 'manage-indicators') {
      await _manageIndicators();
    } else if (action == 'new') {
      await _edit(null);
    } else if (action == 'private') {
      await _import();
    } else if (action is PineWorkspaceScript) {
      await _edit(action);
    } else if (action is (PineWorkspaceScript, bool)) {
      final (item, enabled) = action;
      try {
        await _store(
          _workspace!.upsert(
            PineWorkspaceScript(
              id: item.id,
              title: item.title,
              kind: item.kind,
              source: item.source,
              enabled: enabled,
              inputs: item.inputs,
            ),
          ),
        );
      } on ArgumentError {
        if (mounted) setState(() => _status = 'عطّل سكربتًا قبل تشغيل آخر.');
      }
    }
  }

  void _cancelPrivatePreview() {
    final attempt = _privatePreview;
    if (attempt == null) return;
    if (attempt.evaluating) {
      _calculation++;
      _native?.invalidate();
    }
    _privatePreview = null;
  }

  Future<void> _import() async {
    if (_privatePreview != null || _replay != null || _fullSynthetic) return;
    final stamp = _context;
    final invalidSelection = previewLabel(
      context,
      'الملف لا يحتوي السكربت المفعّل المحدد؛ لم تتغيّر المعاينة.',
      'The file does not contain the selected enabled script; preview unchanged.',
    );
    final unfinished = previewLabel(
      context,
      'لم يكتمل تشغيل الملف ضمن حدود المعاينة، وبقي الشارت السابق.',
      'The file did not finish within preview limits. The previous chart was kept.',
    );
    final unavailable = previewLabel(
      context,
      'تعذّر فتح الملف المحلي بهذا النطاق، وبقي الشارت السابق.',
      'Could not open the local file in this scope. The previous chart was kept.',
    );
    final selected = await choosePreview34PrivateStrategy(context);
    if (selected == null ||
        !_current(stamp) ||
        _privatePreview != null ||
        _replay != null ||
        _fullSynthetic) {
      return;
    }
    final attempt = _PrivatePreviewAttempt();
    bool current() => _current(stamp) && identical(_privatePreview, attempt);
    setState(() => _privatePreview = attempt);
    try {
      final fixture =
          await (widget.importLocal?.call(selected) ??
              NativePreview34PineSession.importLocal(selected));
      if (!current() || fixture == null) return;
      final script = fixture.script;
      if (script == null ||
          !script.enabled ||
          script.id != selected.fixtureId ||
          script.kind.name != selected.kind) {
        throw Preview34LoadError(invalidSelection);
      }
      final session = await _session();
      if (!current()) return;
      // Keep the original chart and its last good result until execution
      // succeeds. Never add this temporary source to the saved script list.
      final run = ++_calculation;
      setState(() {
        attempt.evaluating = true;
        _calculating = false;
      });
      final lanes = await _metrics.measure(
        'pine_chart_evaluate',
        () => session.evaluate(fixture, PineWorkspaceSnapshot([script])),
      );
      if (!current() || run != _calculation) return;
      if (!isCompletedPrivatePreview(fixture, lanes)) {
        final limit = preview34PrivateLogicalLimit(fixture, lanes);
        throw Preview34LoadError(
          limit == null
              ? unfinished
              : previewLabel(
                  context,
                  'تجاوزت الحالة الحية حد ${limit.limit} خلية منطقية. أُوقِف التشغيل وبقي الشارت السابق.',
                  'Live state exceeded the ${limit.limit}-cell limit. Execution stopped and the previous chart was kept.',
                ),
        );
      }
      _context++;
      _api.cancel();
      setState(() {
        _invalidate();
        _fixture = fixture;
        _lanes = List.unmodifiable(lanes);
        _loading = false;
        _historyRequest = null;
        _historicalPage = false;
        _olderHistoryAttempted = null;
        _marketIssue = null;
        _status = null;
      });
    } on PineCancelled {
      // A newer generation or explicit Cancel owns publication now.
    } on Preview34LoadError catch (error) {
      if (current()) setState(() => _status = error.message);
    } on Object {
      if (current()) setState(() => _status = unavailable);
    } finally {
      if (current()) setState(() => _privatePreview = null);
    }
  }

  void _enterReplay({bool priceOnly = false, int? start}) {
    final fixture = _fixture;
    final workspace = _activeWorkspace;
    if (_loadingHistory || _saving || _deepReplay != null) return;
    if (fixture == null) {
      setState(
        () => _status = previewLabel(
          context,
          'حمّل شموعًا مغلقة قبل بدء Replay.',
          'Load closed candles before starting Replay.',
        ),
      );
      return;
    }
    final Preview34ClosedBarReplay priceSource;
    try {
      priceSource = Preview34ClosedBarReplay(fixture.candles);
    } on PineReplayPlaybackFailure {
      setState(
        () => _status = previewLabel(
          context,
          'تعذّر بدء Replay: بيانات الشموع غير صالحة ضمن حدود المعاينة.',
          'Cannot start Replay: invalid candles within Preview limits.',
        ),
      );
      return;
    }
    final priceRoute =
        priceOnly || workspace == null || workspace.enabled.isEmpty;
    final lane = PineReplayPlayback(
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    setState(() {
      _invalidate();
      _replay = lane;
      _replayPriceSource = priceSource;
      _replayPriceOnly = priceRoute;
      _status = null;
    });
    lane.setBinding(
      PineReplayPlaybackBinding(
        symbol: fixture.symbol,
        timeframe: fixture.timeframe,
        length: fixture.candles.length,
        closeAt: (cursor) => fixture.candles[cursor - 1].closeUtcMs,
        openWorker: () async {
          if (priceRoute) return priceSource;
          // A fixture can have an enabled script before the native
          // session has opened. Attempt the real single-flight startup.
          final session = await _session();
          if (!mounted || !widget.active || !identical(_replay, lane)) {
            throw const PineCancelled();
          }
          return PreviewMeasuredReplay(
            await session.openReplay(fixture, workspace),
            _metrics,
          );
        },
      ),
    );
    lane.seek((start ?? 60).clamp(1, fixture.candles.length).toInt());
  }

  void _stopPlaying() {
    _playTimer?.cancel();
    _playTimer = null;
    _playing = false;
  }

  void _play(PineReplayPlayback lane, int length) {
    if (_playing) {
      setState(_stopPlaying);
      return;
    }
    setState(() => _playing = true);
    _playTimer = Timer.periodic(Duration(milliseconds: 1000 ~/ _playSpeed), (
      _,
    ) {
      if (!mounted || !identical(lane, _replay)) {
        _stopPlaying();
        return;
      }
      final cursor = lane.frame?.cursor;
      if (lane.failed || (cursor != null && cursor >= length)) {
        setState(_stopPlaying);
      } else if (!lane.busy && cursor != null && _scrub == null) {
        lane.seek(cursor + 1);
      }
    });
  }

  Future<void> _chooseReplayTime(
    PineReplayPlayback lane,
    PreviewFixture fixture,
  ) async {
    setState(_stopPlaying);
    var input = '';
    final picked = await showPreviewPanel<int>(
      context,
      previewLabel(context, 'بداية Replay بتوقيت UTC', 'Replay start in UTC'),
      StatefulBuilder(
        builder: (panel, update) {
          final raw = input.trim();
          final match = RegExp(r'^(\d{4}-\d{2}-\d{2})(?: (\d{2}):(\d{2}))?$')
              .firstMatch(raw);
          final day = match?.group(1);
          final start = day == null
              ? null
              : DateTime.tryParse('${day}T00:00:00Z');
          final hour = int.tryParse(match?.group(2) ?? '') ?? 0;
          final minute = int.tryParse(match?.group(3) ?? '') ?? 0;
          var position = -1;
          if (start != null &&
              start.toIso8601String().startsWith(day!) &&
              hour < 24 &&
              minute < 60) {
            final lower = start.add(Duration(hours: hour, minutes: minute));
            final upper = match?.group(2) == null
                ? start.add(const Duration(days: 1))
                : lower.add(const Duration(minutes: 1));
            position = fixture.candles.indexWhere(
              (bar) =>
                  bar.confirmed &&
                  bar.openUtcMs >= lower.millisecondsSinceEpoch &&
                  bar.openUtcMs < upper.millisecondsSinceEpoch,
            );
          }
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  key: const Key('preview34-replay-date-entry'),
                  keyboardType: TextInputType.text,
                  autocorrect: false,
                  textDirection: TextDirection.ltr,
                  decoration: previewFieldDecoration(
                    panel,
                    label: 'YYYY-MM-DD [HH:MM] UTC',
                  ),
                  onChanged: (value) => update(() => input = value),
                ),
                PreviewRow(
                  key: const Key('preview34-replay-date-confirm'),
                  title: previewLabel(
                    panel,
                    'الانتقال إلى الشمعة المحددة',
                    'Go to the selected candle',
                  ),
                  subtitle: position < 0
                      ? previewLabel(
                          panel,
                          'اختر يومًا محمّلًا، أو أدخل وقت افتتاح شمعة مغلقة.',
                          'Choose a loaded date or enter a closed candle’s opening time.',
                        )
                      : null,
                  onTap: position < 0
                      ? null
                      : () => Navigator.pop(panel, position + 1),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (picked != null && identical(_replay, lane)) lane.seek(picked);
  }

  void _exitReplay() {
    setState(_discardReplay);
    unawaited(_evaluate());
  }

  Future<void> _advanced() async {
    final action = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'متقدم', 'Advanced'),
      Builder(
        builder: (panel) => Column(
          children: [
            PreviewRow(
              title: _advancedRecording
                  ? previewLabel(
                      panel,
                      'إخفاء أدوات التشخيص',
                      'Hide diagnostics',
                    )
                  : previewLabel(
                      panel,
                      'إظهار أدوات التشخيص',
                      'Show diagnostics',
                    ),
              onTap: () => Navigator.pop(panel, 'diagnostics'),
            ),
            PreviewRow(
              title: previewLabel(
                panel,
                'بناء فهرس Replay محلي والتحقق منه',
                'Build and audit local Replay index',
              ),
              onTap: _replay == null && _indexCancel == null
                  ? () => Navigator.pop(panel, 'index')
                  : null,
            ),
          ],
        ),
      ),
      compact: true,
    );
    if (!mounted) return;
    if (action == 'diagnostics')
      setState(() => _advancedRecording = !_advancedRecording);
    if (action == 'index') await _prepareIndex();
  }

  Future<void> _prepareIndex() async {
    final session = _native;
    final workspace = _activeWorkspace;
    final fixture = _fixture;
    if (session is! NativePreview34PineSession ||
        workspace == null ||
        fixture == null ||
        workspace.enabled.isEmpty ||
        fixture.feeds.isNotEmpty ||
        fixture.candles.length > pineEmbeddedMaxRows) {
      setState(
        () =>
            _status = 'الفهرسة تتطلب سكربتًا مفعّلًا وبيانات ضمن نطاق Replay.',
      );
      return;
    }
    final stamp = _context;
    final token = Completer<void>();
    setState(() {
      _indexCancel = token;
      _status = 'يجري بناء الفهرس…';
    });
    try {
      final verified = await session.preparePreviewIndex(
        fixture,
        workspace,
        _metrics,
        cancelled: token.future,
      );
      if (_current(stamp) && identical(token, _indexCancel)) {
        setState(
          () => _status = previewLabel(
            context,
            'فهرس المعاينة المحلي: جُهّزت ${verified.prepared} نقطة ودُققت ${verified.audited}.',
            'Local preview index: ${verified.prepared} prepared, ${verified.audited} audited.',
          ),
        );
      }
    } on Object {
      if (_current(stamp) && identical(token, _indexCancel)) {
        setState(() => _status = 'لم يكتمل بناء الفهرس أو التحقق منه.');
      }
    } finally {
      if (!token.isCompleted) token.complete();
      if (mounted && identical(token, _indexCancel))
        setState(() => _indexCancel = null);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _quantRetirement?.value = true;
      _retireEditorRunEvidence();
    }
    if (state != AppLifecycleState.resumed &&
        mounted &&
        (_playing || _privatePreview?.evaluating == true)) {
      setState(() {
        _stopPlaying();
        if (_privatePreview?.evaluating == true) _cancelPrivatePreview();
      });
    }
  }

  @override
  void dispose() {
    _quantRetirement?.value = true;
    _detachQuantLauncher?.call();
    _retireEditorRunEvidence();
    WidgetsBinding.instance.removeObserver(this);
    widget.symbols.removeListener(_chooseFromMarkets);
    widget.cTrader?.removeListener(_ctraderChanged);
    _context++;
    _api.cancel();
    _invalidate();
    if (_native case final native?) unawaited(native.close());
    _api.close();
    _clearLevels();
    _paperJournal?.dispose();
    _spotAlerts.dispose();
    _strategyCandleFocus.dispose();
    super.dispose();
  }

  bool _symbolsMenuBusy = false;

  Future<void> _symbols() async {
    if (_symbolsMenuBusy || !widget.active) return;
    _symbolsMenuBusy = true;
    final openingSymbol = _symbol;
    final openingContext = _context;
    final openingIntent = _marketSelectionEpoch;
    final broker = widget.cTrader;
    final generation = broker?.generation;
    TradeSymbol? result;
    try {
      result = await showPreviewSymbolPicker(
        context,
        currentSymbol: openingSymbol,
        spotCatalog: widget.spotCatalog,
        brokerIndices: broker?.supportedMarkets(),
        authoritativeBrokerCatalog: broker?.hasAuthoritativeBrokerCatalog == true,
      );
    } finally {
      _symbolsMenuBusy = false;
    }
    if (!mounted || !_current(openingContext) || result == null ||
        _marketSelectionEpoch != openingIntent ||
        !identical(_symbol, openingSymbol) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    if (result.source == TradeSource.binance) {
      // Market discovery can publish a newer snapshot while this route is
      // open. Revalidate the same Spot identity without another request.
      final code = result.code;
      final current = previewChartSpotCatalog(widget.spotCatalog)
          .where((s) => s.code == code).firstOrNull;
      if (current == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(previewLabel(context, 'تغيّرت قائمة الأسواق. أعد البحث.',
              'The market catalog changed. Search again.'))));
        return;
      }
      result = current;
    }
    final brokerDiscovered = result.kind == InstrumentKind.equityIndex ||
        result.kind == InstrumentKind.brokerMarket ||
        (result.source == TradeSource.ctrader && broker?.hasAuthoritativeBrokerCatalog == true);
    if (brokerDiscovered &&
        (!identical(broker, widget.cTrader) ||
            broker?.generation != generation ||
            broker?.canRead != true)) {
      return; // Never carry catalog selections between broker accounts.
    }
    // Preserve a loaded or actively loading chart on reselect. An
    // unpopulated/failed chart can still retry the same exact symbol.
    if (result.source == _symbol.source && result.code == _symbol.code &&
        (_fixture != null || _loading)) {
      final selected = result;
      if (!_loading && selected.spotCatalogAdmitted && !identical(selected, _symbol)) {
        setState(() => _symbol = selected);
      }
      return;
    }
    await _selectSymbol(result);
  }

  bool _timeframeMenuBusy = false;

  Future<void> _timeframe() async {
    if (_timeframeMenuBusy || !widget.active) return;
    _timeframeMenuBusy = true;
    final symbol = _symbol;
    final generation = _context;
    final replay = _replay;
    final broker = widget.cTrader;
    final brokerGeneration = broker?.generation;
    final store = widget.frameFavoriteStore;
    final intervals = _intervalsFor(symbol);
    bool current() => _current(generation) && identical(_symbol, symbol) &&
        identical(_replay, replay) && identical(widget.frameFavoriteStore, store) &&
        (symbol.source != TradeSource.ctrader ||
          (identical(broker, widget.cTrader) && broker?.generation == brokerGeneration));
    try {
      await _chooseTimeframe(symbol, intervals, store, current);
    } finally {
      _timeframeMenuBusy = false;
    }
  }

  Future<void> _chooseTimeframe(
      TradeSymbol symbol, Map<String, int> intervals,
      Preview34FrameFavoriteStore store, bool Function() current) async {
    String? original;
    var readable = false;
    Future<List<String>> readFavorites() async {
      try {
        final raw = await store.read(symbol.source).timeout(const Duration(milliseconds: 600));
        final decoded = Preview34FrameFavorites.decode(raw, intervals.keys);
        original = raw;
        readable = true;
        return decoded;
      } on Object {
        // A local settings error cannot disable the normal frame picker.
        return const [];
      }
    }
    final favoriteRead = readFavorites();
    const manage = 'manage-frame-favorites';
    final result = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'الإطار الزمني', 'Time interval'),
      FutureBuilder<List<String>>(
        future: favoriteRead,
        builder: (panel, saved) {
          final favorites = saved.data ?? const <String>[];
          final labels = (
            previewLabel(panel, 'دقائق', 'Minutes'),
            previewLabel(panel, 'ساعات', 'Hours'),
            previewLabel(panel, 'أيام', 'Days'),
          );
          final groups = <(String, String)>[
            (labels.$1, 'm'),
            (labels.$2, 'h'),
            (labels.$3, 'D'),
          ];
          return Column(
            key: const Key('preview34-interval-groups'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (favorites.isNotEmpty)
                _ChartChoiceGroup(
                  key: const Key('preview34-interval-favorites'),
                  title: previewLabel(panel, 'الأطر المفضلة', 'Favorite intervals'),
                  compact: true,
                  options: [
                    for (final frame in favorites)
                      _ChartChoice(
                        key: Key('preview34-interval-favorite-$frame'),
                        label: frame,
                        selected: frame == _interval,
                        ltr: true,
                        onTap: () => Navigator.pop(panel, frame),
                      ),
                  ],
                ),
              PreviewRow(
                key: const Key('preview34-manage-frame-favorites'),
                title: saved.connectionState == ConnectionState.done && !readable
                    ? previewLabel(panel, 'تعذّرت قراءة المفضلة. أعد فتح القائمة.', 'Favorites unavailable. Reopen to retry.')
                    : previewLabel(panel, 'تعديل الأطر المفضلة', 'Edit favorite intervals'),
                onTap: saved.connectionState == ConnectionState.done && readable
                    ? () => Navigator.pop(panel, manage) : null,
              ),
              for (final (title, suffix) in groups)
                if (intervals.keys.any((frame) => frame.endsWith(suffix)))
                _ChartChoiceGroup(
                  title: title,
                  compact: true,
                  options: [
                    for (final interval in intervals.keys)
                      if (interval.endsWith(suffix))
                        _ChartChoice(
                          key: Key('preview34-interval-option-$interval'),
                          label: interval,
                          selected: interval == _interval,
                          ltr: true,
                          onTap: () => Navigator.pop(panel, interval),
                        ),
                  ],
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (result == null || !current()) return;
    if (result == manage) {
      final favorites = await favoriteRead;
      if (!current()) return;
      final changed = await showPreviewPanel<List<String>>(
        context,
        previewLabel(context, 'الأطر المفضلة', 'Favorite intervals'),
        Preview34FrameFavoriteEditor(
          frames: intervals.keys.toList(growable: false), initial: favorites,
        ),
        fitContent: true,
      );
      if (changed == null || !current()) return;
      try {
        final raw = Preview34FrameFavorites.encode(changed, intervals.keys);
        if (!readable) return;
        await Preview34FrameFavorites.saveIfCurrent(
            store, symbol.source, original, raw, intervals.keys, current);
      } on Object {
        if (current()) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text(previewLabel(context,
              'تعذّر حفظ الأطر المفضلة.', 'Could not save favorite intervals.')),
          ));
        }
      }
      return;
    }
    if (!intervals.containsKey(result) || result == _interval) return;
    final remember = _rememberableFrame(_fixture, symbol, _interval);
    await _market(requested: symbol, selectedInterval: result, rememberInterval: remember);
  }

  String _priceStyleLabel(BuildContext context, ChartKind kind) => previewLabel(
    context,
    switch (kind) {
      ChartKind.line => 'خط الإغلاق',
      ChartKind.bars => 'أعمدة OHLC',
      ChartKind.columns => 'أعمدة السعر',
      _ => kind.label,
    },
    switch (kind) {
      ChartKind.bars => 'Bars',
      ChartKind.candles => 'Candles',
      ChartKind.hollowCandles => 'Hollow candles',
      ChartKind.line => 'Close line',
      ChartKind.markedLine => 'Line with markers',
      ChartKind.steppedLine => 'Step line',
      ChartKind.area => 'Area',
      ChartKind.hlcArea => 'HLC area',
      ChartKind.baseline => 'Baseline',
      ChartKind.columns => 'Columns',
      ChartKind.highLow => 'High–low',
      ChartKind.heikinAshi => 'Heikin-Ashi',
      _ => throw StateError('Unsupported chart presentation'),
    },
  );

  Future<void> _chartType() async {
    final selected = _priceStyle;
    final scope = _context;
    final kind = await showPreviewPanel<ChartKind>(
      context,
      previewLabel(context, 'نوع الشارت', 'Chart type'),
      Builder(builder: (panel) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(previewLabel(panel, 'عرض السعر · هايكين آشي شموع محسوبة',
              'Price display · Heikin-Ashi is synthetic'),
            style: TextStyle(color: PreviewPalette.of(panel).muted, fontSize: 12)),
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, bounds) {
            final scaled = MediaQuery.textScalerOf(context).scale(13);
            final columns = bounds.maxWidth >= (scaled > 17 ? 360 : 284) ? 3 : 2;
            final width = (bounds.maxWidth - 6 * (columns - 1)) / columns;
            return Wrap(spacing: 6, runSpacing: 6, children: [
              for (final style in preview34PriceStyles)
                SizedBox(width: width, child: _PriceStyleTile(
                  key: Key('preview34-type-${style.name}'),
                  kind: style,
                  label: _priceStyleLabel(panel, style),
                  selected: selected == style,
                  onTap: () => Navigator.pop(panel, style),
                )),
            ]);
          }),
          const SizedBox(height: 12),
          _ChartActionsSection(
            label: previewLabel(panel, 'عرض مشتق من الصفقات', 'Trade-derived charts'),
          ),
          if (_rangeAvailable)
            for (final (kind, ar, en) in const [
              (ChartKind.range, 'المدى', 'Range'),
              (ChartKind.renko, 'رينكو التقليدي', 'Traditional Renko'),
              (ChartKind.volumeFootprint, 'بصمة الحجم والبروفايل', 'Volume Footprint & Profile'),
              (ChartKind.volumeCandles, 'شموع الحجم', 'Volume Candles'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _PriceStyleTile(
                  key: Key('preview34-type-${kind.name}'),
                  kind: kind,
                  label: previewLabel(panel, ar, en),
                  detail: previewLabel(panel, 'يتطلب صفقات Binance الموثّقة',
                      'Requires witnessed Binance trades'),
                  selected: false,
                  onTap: () => Navigator.pop(panel, kind),
                ),
              )
          else
            _chartTypeSourceNote(panel,
                'هذه الأنواع تحتاج صفقات Binance المؤهلة في الشارت الحالي، ولا تُحسب من OHLC وحدها.',
                'These views require eligible Binance trades in the current chart, not OHLC alone.'),
          if (_tpoAvailable)
            _PriceStyleTile(
              key: const Key('preview34-type-timePriceOpportunity'),
              kind: ChartKind.timePriceOpportunity,
              label: previewLabel(panel, 'فرصة السعر الزمني', 'Time Price Opportunity'),
              detail: previewLabel(panel, 'اختبار ETHUSDT', 'ETHUSDT pilot'),
              selected: false,
              onTap: () => Navigator.pop(panel, ChartKind.timePriceOpportunity),
            ),
          const SizedBox(height: 12),
          _ChartActionsSection(
            label: previewLabel(panel, 'بُنى السعر التاريخية', 'Historical price structures'),
          ),
          if (_lineBreakAvailable)
            for (final (kind, ar, en) in const [
              (ChartKind.lineBreak, 'كسر الخط', 'Line Break'),
              (ChartKind.kagi, 'كاغي التقليدي', 'Traditional Kagi'),
              (ChartKind.pointAndFigure, 'النقطة والشكل', 'Point & Figure'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _PriceStyleTile(
                  key: Key('preview34-type-${kind.name}'),
                  kind: kind,
                  label: previewLabel(panel, ar, en),
                  detail: previewLabel(panel, 'إغلاقات مؤكدة · للعرض فقط',
                      'Confirmed closes · read-only'),
                  selected: false,
                  onTap: () => Navigator.pop(panel, kind),
                ),
              )
          else
            _chartTypeSourceNote(panel,
                'تظهر بُنى السعر عندما يتوفر نطاق مؤهل من الإغلاقات المؤكدة.',
                'Price structures appear when a qualified closed-candle range is available.'),
        ]),
      )),
      fitContent: true,
    );
    if (kind == ChartKind.timePriceOpportunity) {
      if (mounted && widget.active && _current(scope)) await _showTpoPilot();
      return;
    }
    final tradeKind = switch (kind) {
      ChartKind.range => Preview34BinanceTradeKind.range,
      ChartKind.renko => Preview34BinanceTradeKind.renko,
      ChartKind.volumeFootprint => Preview34BinanceTradeKind.footprint,
      ChartKind.volumeCandles => Preview34BinanceTradeKind.volumeCandles,
      _ => null,
    };
    if (tradeKind != null) {
      if (mounted && widget.active && _current(scope)) {
        await _showBinanceTradeChart(tradeKind);
      }
      return;
    }
    final eventKind = switch (kind) {
      ChartKind.lineBreak => Preview34HistoricalEventKind.lineBreak,
      ChartKind.kagi => Preview34HistoricalEventKind.kagi,
      ChartKind.pointAndFigure => Preview34HistoricalEventKind.pointAndFigure,
      _ => null,
    };
    if (eventKind != null) {
      if (mounted && widget.active && _current(scope)) {
        await _showHistoricalEvents(kind: eventKind);
      }
      return;
    }
    if (mounted && widget.active && _current(scope) && kind != null) {
      // Presentation changes retain context, source, fills, viewport and Replay.
      setState(() => _priceStyle = kind);
    }
  }

  Widget _chartTypeSourceNote(BuildContext context, String ar, String en) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
        child: Text(previewLabel(context, ar, en),
          style: TextStyle(fontSize: 12, height: 1.35,
            color: PreviewPalette.of(context).muted)),
      );

  String _priceInputLabel(BuildContext context, ChartPriceInput input) => switch (input) {
    ChartPriceInput.close => previewLabel(context, 'الإغلاق', 'Close'),
    ChartPriceInput.open => previewLabel(context, 'الافتتاح', 'Open'),
    ChartPriceInput.high => previewLabel(context, 'الأعلى', 'High'),
    ChartPriceInput.low => previewLabel(context, 'الأدنى', 'Low'),
    _ => input.name.toUpperCase(),
  };

  Future<void> _priceInputSettings() async {
    final stamp = _context;
    final lane = _replay;
    final kind = _priceStyle;
    if (!ChartSeriesRenderer.allowsPriceInput(kind)) return;
    final input = await showPreviewPanel<ChartPriceInput>(
      context, previewLabel(context, 'مصدر سعر الرسم', 'Price source'),
      Builder(builder: (panel) => _ChartChoiceGroup(
        title: previewLabel(panel, 'يغيّر العرض فقط', 'Display only'),
        options: [
          for (final choice in ChartPriceInput.values)
            _ChartChoice(
              key: Key('preview34-price-input-${choice.name}'),
              label: _priceInputLabel(panel, choice),
              selected: choice == _priceInput,
              onTap: () => Navigator.pop(panel, choice),
            ),
        ],
      )),
      fitContent: true,
    );
    if (_current(stamp) && identical(lane, _replay) && _priceStyle == kind && input != null) {
      setState(() => _priceInputs[kind] = input);
    }
  }

  Future<void> _baselineSettings() async {
    final stamp = _context;
    final lane = _replay;
    var level = (_baselineLevel * 100).round();
    final result = await showPreviewPanel<int>(
      context,
      previewLabel(context, 'مستوى خط الأساس', 'Base level'),
      StatefulBuilder(builder: (panel, update) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(previewLabel(panel, 'نسبة من ارتفاع محور السعر، دون تغيير الأسعار.',
              'Percent of the vertical price range; prices stay unchanged.')),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            PreviewAction(label: previewLabel(panel, 'خفض المستوى', 'Lower level'),
              icon: Icons.remove, onPressed: level <= 0 ? null :
                  () => update(() => level -= 5)),
            Text('$level%', key: const Key('preview34-baseline-value'),
              textDirection: TextDirection.ltr),
            PreviewAction(label: previewLabel(panel, 'رفع المستوى', 'Raise level'),
              icon: Icons.add, onPressed: level >= 100 ? null :
                  () => update(() => level += 5)),
          ]),
          PreviewAction(key: const Key('preview34-baseline-apply'),
            label: previewLabel(panel, 'تطبيق', 'Apply'), showLabel: true,
            onPressed: () => Navigator.pop(panel, level)),
        ]),
      )),
      fitContent: true,
    );
    if (_current(stamp) && identical(lane, _replay) && _priceStyle == ChartKind.baseline &&
        result != null) setState(() => _baselineLevel = result / 100);
  }

  bool get _canOpenDeepReplay =>
      !_saving && _deepReplay == null && _replay == null &&
      !_loadingHistory &&
      !_loading &&
      _privatePreview == null &&
      _fixture?.script == null &&
      (widget.loadMarket == null || widget.openDeepReplay != null) &&
      _hasMarketHistory(_fixture) &&
      preview34SupportsHistoryJump(_symbol, _interval);

  void _openDeepReplay() {
    if (!_canOpenDeepReplay) return;
    final driver =
        widget.openDeepReplay?.call(_symbol, _interval) ??
        Preview34BinanceDeepReplayDriver(
          symbol: _symbol,
          interval: _interval,
          api: Preview34ClosedCandles(),
          admittedAt: DateTime.now(),
        );
    setState(() {
      _context++;
      _api.cancel();
      _invalidate();
      _deepReplay = driver;
    });
  }

  bool get _lineBreakAvailable =>
      _symbol.source == TradeSource.binance &&
      _hasMarketHistory(_fixture) &&
      _deepReplay == null &&
      _privatePreview == null;

  bool get _binanceTradeAllowed =>
      _replay == null && !_fullSynthetic && _lineBreakAvailable &&
      (widget.loadMarket == null || widget.loadRange != null);

  bool get _rangeAvailable => !_rangeLoading && _binanceTradeAllowed;

  bool get _tpoAvailable =>
      !_rangeLoading && _lineBreakAvailable &&
      _symbol.code == preview34TpoSymbol &&
      (widget.loadMarket == null || widget.loadTpo != null);

  Future<void> _showTpoPilot() async {
    if (!_tpoAvailable) return;
    final scope = _context;
    final settings = await showPreviewPanel<Preview34TpoRequest>(
      context,
      previewLabel(context, 'فرصة السعر الزمني · اختبار ETHUSDT',
          'Time Price Opportunity · ETHUSDT pilot'),
      const Preview34TpoRequestPanel(),
      fitContent: true,
    );
    if (!mounted || !_current(scope) || !_tpoAvailable || settings == null) return;
    final operation = Completer<void>();
    bool current() => _current(scope) && !operation.isCompleted &&
        _lineBreakAvailable && _symbol.code == preview34TpoSymbol;
    setState(() {
      _rangeRequest = operation;
      _status = null;
    });
    final end = settings.startUtcMs + preview34TpoPeriod.inMilliseconds;
    BinanceTpoRestReceipt? receipt;
    try {
      receipt = await (widget.loadTpo?.call(settings, current, operation.future) ??
          BinanceTpoRest.load(
            symbol: preview34TpoSymbol,
            startUtcMs: settings.startUtcMs,
            endUtcMs: end,
            blockMinutes: preview34TpoBlockMinutes,
            rowTicks: settings.rowTicks,
            current: current,
            abort: operation.future,
          ));
      // Validate the result even across the injectable host acceptance port.
      final profile = receipt.profile;
      if (receipt.symbol != preview34TpoSymbol ||
          profile.startUtcMs != settings.startUtcMs || profile.endUtcMs != end ||
          profile.blockMinutes != preview34TpoBlockMinutes ||
          profile.blockCount != 2 || profile.rowTicks != settings.rowTicks) {
        throw const FormatException('Unmatched TPO pilot request');
      }
    } catch (_) {
      receipt = null;
      if (current()) {
        setState(() => _status = previewLabel(context,
            'تعذر التحقق من الفترتين من صفقات ETHUSDT. لم يُفتح شارت TPO.',
            'ETHUSDT trade coverage could not be verified. TPO was not opened.'));
      }
    } finally {
      if (mounted && identical(_rangeRequest, operation)) {
        setState(() => _rangeRequest = null);
      }
    }
    if (!current() || receipt == null) return;
    final qualified = receipt;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Preview34TpoPilot(receipt: qualified)));
  }

  Future<void> _showBinanceTradeChart(Preview34BinanceTradeKind kind) async {
    if (!_rangeAvailable) return;
    final scope = _context;
    final symbol = _symbol;
    final interval = _interval;
    final request = Completer<void>();
    bool current() => _current(scope) &&
        identical(_rangeRequest, request) && !request.isCompleted &&
        _symbol == symbol && _interval == interval &&
        _binanceTradeAllowed;
    setState(() {
      _rangeRequest = request;
      _status = null;
    });
    try {
      final loaded = await (widget.loadRange?.call(symbol) ??
          BinanceTradeRange.load(symbol.code, current: current,
            abort: request.future));
      if (!current()) return;
      if (loaded.symbol != symbol.code) {
        setState(() => _status = previewLabel(context, 'وصل رمز مختلف.',
            'The trade source returned a different symbol.'));
        return;
      }
      // This snapshot is a display lens, not Pine, paper, or Replay input.
      // Keep the existing candle viewport mounted behind it.
      setState(() => _binanceTradeView = (
        kind: kind,
        generation: scope,
        symbol: symbol,
        interval: interval,
        snapshot: loaded,
      ));
    } catch (_) {
      if (current()) {
        setState(() => _status = switch (kind) {
          Preview34BinanceTradeKind.renko => previewLabel(context,
            'تعذر التحقق من صفقات Binance. لم يُفتح شارت رينكو.',
            'Binance trade sequence could not be verified. Renko was not opened.'),
          Preview34BinanceTradeKind.footprint => previewLabel(context,
            'تعذر التحقق من صفقات Binance. لم تُفتح بصمة الحجم.',
            'Binance trade sequence could not be verified. Volume Footprint was not opened.'),
          Preview34BinanceTradeKind.volumeCandles => previewLabel(context,
            'تعذر التحقق من صفقات Binance. لم تُفتح شموع الحجم.',
            'Binance trade sequence could not be verified. Volume Candles was not opened.'),
          Preview34BinanceTradeKind.range => previewLabel(context,
            'تعذر التحقق من صفقات Binance المتتالية. لم يُفتح شارت المدى.',
            'Binance trade sequence could not be verified. Range was not opened.'),
        });
      }
    } finally {
      if (mounted && identical(_rangeRequest, request)) {
        setState(() => _rangeRequest = null);
      }
    }
  }

  ({
    Preview34BinanceTradeKind kind,
    int generation,
    TradeSymbol symbol,
    String interval,
    BinanceTradeRange snapshot,
  })? _binanceTradeView;

  Widget? _binanceTradeBand;
  final _binanceTradePresets = Preview34TradeChartPresets();

  void _closeBinanceTradeBand() {
    if (_binanceTradeBand != null) setState(() => _binanceTradeBand = null);
  }

  void _closeBinanceTradeView() {
    if (_binanceTradeView != null) {
      setState(() {
        _binanceTradeView = null;
        _binanceTradeBand = null;
      });
    }
  }

  Widget? _buildBinanceTradeView() {
    final view = _binanceTradeView;
    if (view == null || !_binanceTradeAllowed ||
        !_current(view.generation) || view.symbol != _symbol ||
        view.interval != _interval) return null;
    final key = ObjectKey(view.snapshot);
    final chart = switch (view.kind) {
      Preview34BinanceTradeKind.footprint => Preview34BinanceFootprint(
        key: key, snapshot: view.snapshot, inlineExit: _closeBinanceTradeView,
        openInlineBand: (buildBand) {
          if (_binanceTradeView == view && _current(view.generation)) {
            setState(() => _binanceTradeBand = buildBand(_closeBinanceTradeBand));
          }
        }),
      Preview34BinanceTradeKind.volumeCandles => Preview34VolumeCandles(
        key: key, snapshot: view.snapshot, inlineExit: _closeBinanceTradeView),
      _ => Preview34BinanceTradeChart(
        key: key, snapshot: view.snapshot, kind: view.kind,
        inlineExit: _closeBinanceTradeView,
        savedTicks: _binanceTradePresets.read(view.kind, view.snapshot),
        savedPin: _binanceTradePresets.readPin(
            view.kind, view.snapshot, view.interval),
        onPinCommitted: (pin) {
          if (_binanceTradeView == view && _current(view.generation)) {
            _binanceTradePresets.commitPin(
                view.kind, view.snapshot, view.interval, pin);
          }
        },
        onTicksCommitted: (ticks) {
          if (_binanceTradeView == view && _current(view.generation)) {
            _binanceTradePresets.commit(view.kind, view.snapshot, ticks);
          }
        }),
    };
    final band = _binanceTradeBand;
    // A band detail is also inline; switching scope discards both together.
    return Stack(fit: StackFit.expand, children: [
      Offstage(
        offstage: band != null,
        child: TickerMode(
          enabled: band == null,
          child: ExcludeFocus(excluding: band != null, child: chart),
        ),
      ),
      if (band != null) band,
    ]);
  }

  final _kagiPresets = Preview34KagiPresets();
  final _lineBreakPresets = Preview34LineBreakPresets();
  final _pointFigurePresets = Preview34PointFigurePresets();
  ({
    Preview34HistoricalEventKind kind,
    int generation,
    String source,
    String interval,
    List<PineChartCandle> candles,
  })? _historicalEventView;

  Future<void> _showHistoricalEvents({
    Preview34HistoricalEventKind kind = Preview34HistoricalEventKind.lineBreak,
  }) async {
    if (!_lineBreakAvailable) return;
    final fixture = _fixture!;
    // The event lens is an explained read-only view of the current closed
    // source snapshot. Its synthetic indices never enter source-time sessions.
    setState(() {
      _historicalEventView = (
        kind: kind,
        generation: _context,
        source: fixture.symbol,
        interval: _interval,
        candles: List<PineChartCandle>.unmodifiable(fixture.candles),
      );
    });
  }

  void _closeHistoricalEvent() {
    if (_historicalEventView != null) {
      setState(() => _historicalEventView = null);
    }
  }

  Widget? _buildHistoricalEvent() {
    final view = _historicalEventView;
    if (view == null || !_lineBreakAvailable || !_current(view.generation) ||
        view.source != _fixture?.symbol || view.interval != _interval) {
      return null;
    }
    final kagi = view.kind == Preview34HistoricalEventKind.kagi;
    final scope = (symbol: view.source, interval: view.interval);
    final preset = kagi ? _kagiPresets.forScope(scope) : preview34DefaultKagiPreset;
    final fixture = _fixture!;
    bool canFocusCurrentPane(PineChartCandle row) {
      if (!_current(view.generation) || !identical(fixture, _fixture) ||
          _interval != view.interval || !_canKeepRawSpot(fixture) ||
          !_lineBreakAvailable || _loading || _marketIssue != null ||
          _lanes.isNotEmpty || _binanceTradeView != null || !row.confirmed) {
        return false;
      }
      return fixture.ownsConfirmedPreviewCandle(row);
    }

    bool canLocate(PineChartCandle row) =>
        _historicalEventView == view && canFocusCurrentPane(row);

    void locate(PineChartCandle row) {
      if (!canLocate(row)) return;
      setState(() {
        _historicalEventView = null;
        _priceStyle = ChartKind.candles;
      });
      // Keep the raw pane mounted. Dispatch only after it is visible again,
      // and revalidate the original admitted row and market scope.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!canFocusCurrentPane(row) || _historicalEventView != null ||
            _priceStyle != ChartKind.candles) return;
        _strategyCandleFocus.value = row;
        _strategyCandleFocus.value = null;
      });
    }

    return Preview34HistoricalEventRoute(
      key: ValueKey((view.kind, view.generation, scope)),
      symbol: view.source,
      interval: view.interval,
      source: view.candles,
      kind: view.kind,
      lineBreakPreset: _lineBreakPresets.forScope(scope),
      onLineBreakPresetCommitted:
          view.kind != Preview34HistoricalEventKind.lineBreak ? null : (value) {
        if (mounted && widget.active && _current(view.generation) &&
            _historicalEventView == view && _fixture?.symbol == scope.symbol &&
            _interval == scope.interval) {
          _lineBreakPresets.commit(scope, value);
        }
      },
      pointFigurePreset: _pointFigurePresets.forScope(scope),
      onPointFigurePresetCommitted:
          view.kind != Preview34HistoricalEventKind.pointAndFigure ? null : (value) {
        if (mounted && widget.active && _current(view.generation) &&
            _historicalEventView == view && _fixture?.symbol == scope.symbol &&
            _interval == scope.interval) {
          _pointFigurePresets.commit(scope, value);
        }
      },
      kagiPreset: preset,
      kagiSavedZoom: _kagiPresets.zoomFor(scope),
      onKagiZoomCommitted: !kagi ? null : (zoom) {
        if (_current(view.generation) && _historicalEventView == view &&
            _fixture?.symbol == scope.symbol && _interval == scope.interval) {
          _kagiPresets.commitZoom(scope, zoom);
        }
      },
      inlineExit: _closeHistoricalEvent,
      canLocateCandle: canLocate,
      onLocateCandle: locate,
      kagiWitness: kagi ? _kagiPresets.witnessFor(scope) : null,
      onKagiWitnessCommitted: !kagi ? null : (witness) {
        if (mounted && widget.active && _current(view.generation) &&
            _historicalEventView == view && _fixture?.symbol == scope.symbol &&
            _interval == scope.interval) {
          _kagiPresets.commitWitness(scope, witness);
        }
      },
      onKagiPresetCommitted: !kagi ? null : (value) {
        if (mounted && widget.active && _current(view.generation) &&
            _historicalEventView == view && _fixture?.symbol == scope.symbol &&
            _interval == scope.interval) {
          _kagiPresets.commit(scope, value);
        }
      },
    );
  }

  Future<void> _showSymbolDetails() async {
    final fixture = _fixture;
    final symbol = _symbol;
    final interval = _interval;
    final replay = _replay;
    final venue = symbol.source == TradeSource.binance ? 'BINANCE' : 'CTRADER';
    final connection = venue == 'CTRADER' ? widget.cTrader : null;
    final generation = connection?.generation;
    final minutes = _intervalsFor(symbol)[interval];
    final expectedFrame = interval == '1D' || interval == '1W'
        ? interval : '$minutes';
    PineChartCandle? closed;
    if (!_fullSynthetic &&
        _deepReplay == null &&
        !_loading &&
        _marketIssue == null &&
        fixture != null &&
        fixture.script == null &&
        fixture.symbol == '$venue:${symbol.code}' &&
        (fixture.timeframe == expectedFrame ||
            (widget.loadMarket != null && fixture.timeframe == interval)) &&
        (venue != 'CTRADER' || connection?.canRead == true)) {
      if (replay == null) {
        final visible = fixture.previewCandles;
        if (visible.isNotEmpty && visible.last.confirmed) closed = visible.last;
      } else {
        final requested = _visibleReplayLimit(replay);
        final rendered = replay.frame?.cursor ?? requested;
        final cursor = requested < rendered ? requested : rendered;
        if (cursor > 0 && cursor <= fixture.candles.length) {
          final candidate = fixture.candles[cursor - 1];
          if (candidate.confirmed) closed = candidate;
        }
      }
    }
    if (_playing) setState(_stopPlaying);
    final syntheticDisplay = _priceStyle == ChartKind.heikinAshi;
    final stamp = _context;
    final witness = closed;
    bool canLocate() =>
        _current(stamp) && symbol.source == TradeSource.binance &&
        !_fullSynthetic && replay == null && _replay == null &&
        _deepReplay == null && _privatePreview == null &&
        _binanceTradeView == null && _historicalEventView == null &&
        !_loading && _marketIssue == null && _priceStyle == ChartKind.candles &&
        identical(_symbol, symbol) && _interval == interval &&
        identical(_fixture, fixture) && _canKeepRawSpot(fixture) &&
        fixture != null && witness != null &&
        fixture.ownsConfirmedPreviewCandle(witness);
    final offerLocate = canLocate();
    Widget snapshot(bool valid) => Preview34SymbolDetails(
      symbol: symbol,
      interval: interval,
      closed: valid ? closed : null,
      replay: replay != null,
      syntheticDisplay: syntheticDisplay,
      canLocate: valid && offerLocate ? canLocate : null,
    );
    final route = MaterialPageRoute<bool>(builder: (_) {
      if (connection == null) return snapshot(true);
      return ListenableBuilder(
        listenable: connection,
        builder: (_, child) => snapshot(
          _current(stamp) && connection.canRead &&
              connection.generation == generation,
        ),
      );
    });
    final locate = await Navigator.of(context).push<bool>(route);
    if (locate != true || !canLocate()) return;
    // Popping returns a value before the reverse animation retires the
    // details route. The drawing pane rejects focus while offstage.
    await route.completed;
    if (!canLocate()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!canLocate() || ModalRoute.of(context)?.isCurrent != true) return;
      _strategyCandleFocus.value = witness;
      _strategyCandleFocus.value = null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _canCompareIntervals => _mayUseSavedStyle &&
      !_loadingHistory && _compareRetirement == null &&
      Ep40MtfLayout.supports(_symbol, _interval, _fixture);

  Future<void> _showIntervalComparison() async {
    if (!_canCompareIntervals) return;
    final source = _fixture!;
    final snapshot = PreviewFixture(source.label, source.symbol, source.timeframe,
        List.unmodifiable(source.candles), const [], null);
    final symbol = _symbol;
    final interval = _interval;
    final stamp = _context;
    final retired = _compareRetirement = Completer<void>();
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Ep40MtfLayout(
          symbol: symbol, interval: interval, fixture: snapshot,
          retired: retired.future,
          current: () => _current(stamp) && !retired.isCompleted,
        ),
      ));
    } finally {
      if (identical(_compareRetirement, retired)) _compareRetirement = null;
      if (!retired.isCompleted) retired.complete();
    }
  }

  bool get _canCompareMarkets =>
      widget.active &&
      !_loading &&
      !_fullSynthetic &&
      _replay == null &&
      _deepReplay == null &&
      _marketIssue == null &&
      _compareRetirement == null &&
      Preview34CompareFrame.fromInterval(_interval) != null &&
      _symbol.source == TradeSource.binance &&
      (_symbol.code == 'BTCUSDT' || _symbol.code == 'ETHUSDT') &&
      _fixture?.script == null &&
      _fixture?.symbol == 'BINANCE:${_symbol.code}' &&
      _fixture?.timeframe == Preview34CompareFrame.fromInterval(_interval)?.pine &&
      _fixture?.feeds.isEmpty == true &&
      (_fixture?.previewCandles.length ?? 0) >= 8;

  Future<void> _showMarketComparison() async {
    if (!_canCompareMarkets) return;
    final fixture = _fixture!;
    final frame = Preview34CompareFrame.fromInterval(_interval)!;
    final scope = _context;
    final snapshot = PreviewFixture(fixture.label, fixture.symbol,
      fixture.timeframe, List.unmodifiable(fixture.previewCandles), const [], null);
    final cutoff = snapshot.candles.last.closeUtcMs;
    final peer = tradeSymbols.firstWhere((item) =>
      item.code == (_symbol.code == 'BTCUSDT' ? 'ETHUSDT' : 'BTCUSDT'));
    final retired = _compareRetirement = Completer<void>();
    Preview34ClosedCandles? transport;
    final loader = widget.loadMarket;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Preview34MarketCompare(
          primary: snapshot,
          researchWorkspace: widget.researchWorkspace,
          companion: 'BINANCE:${peer.code}',
          cutoff: cutoff,
          retired: retired.future,
          current: () => _current(scope) && !retired.isCompleted,
          cancel: () => transport?.close(),
          loadPeer: () async {
            if (!_current(scope) || retired.isCompleted) {
              throw StateError('Market comparison expired');
            }
            if (loader != null) return loader(peer, frame.interval);
            // Use the existing strictly pinned closed transport; no Replay
            // session, commands or market actions occur on this route.
            final rows = await (transport ??= Preview34ClosedCandles())
                .loadReplayPageAt(peer, frame.interval, cutoff);
            return PreviewFixture('Binance Spot', 'BINANCE:${peer.code}', frame.pine,
              List.unmodifiable([
                for (final row in rows)
                  PineChartCandle(row.candle, row.timestamp,
                    row.timestamp + frame.stepMs),
              ]), const [], null);
          },
        ),
      ));
    } finally {
      transport?.close();
      if (identical(_compareRetirement, retired)) _compareRetirement = null;
      if (!retired.isCompleted) retired.complete();
    }
  }

  bool get _paperAvailable =>
      !_loading && !_rangeLoading && _binanceTradeView == null &&
      _deepReplay == null && _historicalEventView == null &&
      _privatePreview == null && _priceStyle != ChartKind.heikinAshi &&
      _symbol.source == TradeSource.binance &&
      LedgerEntry.usdQuotedSymbols.contains(_symbol.code) &&
      (widget.loadMarket == null ||
          widget.paperQuoteProvider != null && widget.paperJournalStore != null) &&
      _hasMarketHistory(_fixture);

  Future<void> _openLocalPaper({bool showJournal = false}) async {
    if (_paperOpening || !_paperAvailable) return;
    if (_levels.isNotEmpty) setState(_clearLevels);
    _paperOpening = true;
    final stamp = _context;
    final symbol = _symbol;
    bool current() => mounted && _current(stamp) && _paperAvailable;
    final journal = _paperJournal ??= PaperJournalController(
      store: widget.paperJournalStore ?? SqlitePaperJournalStore(),
    );
    try {
      await journal.refresh();
      if (!current()) return;
      if (journal.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          previewLabel(context, 'الدفتر المحلي غير متاح', 'Local journal unavailable'),
        )));
        return;
      }
      final service = PaperTradeService(
        quotes: widget.paperQuoteProvider ?? const BinancePaperQuoteProvider(),
        journal: journal,
        contextCurrent: current,
      );
      final arabic = Localizations.localeOf(context).languageCode == 'ar';
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => showJournal
            ? Preview34PaperJournal(symbol: symbol, service: service)
            : PaperOrderSheet(symbol: symbol, service: service, arabic: arabic),
      );
    } finally {
      _paperOpening = false;
    }
  }

  void Function()? _detachQuantLauncher;
  ValueNotifier<bool>? _quantRetirement;
  bool _quantOpening = false;

  bool get _quantNativeAvailable =>
      widget.active &&
      _native is NativePreview34PineSession &&
      _symbol.source == TradeSource.binance &&
      PreviewQuantResearchScope(_symbol.code, _interval).timeframeMs != null &&
      _canKeepRawSpot(_fixture) &&
      !_fullSynthetic && _replay == null && _deepReplay == null &&
      !_loading && _marketIssue == null && _privatePreview == null &&
      (_workspace?.scripts.any((s) => s.kind == PineLaneKind.strategy) ?? false);

  Future<void> _openQuantNative() async {
    if (_quantOpening || !_quantNativeAvailable) return;
    final stamp = _context;
    final symbol = _symbol;
    final interval = _interval;
    final session = _native;
    if (session is! NativePreview34PineSession || _workspace == null) return;
    _quantOpening = true;
    try {
      await _pushQuantEntry(context, PreviewQuantResearchScope(symbol.code, interval),
        session, _workspace!, () => _current(stamp) && _quantNativeAvailable &&
            identical(symbol, _symbol) && interval == _interval);
    } finally {
      _quantOpening = false;
    }
  }

  Future<PreviewQuantLaunch> _openDirectQuant(
    BuildContext from,
    PreviewQuantResearchScope scope,
    bool Function() current,
  ) async {
    if (scope.timeframeMs == null) return PreviewQuantLaunch.unavailable;
    return _withDirectQuant(from, current, (session, workspace, retired, owns) async {
      if (!workspace.scripts.any((s) => s.kind == PineLaneKind.strategy)) {
        return PreviewQuantLaunch.noStrategy;
      }
      await _pushQuantEntry(from, scope, session, workspace, owns,
        retirement: retired);
      return PreviewQuantLaunch.opened;
    });
  }

  Future<PreviewQuantLaunch> _openDirectQuantSavedRuns(
    BuildContext from, bool Function() current,
  ) => _withDirectQuant(from, current, (session, workspace, retired, owns) async {
    final saved = await QuantNativeReportStore().listForWorkspace(workspace.scripts);
    if (!from.mounted || !owns() || ModalRoute.of(from)?.isCurrent != true) {
      return PreviewQuantLaunch.unavailable;
    }
    final route = MaterialPageRoute<void>(builder: (_) => Preview34QuantSavedRuns(
      runs: saved, current: owns, retirement: retired,
    ));
    await Navigator.of(from).push<void>(route);
    retired.value = true;
    await route.completed;
    return PreviewQuantLaunch.opened;
  });

  Future<PreviewQuantLaunch> _withDirectQuant(
    BuildContext from,
    bool Function() current,
    Future<PreviewQuantLaunch> Function(NativePreview34PineSession,
       PineWorkspaceSnapshot, ValueNotifier<bool>, bool Function()) use,
  ) async {
    if (_quantOpening) return PreviewQuantLaunch.busy;
    if (!mounted || !from.mounted || !current() ||
        ModalRoute.of(from)?.isCurrent != true ||
        defaultTargetPlatform != TargetPlatform.android) {
      return PreviewQuantLaunch.unavailable;
    }
    // No chart activation or market load. Reuse the manager and replay lease.
    _quantOpening = true;
    final retired = ValueNotifier(false);
    _quantRetirement = retired;
    try {
      final session = await _session();
      if (!mounted || !from.mounted || retired.value || !current() ||
          ModalRoute.of(from)?.isCurrent != true ||
          session is! NativePreview34PineSession) {
        return PreviewQuantLaunch.unavailable;
      }
      final workspace = _workspace;
      if (workspace == null) return PreviewQuantLaunch.unavailable;
      bool owns() => mounted && from.mounted && !retired.value && current() &&
        identical(_native, session) && identical(_workspace, workspace);
      return await use(session, workspace, retired, owns);
    } on Object {
      return PreviewQuantLaunch.unavailable;
    } finally {
      if (identical(_quantRetirement, retired)) _quantRetirement = null;
      // A pop resolves before its animation disposes the child. The route
      // still owns the listener until then; retire immediately, dispose when
      // the owning entry route completes.
      retired.value = true;
      retired.dispose();
      _quantOpening = false;
    }
  }

  Future<void> _pushQuantEntry(
    BuildContext from,
    PreviewQuantResearchScope scope,
    NativePreview34PineSession session,
    PineWorkspaceSnapshot workspace,
    bool Function() scopeActive, {
    ValueNotifier<bool>? retirement,
  }) async {
    final frame = scope.timeframeMs;
    if (frame == null) return;
    final store = QuantNativeReportStore();
    bool current() => mounted && from.mounted && scopeActive() &&
        retirement?.value != true && identical(_native, session) &&
        identical(_workspace, workspace);
    final route = MaterialPageRoute<void>(builder: (_) => Preview34QuantNativeEntry(
      scripts: workspace.scripts, symbol: scope.symbol, interval: scope.interval,
      current: current, retirement: retirement,
      discover: (script, cancellation) => session.discoverDeepBacktest(
        spotSymbol: scope.symbol, timeframeMs: frame, script: script,
        cancellation: cancellation, current: current,
      ),
      save: (script, receipt) => store.save(
        symbol: scope.symbol, timeframeMs: frame, script: script, receipt: receipt,
      ),
      read: (script) => store.read(
        symbol: scope.symbol, timeframeMs: frame, script: script,
      ),
    ));
    await Navigator.of(from).push(route);
    retirement?.value = true;
    await route.completed;
  }

  bool get _mayUseSavedStyle =>
      widget.active && _symbol.admittedPublicSpotFeed &&
      _fixture?.symbol == 'BINANCE:${_symbol.code}' && _fixture?.script == null &&
      preview34Timeframes.containsKey(_interval) && !_loading && _marketIssue == null &&
      _replay == null && _deepReplay == null && _privatePreview == null && !_fullSynthetic;

  Preview34SavedStyle get _currentStyle => (
    kind: _priceStyle,
    baselinePercent: (_baselineLevel * 100).round(),
    input: ChartSeriesRenderer.allowsPriceInput(_priceStyle)
        ? _priceInput : ChartPriceInput.close,
  );

  Future<void> _savedStyleAction({required bool save}) async {
    if (!_mayUseSavedStyle) return;
    final stamp = _context;
    final symbol = _symbol.code;
    final interval = _interval;
    final before = _currentStyle;
    bool owns() => _current(stamp) && _mayUseSavedStyle && _symbol.code == symbol &&
        _interval == interval && _currentStyle == before;
    const store = Preview34ChartStyleStore();
    void status(String ar, String en) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(previewLabel(context, ar, en))),
      );
    }
    try {
      if (save) {
        if (await store.save(symbol, interval, before, owns) && owns()) {
          status('حُفظ المظهر لهذا الرمز والفريم.', 'Appearance saved for this symbol and timeframe.');
        }
        return;
      }
      final stored = await store.read(symbol, interval);
      if (!owns()) return;
      if (stored == null) {
        status('لا يوجد مظهر محفوظ لهذا الرمز والفريم.', 'No appearance saved for this symbol and timeframe.');
        return;
      }
      setState(() {
        _priceStyle = stored.kind;
        _baselineLevel = stored.baselinePercent / 100;
        _priceInputs[stored.kind] = stored.input;
      });
      status('استُعيد مظهر الشارت.', 'Chart appearance restored.');
    } on Object {
      if (owns()) status('تعذّر استخدام المظهر المحفوظ؛ بقي الشارت كما هو.',
          'Saved appearance unavailable; the chart was not changed.');
    }
  }

  Future<void> _chartResearch() async {
    if (!_researchAvailable) return;
      // Keep the selected prefix fixed while the assistant is on top.
      if (_playing) setState(_stopPlaying);
      final fixture = _fixture!;
      final frame = _replay?.frame;
      if (frame != null &&
          (frame.cursor < 2 || frame.cursor > fixture.candles.length)) return;
      final bars = frame == null ? fixture.previewCandles :
          fixture.candles.take(frame.cursor).toList(growable: false);
      final studies = [
        if (frame == null)
          for (final lane in _lanes)
            if (preview34ManagedStudy(lane.script) case final item?)
              Preview34Study.historical(item, lane, bars),
        if (frame != null)
          for (final script in _activeWorkspace?.enabled ?? const <PineWorkspaceScript>[])
            if (preview34ManagedStudy(script) case final item?)
              Preview34Study.replay(item, frame, fixture.candles),
      ];
      final interval = _interval;
      final scripts = _workspace?.scripts;
      final stamp = _context;
      bool current() => _current(stamp) && _researchAvailable &&
          identical(fixture, _fixture) && interval == _interval && frame == _replay?.frame;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => ChartResearch(symbol: fixture.symbol, source: fixture.label,
          interval: interval, step: preview34Timeframes[interval]! * 60000,
          replay: frame != null, bars: bars, studies: studies,
          readPortfolio: frame != null || !_deskEligible ? null : () async {
            final desk = await _deskService(current);
            final book = await desk.paperPortfolio();
            final halted = await desk.deskHalted();
            if (!current()) throw StateError('retired');
            return (book, halted);
          },
          readAgents: frame != null || scripts == null || bars.isEmpty ||
              !PreviewQuantResearchTransport.enabled ||
              !const ['BINANCE:BTCUSDT', 'BINANCE:ETHUSDT'].contains(fixture.symbol)
              ? null : (active) => chartAgentReview(
                symbol: fixture.symbol, interval: interval, scripts: scripts,
                closeMs: bars.last.closeUtcMs, current: () => active() && current()),
          readRuns: frame != null || scripts == null ? null : () async {
            final runs = await QuantNativeReportStore().listForWorkspace(scripts);
            if (!current()) throw StateError('retired');
            return runs.where((r) => 'BINANCE:${r.symbol}' == fixture.symbol &&
                r.interval == interval && r.receipt.broker != null).toList();
          }),
      ));
  }

  Timer? _levelsExpiry;
  int? _levelsContext;
  List<({String label, double price, Color color})> _levels = const [];

  void _clearLevels() {
    _levelsExpiry?.cancel();
    _levelsContext = null;
    _levels = const [];
  }

  bool get _levelsEligible => _deskEligible && _replay == null &&
      !_fullSynthetic && _fixture?.symbol == 'BINANCE:${_symbol.code}' &&
      _fixture?.script == null && widget.loadMarket == null;

  Future<void> _toggleLevels() async {
    if (_paperOpening || !_levelsEligible) return;
    if (_levelsContext == _context) {
      setState(_clearLevels);
      return;
    }
    final stamp = _context;
    final code = _symbol.code;
    bool current() => _current(stamp) && _levelsEligible && code == _symbol.code;
    if (_levels.isNotEmpty) setState(_clearLevels);
    _paperOpening = true;
    final colors = Theme.of(context).colorScheme;
    try {
      final desk = await _deskService(current);
      if (!current()) return;
      final snapshot = await desk.paperPortfolio();
      if (!current()) return;
      final lines = paperChartLevels(snapshot, code, colors);
      setState(() {
        _clearLevels();
        if (lines.isEmpty) return;
        _levelsContext = stamp;
        _levels = lines;
        _levelsExpiry = Timer(const Duration(seconds: 30), () {
          if (mounted) setState(_clearLevels);
        });
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        lines.isEmpty
          ? previewLabel(context,'لا يوجد مركز افتراضي لهذا الرمز','No paper position for this symbol')
          : previewLabel(context,'لقطة محاكاة لمدة 30 ثانية ضمن نطاق السعر الظاهر',
              '30-second paper snapshot · visible price range only'))));
    } on Object {
      if (current()) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          previewLabel(context,'تعذر قراءة المراكز','Positions unavailable'))));
      }
    } finally {
      _paperOpening = false;
    }
  }

  bool get _deskEligible => _paperAvailable && deskPaperSymbols.contains(_symbol.code) &&
      (widget.paperJournalStore == null || widget.paperJournalStore is SqlitePaperJournalStore);

  Future<PaperTradeService> _deskService(bool Function() current) async {
    if (!current() || !_deskEligible) throw StateError('desk retired');
    final journal = _paperJournal ??= PaperJournalController(
      store: widget.paperJournalStore ?? SqlitePaperJournalStore());
    await journal.refresh();
    if (!current() || journal.error != null) throw StateError('unavailable');
    return PaperTradeService(
      quotes: widget.paperQuoteProvider ?? const DeskBinancePaperQuoteProvider(),
      journal: journal, contextCurrent: current);
  }

  Future<void> _openChartDesk() async {
    if (_paperOpening || !_deskEligible) return;
    final stamp = _context;
    final code = _symbol.code;
    bool current() => _current(stamp) && _deskEligible && code == _symbol.code;
    if (_levels.isNotEmpty) setState(_clearLevels);
    _paperOpening = true;
    try {
      final service = await _deskService(current);
      if (!mounted || !current()) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Preview34QuantPaperDesk(
          initialCode: code, service: service, current: current)));
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          previewLabel(context,'تعذر فتح دفتر المحاكاة','Paper journal unavailable'))));
      }
    } finally {
      _paperOpening = false;
    }
  }

  bool get _liveDepthAvailable => _mayUseSavedStyle && _researchAvailable &&
      !_rangeLoading && (widget.loadMarket == null || widget.openDepth != null);

  Future<void> _openSpotDepth() async {
    if (!_liveDepthAvailable) return;
    final stamp = _context;
    final symbol = _symbol;
    final interval = _interval;
    bool current() => _current(stamp) && _liveDepthAvailable &&
        _symbol.code == symbol.code && _interval == interval;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Preview34SpotDepth(symbol: symbol, current: current,
          open: widget.openDepth ?? openPreviewTickerSocket),
    ));
  }

  Future<String?> _workspaceDeck() {
    ChartCommand item(String id, IconData icon, String ar, String en) =>
        (id: id, icon: icon, ar: ar, en: en);
    return showPreviewPanel<String>(context, '${_symbol.code} · $_interval',
      ChartWorkspaceDeck(sections: [
        ('مساحة التحليل','Analysis',[
          if (_researchAvailable)
            item('assistant', Icons.insights, 'مساعد الشارت','Chart assistant'),
          if (_spotAlertContext)
            item('spot-alerts', Icons.notifications_outlined, 'تنبيهات الإغلاق','Close alerts'),
          if (_canCompareIntervals)
            item('mtf', Icons.view_agenda_outlined, 'إطاران متزامنان','Synced intervals'),
          item('scripts', Icons.code, 'محرر Pine','Pine editor'),
          if (_fixture?.script == null && _replay == null && !_fullSynthetic)
            item('library', Icons.stacked_line_chart, 'المؤشرات','Indicators'),
          if (_replay == null)
            item('results', Icons.analytics_outlined, 'نتائج الاستراتيجية','Strategy results'),
          if (_quantNativeAvailable)
            item('quant_native', Icons.science_outlined, 'مختبر الأبحاث','Quant Lab'),
          if (_canOpenDeepReplay)
            item('deep_replay', Icons.history, 'إعادة تاريخية','Deep Replay'),
        ]),
        ('تدفق الصفقات','Order flow',[
          if (_liveDepthAvailable)
            item('spot-depth', Icons.view_column_outlined, 'دفتر الأوامر والسيولة', 'DOM & liquidity'),
          if (_rangeAvailable) ...[
            item('footprint', Icons.grid_view, 'بصمة التداول','Footprint'),
            item('volume', Icons.bar_chart, 'شموع الحجم','Volume candles'),
            item('range', Icons.swap_vert, 'المدى','Range'),
            item('renko', Icons.stairs_outlined, 'رينكو','Renko'),
          ],
          if (_tpoAvailable) item('tpo',Icons.view_week_outlined,'ملف الوقت','TPO'),
        ]),
        ('المحاكاة فقط','Simulation only',[
          if (_levelsEligible) item('levels', Icons.horizontal_rule,
              _levelsContext == _context ? 'إخفاء مستويات المحاكاة' : 'عرض مستويات المحاكاة',
              _levelsContext == _context ? 'Hide paper levels' : 'Show paper levels'),
          if (_deskEligible) item('desk',Icons.account_balance_wallet_outlined,'المراكز والمخاطر','Positions & risk'),
          if (_paperAvailable) item('paper_journal',Icons.receipt_long_outlined,'سجل التنفيذ','Execution journal'),
        ]),
      ]),fitContent: true);
  }

  Future<void> _chartActions({bool appearanceOnly = false}) async {
    final stamp = _context;
    var action = await showPreviewPanel<String>(
      context,
      appearanceOnly
          ? previewLabel(context, 'مظهر الشارت', 'Chart appearance')
          : previewLabel(context, 'أدوات الشارت', 'Chart actions'),
      Builder(
        builder: (panel) => Column(
          children: [
            _ChartActionsSection(
              key: const Key('preview34-chart-display-section'),
              label: appearanceOnly
                  ? previewLabel(panel, 'نوع الرسم ومصدر السعر', 'Style and price source')
                  : previewLabel(panel, 'العرض والبيانات', 'Display and data'),
            ),
            PreviewRow(
              key: const Key('preview34-chart-type-row'),
              title: previewLabel(panel, 'نوع الشارت', 'Chart type'),
              trailing: Padding(
                padding: const EdgeInsetsDirectional.only(end: 16),
                child: SizedBox(width: 24, height: 24, child: CustomPaint(
                  painter: ChartKindGlyphPainter(kind: _priceStyle,
                    color: PreviewPalette.of(panel).muted),
                )),
              ),
              subtitle: _priceStyleLabel(panel, _priceStyle),
              onTap: () => Navigator.pop(panel, 'chart_type'),
            ),
            if (!appearanceOnly) ...[
              PreviewRow(
                key: const Key('preview34-symbol-details-option'),
                title: previewLabel(panel, 'تفاصيل الرمز', 'Symbol details'),
                subtitle: previewLabel(panel, 'المصدر وآخر شمعة مغلقة',
                  'Source and last closed candle'),
                onTap: () => Navigator.pop(panel, 'symbol_details'),
              ),
              if (_paperAvailable)
                PreviewRow(
                  key: const Key('preview34-chart-paper-local'),
                  title: previewLabel(panel, 'تداول تجريبي محلي', 'Local paper trading'),
                  subtitle: previewLabel(panel, 'دفتر الهاتف فقط، دون أوامر لدى الوسيط',
                    'Device journal only. No broker orders.'),
                  onTap: () => Navigator.pop(panel, 'paper_local'),
                ),
              if (_paperAvailable)
                PreviewRow(
                  key: const Key('preview34-chart-paper-journal'),
                  title: previewLabel(panel, 'دفتر المحاكاة المحلي', 'Local paper journal'),
                  onTap: () => Navigator.pop(panel, 'paper_journal'),
                ),
              if (_canCompareMarkets)
                PreviewRow(
                  key: const Key('preview34-compare-option'),
                  title: previewLabel(panel, 'مقارنة الأسواق', 'Market comparison'),
                  subtitle: 'BTCUSDT / ETHUSDT · $_interval',
                  onTap: () => Navigator.pop(panel, 'market_compare'),
                ),
              if (_lineBreakAvailable)
                PreviewRow(
                  key: const Key('preview34-open-line-break'),
                  title: previewLabel(panel, 'كسر الخط', 'Line Break'),
                  subtitle: previewLabel(panel, 'معاينة بخطوط الإغلاق المؤكدة',
                    'Confirmed close-only preview'),
                  onTap: () => Navigator.pop(panel, 'line_break'),
                ),
            ],
            if (ChartSeriesRenderer.allowsPriceInput(_priceStyle))
              PreviewRow(
                key: const Key('preview34-price-input-settings'),
                title: previewLabel(panel, 'مصدر سعر الرسم', 'Price source'),
                subtitle: _priceInputLabel(panel, _priceInput),
                onTap: () => Navigator.pop(panel, 'price_input'),
              ),
            if (_mayUseSavedStyle) ...[
              PreviewRow(
                key: const Key('preview34-chart-save-style'),
                title: previewLabel(panel, 'حفظ المظهر الحالي', 'Save current appearance'),
                subtitle: '${_symbol.code} · $_interval',
                onTap: () => Navigator.pop(panel, 'save_style'),
              ),
              PreviewRow(
                key: const Key('preview34-chart-restore-style'),
                title: previewLabel(panel, 'استعادة المظهر المحفوظ', 'Restore saved appearance'),
                subtitle: previewLabel(panel, 'نوع الشارت ومصدر السعر وخط الأساس',
                    'Chart type, price source and baseline'),
                onTap: () => Navigator.pop(panel, 'restore_style'),
              ),
            ],
            if (_priceStyle == ChartKind.baseline)
              PreviewRow(
                key: const Key('preview34-baseline-settings'),
                title: previewLabel(panel, 'مستوى خط الأساس', 'Base level'),
                subtitle: '${(_baselineLevel * 100).round()}%',
                onTap: () => Navigator.pop(panel, 'baseline_settings'),
              ),
            if (!appearanceOnly) ...[
              PreviewRow(
                title: previewLabel(panel, 'تحديث الشموع', 'Reload candles'),
                onTap: () => Navigator.pop(panel, 'refresh'),
              ),
              _ChartActionsSection(
                key: const Key('preview34-chart-analysis-section'),
                label: previewLabel(
                  panel,
                  'المحاكاة والإعادة',
                  'Analysis and replay',
                ),
              ),
              PreviewRow(
                title: previewLabel(panel, 'نتائج المحاكاة', 'Strategy results'),
                onTap: _replay == null
                    ? () => Navigator.pop(panel, 'results')
                    : null,
              ),
              if (_quantNativeAvailable)
                PreviewRow(
                  key: const Key('preview34-quant-native-option'),
                  title: previewLabel(panel, 'اختبار Quant Lab', 'Quant Lab backtest'),
                  subtitle: previewLabel(panel, 'استراتيجيات Pine المحفوظة',
                      'Saved Pine strategies'),
                  onTap: () => Navigator.pop(panel, 'quant_native'),
                ),
              if (_canOpenDeepReplay)
                PreviewRow(
                  key: const Key('preview34-deep-replay-option'),
                  title: previewLabel(
                    panel,
                    'Replay التاريخي',
                    'Historical Replay',
                  ),
                  subtitle: previewLabel(
                    panel,
                    'شموع Binance مغلقة فقط',
                    'Closed Binance candles only',
                  ),
                  onTap: () => Navigator.pop(panel, 'deep_replay'),
                ),
              if (PreviewFullReplayClient.enabled)
                PreviewRow(
                  key: const Key('preview34-full-context-option'),
                  title: previewLabel(
                    panel,
                    'Replay الكامل (اصطناعي)',
                    'Full Replay (synthetic)',
                  ),
                  onTap: () => Navigator.pop(panel, 'synthetic'),
                ),
              PreviewRow(
                title: previewLabel(panel, 'متقدم', 'Advanced'),
                onTap: () => Navigator.pop(panel, 'advanced'),
              ),
            ],
          ],
        ),
      ),
      headerAction: appearanceOnly || !_researchAvailable ? null : (panel) => IconButton(
        key: const Key('chart-workspace'),
        tooltip: previewLabel(panel,'مساحة العمل','Workspace'),
        icon: const Icon(Icons.dashboard_customize_outlined),
        onPressed: () => Navigator.pop(panel, 'workspace'),
      ),
      fitContent: true,
    );
    if (!mounted || !widget.active || !_current(stamp)) return;
    if (action == 'workspace') {
      action = await _workspaceDeck();
      if (!mounted || !_current(stamp)) return;
      if (action == 'spot-depth') await _openSpotDepth();
      if (action == 'spot-alerts') await _openSpotAlerts();
      if (action == 'mtf') await _showIntervalComparison();
      if (action == 'assistant') await _chartResearch();
      if (action == 'levels') await _toggleLevels();
      if (action == 'desk') await _openChartDesk();
      if (action == 'scripts') await _openScripts();
      if (action == 'library') {
        if (_workspace == null) {
          await _openScripts();
        } else {
          await _openBuiltInIndicators();
        }
      }
      if (action == 'tpo') await _showTpoPilot();
      final kind = switch(action) {
        'footprint' => Preview34BinanceTradeKind.footprint,
        'volume' => Preview34BinanceTradeKind.volumeCandles,
        'range' => Preview34BinanceTradeKind.range,
        'renko' => Preview34BinanceTradeKind.renko,
        _ => null,
      };
      if (kind != null) await _showBinanceTradeChart(kind);
    }
    if (action == 'quant_native') await _openQuantNative();
    if (action == 'results') {
      final session = _native;
      final fixture = _fixture;
      final requested = _symbol;
      final minutes = preview34Timeframes[_interval];
      final available =
          session is NativePreview34PineSession &&
          fixture != null &&
          fixture.script == null &&
          requested.source == TradeSource.binance &&
          minutes != null &&
          _replay == null &&
          !_fullSynthetic &&
          _deepReplay == null;
      final calculation = _calculation;
      final reportInterval = _interval;
      final reportLanes = _lanes;
      final closedSpotReport = _canKeepRawSpot(fixture) &&
          !_fullSynthetic && _replay == null && _deepReplay == null &&
          !_loading && _marketIssue == null && _privatePreview == null;
      bool ownsFocus(Preview34TradeCandleFocus focus) {
        final run = focus.lane.run;
        if (!closedSpotReport || !_current(stamp) || _loading ||
            _marketIssue != null || _privatePreview != null ||
            _replay != null || _fullSynthetic || _deepReplay != null ||
            calculation != _calculation || _interval != reportInterval ||
            !identical(_symbol, requested) || !identical(_fixture, fixture) ||
            !identical(_lanes, reportLanes) ||
            !reportLanes.any((lane) => identical(lane, focus.lane)) ||
            run == null || fixture == null || run.symbol != fixture.symbol ||
            run.timeframe != fixture.timeframe || !focus.candle.confirmed) {
          return false;
        }
        final shown = fixture.previewCandles;
        final found = run.revealed.indexWhere((row) => identical(row, focus.candle));
        return found >= 0 && found < shown.length && identical(shown[found], focus.candle);
      }
      final focus = await showPreview34StrategyResults(
        context,
        reportLanes,
        showAnnualResearch: closedSpotReport,
        canLocateTradeCandle: closedSpotReport ? ownsFocus : null,
        reportAccessFor: available && requested.admittedPublicSpotFeed
            ? (script) {
                final store = QuantNativeReportStore();
                bool current() => mounted && _current(stamp) &&
                    identical(_symbol, requested) && _interval == reportInterval &&
                    identical(_native, session) && !_fullSynthetic &&
                    _replay == null && _deepReplay == null &&
                    _workspace?.scripts.any((item) => identical(item, script)) == true;
                return PreviewDeepReportAccess(
                  current: current,
                  save: (report) async {
                    if (!current()) throw StateError('Pine result scope retired');
                    await store.save(symbol: requested.code,
                      timeframeMs: minutes * 60000, script: script, receipt: report, current: current);
                  },
                  read: () async {
                    if (!current()) return null;
                    final report = await store.read(symbol: requested.code,
                      timeframeMs: minutes * 60000, script: script);
                    return current() ? report : null;
                  },
                );
              }
            : null,
        discoverDeepDriverFor: available
            ? (script, cancellation) => session.discoverDeepBacktest(
                spotSymbol: requested.code,
                timeframeMs: minutes * 60000,
                script: script,
                cancellation: cancellation,
                current: () =>
                    _current(stamp) &&
                    identical(_native, session) &&
                    _replay == null &&
                    !_fullSynthetic &&
                    _deepReplay == null,
              )
            : null,
      );
      if (focus != null && ownsFocus(focus)) {
        // This is a one-shot intent for the currently mounted raw candle
        // pane, not a stored selection or a request to fetch more history.
        _strategyCandleFocus.value = focus.candle;
        _strategyCandleFocus.value = null;
      }
    }
    if (action == 'paper_local' || action == 'paper_journal') {
      await _openLocalPaper(showJournal: action == 'paper_journal');
    }
    if (action == 'chart_type') await _chartType();
    if (action == 'symbol_details') await _showSymbolDetails();
    if (action == 'market_compare' && _current(stamp)) await _showMarketComparison();
    if (action == 'line_break' && _current(stamp)) await _showHistoricalEvents();
    if (action == 'baseline_settings') await _baselineSettings();
    if (action == 'price_input') await _priceInputSettings();
    if (action == 'save_style' || action == 'restore_style') {
      await _savedStyleAction(save: action == 'save_style');
    }
    if (action == 'refresh') await _selectSymbol(_symbol);
    if (action == 'advanced') await _advanced();
    if (action == 'deep_replay' && _current(stamp)) _openDeepReplay();
    if (action == 'synthetic') {
      setState(() {
        _context++;
        _api.cancel();
        _invalidate();
        _loading = false;
        _historyRequest = null;
        _fullSynthetic = true;
      });
    }
  }

  Widget _toolbar() {
    final p = PreviewPalette.of(context);
    String label(String ar, String en) => previewLabel(context, ar, en);
    final marketToken = _fixture?.symbol.split(':').last ?? _symbol.code;
    PreviewAction symbol({required bool icon}) => PreviewAction(
      key: const Key('preview34-symbol'),
      label: marketToken,
      icon: icon ? Icons.search : null,
      horizontalPadding: icon ? 10 : 4,
      showLabel: true,
      contentAlignment: icon
          ? Directionality.of(context) == TextDirection.rtl
                ? Alignment.centerRight
                : Alignment.centerLeft
          : Alignment.center,
      onPressed: _symbols,
    );
    final tools = [
      PreviewAction(
        key: const Key('preview34-interval'),
        label: _fixture?.script != null ? _fixture!.timeframe : _interval,
        showLabel: true,
        horizontalPadding: 2,
        onPressed: _timeframe,
      ),
      PreviewAction(
        key: const Key('preview34-pine'),
        label: label('محرر Pine', 'Pine editor'),
        icon: Icons.code,
        onPressed: _saving ? null : _openScripts,
      ),
      PreviewAction(
        key: const Key('preview34-replay'),
        label: _replay == null
            ? label('فتح Replay', 'Open Replay')
            : label('إغلاق Replay', 'Exit Replay'),
        icon: _replay == null ? Icons.history : Icons.close,
        selected: _replay != null,
        onPressed: _replay == null ? _enterReplay : _exitReplay,
      ),
      PreviewAction(
        key: const Key('preview34-fullscreen'),
        label: _immersive
            ? label('إظهار شريط التنقل', 'Show navigation')
            : label('ملء الشاشة', 'Full screen'),
        icon: _immersive ? Icons.fullscreen_exit : Icons.fullscreen,
        selected: _immersive,
        onPressed: () {
          setState(() => _immersive = !_immersive);
          widget.onImmersive(_immersive);
        },
      ),
      PreviewAction(
        key: const Key('preview34-chart-more'),
        label: label('المزيد', 'More'),
        icon: Icons.more_horiz,
        onPressed: _chartActions,
      ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.line)),
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          // The action slots stay fixed: long names and translated labels
          // must not push Pine/Replay/fullscreen or More off a phone display.
          const toolWidth = 44.0;
          final coreSpare = bounds.maxWidth - tools.length * toolWidth;
          final token = TextPainter(
            text: TextSpan(
              text: marketToken,
              style: DefaultTextStyle.of(context).style.merge(
                const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final tokenWidth = token.width.ceilToDouble();
          token.dispose();
          // Match PreviewAction's search glyph, gap and padding. Only
          // omit the decorative glyph if the complete symbol still fits.
          final withGlyph = tokenWidth + 20 + 5 + 20;
          final tokenOnly = tokenWidth + 8;
          final minimumSymbol = tokenOnly > toolWidth ? tokenOnly : toolWidth;
          final fitsCore = coreSpare >= minimumSymbol;
          final fitsShortcut = coreSpare - toolWidth >= minimumSymbol;
          // Appearance is also reachable through More. Do not buy an
          // extra shortcut at the cost of the plot's second toolbar row,
          // or by squeezing primary touch targets on very narrow screens.
          final hasAppearance = fitsShortcut ||
              (!fitsCore && bounds.maxWidth >= tools.length * toolWidth);
          final preparedTools = [
            ...tools.take(tools.length - 1),
            if (hasAppearance)
              PreviewAction(
                key: const Key('preview34-chart-appearance'),
                label: label('مظهر الشارت', 'Chart appearance'),
                icon: Icons.settings_outlined,
                onPressed: () => _chartActions(appearanceOnly: true),
              ),
            tools.last,
          ];
          final spare = bounds.maxWidth - preparedTools.length * toolWidth;
          final oneRow = spare >= minimumSymbol;
          final chooser = Directionality(
            textDirection: TextDirection.ltr,
            child: symbol(icon: !oneRow || spare >= withGlyph),
          );
          final interval = SizedBox(
            width: toolWidth,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: preparedTools.first,
            ),
          );
          if (oneRow) {
            return Row(
              children: [
                Expanded(child: chooser),
                interval,
                for (final tool in preparedTools.skip(1))
                  SizedBox(width: toolWidth, child: tool),
              ],
            );
          }
          // A compact viewport may not fit every action in a single row.
          // Keep the primary controls visible instead of hiding Replay and
          // More offscreen. Instrument and interval occupy a separate row;
          // both market tokens remain LTR inside an RTL application.
          final commandWidth = (preparedTools.length - 1) * toolWidth;
          final commands = Row(
            children: [for (final tool in preparedTools.skip(1)) Expanded(child: tool)],
          );
          return Column(
            key: const Key('preview34-chart-toolbar-compact'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: chooser),
                  interval,
                ],
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.line)),
                ),
                child: bounds.maxWidth >= commandWidth
                    ? commands
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(width: commandWidth, child: commands),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _withStudies(Widget plot, List<Preview34Study> studies,
      {bool keepPriceMounted = false, int? studyVisibilityScope}) {
    if (studies.isEmpty && !keepPriceMounted) return plot;
    return Preview34StudyFrame(
      price: plot,
      study: studies.isEmpty ? null : Preview34StudyPane(
        key: const Key('preview34-study-pane'),
        studies: studies,
        visibilityScope: studyVisibilityScope,
        styleScope: _mayUseSavedStyle ? (symbol: _symbol.code, interval: _interval) : null,
        persistStyle: _mayUseSavedStyle,
      ),
      replay: _replay != null,
      preset: _studyHeight,
      layoutScope: studyVisibilityScope == null ? null
          : (symbol: _symbol.code, interval: _interval),
    );
  }

  Widget _plot() {
    if (_noReplayBar && _resumeClose != null) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(previewLabel(context, 'لا تتوفر شمعة مغلقة قبل حد الإعادة.',
            'No closed candle available at the Replay cutoff.'), textAlign: TextAlign.center),
        TextButton(key: const Key('preview34-return-to-market'),
          onPressed: () {
            _resumeClose = null;
            unawaited(_market());
          },
          child: Text(previewLabel(context, 'إنهاء الإعادة وعرض السوق', 'Exit Replay and show market'))),
      ]));
    }
    final fixture = _fixture;
    if (_marketIssue case final issue?) {
      final unavailableCTrader = issue == _PreviewMarketIssue.ctraderDisabled;
      final error = switch (issue) {
        _PreviewMarketIssue.ctraderDisabled =>
          widget.cTrader == null ||
                  widget.cTrader?.phase == Preview34CTraderPhase.unavailable
              ? previewLabel(
                  context,
                  'شموع هذا الرمز من cTrader فقط. اتصال القراءة غير مفعّل في المعاينة.',
                  'This symbol uses cTrader only. Read-only access is disabled in this preview.',
                )
              : previewLabel(
                  context,
                  'شموع هذا الرمز من cTrader فقط. يلزم ربط حساب للقراءة.',
                  'This symbol uses cTrader only. Select a verified read-only account.',
                ),
        _PreviewMarketIssue.ctraderUnavailable => previewLabel(
          context,
          'تعذّر التحقق من شموع cTrader المغلقة. لا أسعار بديلة.',
          'Could not verify closed cTrader candles. No fallback price is shown.',
        ),
        _PreviewMarketIssue.ctraderTimeframe => previewLabel(
          context,
          'هذا الفاصل غير مؤهل لـ cTrader في المعاينة.',
          'This interval is not qualified for cTrader in Preview.',
        ),
        _PreviewMarketIssue.binanceUnavailable => previewLabel(
          context,
          'تعذر تحميل شموع Binance المغلقة. لا نعرض سعرًا بديلًا.',
          'Could not load closed Binance candles. No fallback price is shown.',
        ),
      };
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(error, textAlign: TextAlign.center),
            ),
            TextButton(
              onPressed: unavailableCTrader
                  ? widget.onAccount
                  : () => unawaited(_market()),
              child: Text(
                unavailableCTrader
                    ? previewLabel(context, 'الحساب', 'Account')
                    : previewLabel(context, 'إعادة المحاولة', 'Retry'),
              ),
            ),
          ],
        ),
      );
    }
    if (fixture == null) return const Center(child: Text('تحميل الشارت…'));
    final label = '${fixture.symbol} · ${fixture.timeframe}';
    final verifiedSpotSeries = !_fullSynthetic &&
        fixture.script == null && widget.loadMarket == null &&
        fixture.symbol == 'BINANCE:${_symbol.code}' &&
        _symbol.source == TradeSource.binance &&
        fixture.timeframe == (_interval == '1D' ? '1D' : '${preview34Timeframes[_interval]}');
    final verifiedSpotVolume = verifiedSpotSeries && widget.loadOlderMarket == null;
    final intervalMinutes = preview34Timeframes[_interval];
    final tradedVolumeIntervalMs = verifiedSpotVolume && intervalMinutes != null
        ? intervalMinutes * Duration.millisecondsPerMinute
        : null;
    final useSpotDigits = !_fullSynthetic && fixture.script == null &&
        _symbol.source == TradeSource.binance &&
        fixture.symbol == 'BINANCE:${_symbol.code}';

    final managed = <String, Preview34Indicator>{};
    for (final script
        in _activeWorkspace?.enabled ?? const <PineWorkspaceScript>[]) {
      final study = preview34ManagedStudy(script);
      if (study != null) managed[script.id] = study;
    }
    final replay = _replay;
    if (replay != null) {
      final frame = replay.frame;
      // An opening or a rewind never paints provider candles past the
      // requested cursor, even if the script worker subsequently fails.
      final requested = _visibleReplayLimit(replay);
      if (requested == 0) {
        return Center(
          child: Text(
            previewLabel(
              context,
              'اختر موضع Replay',
              'Choose a Replay position',
            ),
          ),
        );
      }
      if (frame == null || requested < frame.cursor) {
        final price = _replayPriceSource;
        if (price == null) return const SizedBox.shrink();
        // Keep the same chart element while the worker is fenced. Its
        // candles are still strictly capped at the requested cursor, but
        // drawings and viewport state need not be destroyed on each seek.
        return _withStudies(PineWorkspaceChart(
          key: ValueKey(('replay', _context)),
          lanes: const [],
          historicalCandles: price.prefix(requested),
          fillAvailableSpace: true,
          navigationWitness: true,
          drawingWitness: true,
          verifiedTradedVolume: verifiedSpotVolume,
          tradedVolumeIntervalMs: tradedVolumeIntervalMs,
          adaptSpotPriceDigits: useSpotDigits,
          spotPriceDigits: useSpotDigits ? _symbol.spotPriceDigits : null,
          spotQuantityDigits: useSpotDigits ? _symbol.spotQuantityDigits : null,
          fullWitnessLabel: label,
          chartKind: _priceStyle, baselineLevel: _baselineLevel, priceInput: _priceInput,
        ), const [], keepPriceMounted: true);
      }
      final chart = PineWorkspaceChart.replay(
        key: ValueKey(('replay', _context)),
        playback: frame,
        supplied: fixture.candles,
        fillAvailableSpace: true,
        navigationWitness: true,
        drawingWitness: true,
        verifiedTradedVolume: verifiedSpotVolume,
        tradedVolumeIntervalMs: tradedVolumeIntervalMs,
          adaptSpotPriceDigits: useSpotDigits,
          spotPriceDigits: useSpotDigits ? _symbol.spotPriceDigits : null,
          spotQuantityDigits: useSpotDigits ? _symbol.spotQuantityDigits : null,
        fullWitnessLabel: label,
        chartKind: _priceStyle, baselineLevel: _baselineLevel, priceInput: _priceInput,
        hiddenReplayPlotKeys: managed.keys.toSet(),
        confirmedBrokerFills: preview34ReplayConfirmedFills(
          frame,
          fixture.candles,
          _activeWorkspace?.enabled ?? const [],
        ),
      );
      return _withStudies(chart, [
        for (final study in managed.values)
          Preview34Study.replay(study, frame, fixture.candles),
      ], keepPriceMounted: true);
    }
    final keepSpot = _canKeepRawSpot(fixture);
    final chart = PineWorkspaceChart(
      paperLevels: verifiedSpotSeries && _levelsEligible && _levelsContext == _context
          ? _levels : const [],
      key: keepSpot
          ? ValueKey(('raw-spot-chart', fixture.symbol, _interval))
          : ValueKey(('chart', _context)),
      verifiedTradedVolume: verifiedSpotVolume,
      tradedVolumeIntervalMs: tradedVolumeIntervalMs,
          adaptSpotPriceDigits: useSpotDigits,
          spotPriceDigits: useSpotDigits ? _symbol.spotPriceDigits : null,
          spotQuantityDigits: useSpotDigits ? _symbol.spotQuantityDigits : null,
      drawingShelfScope: verifiedSpotSeries
          ? (symbol: _symbol.code, timeframe: _interval)
          : null,
      lanes: [
        for (final lane in _lanes)
          if (!managed.containsKey(lane.script.id)) lane,
      ],
      historicalCandles: fixture.previewCandles,
      chartCandleFocus: keepSpot && widget.active && !_fullSynthetic &&
              _privatePreview == null && _deepReplay == null
          ? _strategyCandleFocus
          : null,
      onRequestOlderHistory: _hasMarketHistory(fixture)
          ? () => unawaited(_loadOlder(automatic: true))
          : null,
      onCancelOlderHistory: _hasMarketHistory(fixture)
          ? _cancelDragOlder
          : null,
      confirmedLiveIntervalMs:
          _previewLiveSpot &&
              !_historicalPage &&
              widget.loadMarket == null &&
              fixture.script == null &&
              fixture.symbol == 'BINANCE:${_symbol.code}' &&
              Preview34LivePair.supports(_symbol, _interval)
          ? Preview34LivePair(_symbol, _interval).durationMs
          : null,
      confirmedBrokerFills: preview34ConfirmedFills(
        _lanes,
        fixture.previewCandles,
      ),
      fillAvailableSpace: true,
      navigationWitness: true,
      drawingWitness: true,
      fullWitnessLabel: label,
      chartKind: _priceStyle, baselineLevel: _baselineLevel, priceInput: _priceInput,
    );
    return _withStudies(chart, [
      for (final lane in _lanes)
        if (managed[lane.script.id] case final indicator?)
          Preview34Study.historical(indicator, lane, fixture.previewCandles),
    ], keepPriceMounted: keepSpot,
      studyVisibilityScope: keepSpot && widget.active && !_fullSynthetic &&
              !_historicalPage && _privatePreview == null && _deepReplay == null
          ? _context
          : null,
    );
  }

  Widget _replayFailureNotice(
    PineReplayPlayback lane,
    PineReplayFailureStage stage,
  ) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final message = switch (stage) {
      PineReplayFailureStage.input => l(
        'تعذّر التحقق من مدخلات Replay',
        'Replay input validation failed',
      ),
      PineReplayFailureStage.workerStart => l(
        'تعذّر بدء محرك Replay',
        'Replay engine failed to start',
      ),
      PineReplayFailureStage.workerOpen => l(
        'تعذّر فتح جلسة Replay',
        'Replay session failed to open',
      ),
      PineReplayFailureStage.replayNativeImport => l(
        'تعذّر تحميل مكوّن Replay الأصلي',
        'Native Replay component failed to load',
      ),
      PineReplayFailureStage.replayDirectory => l(
        'تعذّر فتح التخزين الخاص بـ Replay',
        'Replay private storage unavailable',
      ),
      PineReplayFailureStage.replayStore => l(
        'لم يجتز مخزن Replay التحقق',
        'Replay checkpoint store was rejected',
      ),
      PineReplayFailureStage.replayDispatch => l(
        'تعذّرت معالجة طلب Replay',
        'Replay worker failed to process the request',
      ),
      PineReplayFailureStage.executeSeek => l(
        'تعذّر تنفيذ الانتقال',
        'Replay seek failed',
      ),
      PineReplayFailureStage.validateFrame => l(
        'لم يُعتمد إطار Replay',
        'Replay frame was not verified',
      ),
      PineReplayFailureStage.deadline => l(
        'انتهت مهلة محرك Replay',
        'Replay engine timed out',
      ),
    };
    return PreviewRow(
      key: const Key('preview34-replay-failure'),
      title: message,
      subtitle: l(
        'لم تُعرض بيانات مستقبلية أو نتائج غير موثّقة.',
        'No future candles or unverified script output were shown.',
      ),
      trailing: _replayPriceOnly
          ? null
          : PreviewAction(
              key: const Key('preview34-replay-fallback-price'),
              showLabel: true,
              label: l('الشموع فقط', 'Candles only'),
              onPressed: lane.busy
                  ? null
                  : () => _enterReplay(
                      priceOnly: true,
                      start: lane.requestedCursor,
                    ),
            ),
    );
  }

  Widget _replayBar(PineReplayPlayback lane, PreviewFixture fixture) {
    final length = fixture.candles.length;
    final cursor = lane.frame?.cursor ?? 0;
    final selected = lane.requestedCursor ?? cursor;
    final l = (String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final lastVerifiedTime = cursor == 0 || cursor > length
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            fixture.candles[cursor - 1].openUtcMs,
            isUtc: true,
          ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
    bool stillActive() => mounted && widget.active && identical(_replay, lane);
    final seek = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PreviewReplayTimeline(
          sliderKey: const Key('preview34-replay-slider'),
          length: length,
          minimumCursor: 1,
          value: _scrub ?? selected.toDouble(),
          onChangeStart: (_) {
            if (stillActive()) setState(_stopPlaying);
          },
          onChanged: (value) {
            if (stillActive()) setState(() => _scrub = value);
          },
          onChangeEnd: (value) {
            if (!stillActive()) return;
            setState(() => _scrub = null);
            lane.seek(value.round());
          },
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _scrub != null || selected != cursor
                      ? l(
                          'الموضع المحدد · الشموع فقط',
                          'Selected position · candles only',
                        )
                      : lastVerifiedTime == null
                      ? l('اختر نقطة البداية', 'Choose a start')
                      : '$lastVerifiedTime UTC',
                  key: const Key('preview34-replay-cursor-caption'),
                  textDirection:
                      _scrub == null &&
                          selected == cursor &&
                          lastVerifiedTime != null
                      ? TextDirection.ltr
                      : null,
                  style: TextStyle(color: palette.muted, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${_scrub?.round() ?? selected}/$length',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: palette.ink, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
    final transport = Row(
      children: [
        PreviewAction(
          key: const Key('preview34-replay-date'),
          label: l('التاريخ', 'Date'),
          icon: Icons.calendar_today_outlined,
          onPressed: _scrub == null ? () => _chooseReplayTime(lane, fixture) : null,
        ),
        PreviewAction(
          key: const Key('preview34-replay-previous'),
          label: l('الشمعة السابقة', 'Previous candle'),
          icon: Icons.skip_previous,
          onPressed: _scrub != null || cursor <= 1
              ? null
              : () {
                  setState(_stopPlaying);
                  lane.seek(cursor - 1);
                },
        ),
        PreviewAction(
          key: const Key('preview34-replay-play'),
          label: _playing ? l('إيقاف مؤقت', 'Pause') : l('تشغيل', 'Play'),
          icon: _playing ? Icons.pause : Icons.play_arrow,
          selected: _playing,
          flatSelection: true,
          onPressed: _scrub == null && cursor > 0 && cursor < length
              ? () => _play(lane, length)
              : null,
        ),
        PreviewAction(
          key: const Key('preview34-replay-next'),
          label: l('الشمعة التالية', 'Next candle'),
          icon: Icons.skip_next,
          onPressed: _scrub != null || cursor >= length
              ? null
              : () {
                  setState(_stopPlaying);
                  lane.seek(cursor + 1);
                },
        ),
        PreviewAction(
          key: const Key('preview34-replay-speed'),
          label: l(
            'سرعة Replay: ${_playSpeed}×',
            'Replay speed: ${_playSpeed}×',
          ),
          visibleLabel: '${_playSpeed}×',
          showLabel: true,
          flatSelection: true,
          onPressed: () async {
            final speed = await showPreviewReplaySpeed(context, _playSpeed);
            if (!mounted ||
                !identical(_replay, lane) ||
                speed == null ||
                speed == _playSpeed)
              return;
            final wasPlaying = _playing;
            setState(() {
              _stopPlaying();
              _playSpeed = speed;
            });
            if (wasPlaying && (lane.frame?.cursor ?? length) < length) {
              _play(lane, length);
            }
          },
        ),
        if (lane.busy || lane.failed)
          PreviewAction(
            key: const Key('preview34-replay-cancel-retry'),
            label: lane.busy
                ? l('إلغاء الانتقال', 'Cancel seek')
                : l('إعادة المحاولة', 'Retry'),
            icon: lane.busy ? Icons.stop_circle_outlined : Icons.refresh,
            onPressed: () {
              if (!stillActive()) return;
              setState(_stopPlaying);
              if (lane.busy) {
                final limit = _visibleReplayLimit(lane);
                if (limit > 0 && (lane.frame == null || limit < lane.frame!.cursor)) {
                  // Cancelling a rewind must not resurrect the old future frame.
                  _enterReplay(priceOnly: true, start: limit);
                  return;
                }
                lane.cancel();
              } else {
                lane.retry();
              }
            },
          ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          // In landscape, the seek control and replay transport share one
          // strip; in portrait, give the timeline full width to stay precise.
          // Large text stays on two rows rather than shrinking the hit area.
          final orderedTransport = Directionality(
            textDirection: TextDirection.ltr,
            child: transport,
          );
          final scaledText = MediaQuery.textScalerOf(context).scale(14);
          if (bounds.maxWidth >= 480 && scaledText <= 18) {
            return Row(
              children: [
                Expanded(child: seek),
                orderedTransport,
              ],
            );
          }
          return Column(
            children: [
              seek,
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: orderedTransport,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget? _ownerQuotes() {
    final broker = widget.cTrader;
    final issuer = widget.issueQuoteCapability;
    final symbol = _symbol;
    if (!widget.active ||
        broker == null ||
        issuer == null ||
        symbol.source != TradeSource.ctrader ||
        _replay != null ||
        _fixture?.script != null ||
        _privatePreview != null)
      return null;
    return ListenableBuilder(
      listenable: broker,
      builder: (context, _) {
        if (!broker.canRead) return const SizedBox.shrink();
        return _OwnerQuoteStrip(
          key: ValueKey((broker, broker.generation, symbol.code, issuer)),
          issue: () => issuer(broker, symbol),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_deepReplay case final driver?) {
      return Preview34DeepReplayPane(
        driver: driver,
        onExit: () {
          setState(() => _deepReplay = null);
          unawaited(_evaluate());
        },
      );
    }
    if (_fullSynthetic) {
      return PreviewFullReplayPane(
        onExit: () {
          setState(() => _fullSynthetic = false);
          if (_fixture == null) {
            unawaited(_market());
          } else {
            unawaited(_evaluate());
          }
        },
      );
    }
    final lane = _replay;
    final event = _buildHistoricalEvent();
    final trade = _buildBinanceTradeView();
    final lens = trade ?? event;
    final rawChart = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          if (_rangeLoading ||
              _loading ||
              _loadingHistory ||
              _calculating ||
              _privatePreview != null ||
              lane?.busy == true ||
              _indexCancel != null)
            const LinearProgressIndicator(minHeight: 2),
          if (_rangeLoading)
            PreviewRow(
              key: const Key('preview34-trade-snapshot-pending'),
              title: previewLabel(context, 'يجري التحقق من عينة صفقات Binance…',
                'Verifying the Binance trade snapshot…'),
              trailing: PreviewAction(
                key: const Key('preview34-cancel-trade-snapshot'),
                label: previewLabel(context, 'إلغاء', 'Cancel'),
                showLabel: true,
                onPressed: _cancelRangeRequest,
              ),
            ),
          if (_privatePreview?.evaluating == true)
            PreviewRow(
              title: previewLabel(
                context,
                'فحص الملف الخاص محليًا',
                'Checking the private file locally',
              ),
              trailing: PreviewAction(
                key: const Key('preview34-cancel-private-preview'),
                onPressed: () => setState(_cancelPrivatePreview),
                label: previewLabel(context, 'إلغاء الفحص', 'Cancel check'),
                showLabel: true,
              ),
            ),
          if (_fixture case final fixture?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  fixture.previewCandles.length < fixture.candles.length
                      ? '${fixture.label} · عرض أول ${fixture.previewCandles.length} شمعة فقط'
                      : fixture.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          if (_fixture case final fixture?)
            if (_hasMarketHistory(fixture)) _historyNavigation(fixture),
          if (_liveSpot(_fixture) case final live?) live,
          if (_ownerQuotes() case final ownerQuotes?) ownerQuotes,
          Expanded(key: const Key('preview34-canvas-area'), child: _plot()),
          _toolbar(),
          if (lane != null && _fixture != null) _replayBar(lane, _fixture!),
          if (lane?.failureStage case final stage?)
            _replayFailureNotice(lane!, stage),
          if (lane != null && _replayPriceOnly)
            Text(
              previewLabel(
                context,
                'Replay · شموع مغلقة فقط',
                'Replay · closed candles only',
              ),
              key: const Key('preview34-replay-price-only'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: PreviewPalette.of(context).muted,
                fontSize: 12,
              ),
            ),
          if (_status case final status?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_indexCancel != null)
                    TextButton(
                      onPressed: () => setState(() {
                        _cancelIndex();
                        _status = 'أُلغي بناء الفهرس.';
                      }),
                      child: const Text('إلغاء'),
                    ),
                ],
              ),
            ),
          if (_advancedRecording)
            PinePreviewDiagnosticsPanel(
              onRecording: _metrics.setRecording,
              operationReport: _metrics.snapshot,
            ),
        ],
      ),
    );
    return PopScope<void>(
      canPop: lens == null && !_rangeLoading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (trade != null) {
          if (_binanceTradeBand != null) {
            _closeBinanceTradeBand();
          } else {
            _closeBinanceTradeView();
          }
        } else if (event != null) {
          _closeHistoricalEvent();
        } else if (_rangeLoading) {
          _cancelRangeRequest();
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: lens != null,
            child: TickerMode(
              enabled: lens == null,
              child: ExcludeFocus(excluding: lens != null, child: rawChart),
            ),
          ),
          if (lens != null)
            ColoredBox(
              key: trade != null
                  ? const Key('preview34-inline-binance-trades')
                  : const Key('preview34-inline-historical-event'),
              color: Theme.of(context).colorScheme.surface,
              child: lens,
            ),
        ],
      ),
    );
  }
}

/// Shared layout for actual chart state choices. Width is negotiated by Wrap,
/// not forced into columns whose labels could be clipped at larger text sizes.
class _ChartActionsSection extends StatelessWidget {
  const _ChartActionsSection({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = PreviewPalette.of(context);
    return Semantics(
      header: true,
      child: Container(
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border(bottom: BorderSide(color: palette.line)),
        ),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 6),
        child: Text(
          label,
          style: TextStyle(
            color: palette.muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _PriceStyleTile extends StatelessWidget {
  const _PriceStyleTile({super.key, required this.kind, required this.label,
    required this.selected, required this.onTap, this.detail});
  final ChartKind kind;
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final color = selected ? p.accent : p.ink;
    return Semantics(button: true, selected: selected, label: label, hint: detail, onTap: onTap,
      child: FocusableActionDetector(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) { onTap(); return null; })},
        child: GestureDetector(onTap: onTap, excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          child: ExcludeSemantics(child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: .09) : null,
              border: Border.all(color: selected ? color : p.line),
              borderRadius: BorderRadius.circular(8),
            ),
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 64),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 23, height: 23,
                    child: CustomPaint(painter: ChartKindGlyphPainter(kind: kind, color: color))),
                  const SizedBox(height: 3),
                  Text(label, textAlign: TextAlign.center, maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.14, color: color,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                  if (detail case final description?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(description, textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: p.muted)),
                    ),
                ]),
              ),
            ),
          )),
        ),
      ),
    );
  }
}

class _ChartChoiceGroup extends StatelessWidget {
  const _ChartChoiceGroup({
    super.key,
    required this.title,
    required this.options,
    this.compact = false,
  });

  final String title;
  final List<Widget> options;
  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      compact ? 8 : 16,
      6,
      compact ? 8 : 16,
      10,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              color: PreviewPalette.of(context).muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: compact ? 3 : 6, runSpacing: 6, children: options),
      ],
    ),
  );
}

class _ChartChoice extends StatelessWidget {
  const _ChartChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.ltr = false,
  });

  final String label;
  final bool selected, ltr;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PreviewPalette.of(context);
    final control = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: selected ? colors.accent : colors.line),
        borderRadius: BorderRadius.circular(7),
      ),
      child: PreviewAction(
        label: label,
        selected: selected,
        showLabel: true,
        size: 48,
        // Keep the same 48dp touch target for terse interval labels.
        horizontalPadding: ltr ? 4 : 12,
        onPressed: onTap,
      ),
    );
    final compact = IntrinsicWidth(child: control);
    return ltr
        ? Directionality(textDirection: TextDirection.ltr, child: compact)
        : compact;
  }
}

/// Display-only snapshots never enter Pine, indicators or OHLCV state.
class _OwnerQuoteStrip extends StatefulWidget {
  const _OwnerQuoteStrip({super.key, required this.issue});
  final Future<PreviewQuoteCapability?> Function() issue;

  @override
  State<_OwnerQuoteStrip> createState() => _OwnerQuoteStripState();
}

class _OwnerQuoteStripState extends State<_OwnerQuoteStrip>
    with WidgetsBindingObserver {
  PreviewQuoteCapability? _capability;
  late bool _foreground;
  bool _requesting = false;
  Timer? _renewal;
  static const _maxAutomaticRenewals = 3;
  int _automaticRenewals = 0;
  int _generation = 0;
  final _manualClock = Stopwatch()..start();
  int? _lastManualRequest;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (_foreground) unawaited(_load());
  }

  Future<void> _load({bool manual = false}) async {
    if (!_foreground || _requesting) return;
    if (manual) {
      final now = _manualClock.elapsedMilliseconds;
      if (_lastManualRequest case final last? when now - last < 5000) return;
      _lastManualRequest = now;
    }
    _renewal?.cancel();
    if (manual) _automaticRenewals = 0;
    final generation = ++_generation;
    setState(() {
      _requesting = true;
      _capability = null;
    });
    PreviewQuoteCapability? next;
    try {
      next = await widget.issue().timeout(const Duration(seconds: 5));
    } on Object {
      // Never show a provider exception or transport URL.
    }
    if (!mounted || generation != _generation || !_foreground) return;
    setState(() {
      _requesting = false;
      _capability = next;
    });
    if (next == null || _automaticRenewals >= _maxAutomaticRenewals) return;
    final delay = previewQuoteRenewalDelay(next.expires, DateTime.now());
    if (delay == null) return;
    _renewal = Timer(delay, () {
      if (!mounted || !_foreground || generation != _generation || _requesting)
        return;
      _automaticRenewals++;
      unawaited(_load());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      _automaticRenewals = 0;
      unawaited(_load());
    } else {
      _renewal?.cancel();
      _generation++;
      setState(() {
        _capability = null;
        _requesting = false;
      });
    }
  }

  @override
  void dispose() {
    _renewal?.cancel();
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_foreground) return const SizedBox.shrink();
    return PreviewCTraderForeground(
      capability: _capability,
      builder: (context, quote) => Padding(
        key: const Key('preview34-ctrader-owner-quotes'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                quote == null
                    ? previewLabel(
                        context,
                        'لا يوجد سعر حديث',
                        'No fresh quote',
                      )
                    : 'Bid ${quote.bid} · Ask ${quote.ask} · Spread ${quote.spread}'
                          '${quote.gapUnverified ? ' · ${previewLabel(context, 'فجوة غير مؤكدة', 'Gap unverified')}' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            if (quote == null && !_requesting)
              TextButton(
                onPressed: () => _load(manual: true),
                child: Text(
                  previewLabel(context, 'إعادة الاتصال', 'Reconnect'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
