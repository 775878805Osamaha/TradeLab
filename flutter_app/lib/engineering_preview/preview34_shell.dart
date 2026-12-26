import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../data/tradelab_data.dart';
import '../data/preview_spot_catalog.dart';
import '../data/watchlist_controller.dart';
import '../paper/paper_journal_controller.dart';
import '../paper/paper_journal_store.dart';
import '../paper/paper_trade_service.dart';
import 'preview34_chart_screen.dart';
import 'preview34_ctrader.dart';
import 'preview_ctrader_foreground.dart';
import 'preview34_glyph.dart';
import 'preview34_ui.dart';
import 'preview34_settings.dart';
import 'preview34_session.dart' show NativePreview34PineSession;
import 'preview34_market_table.dart';
import 'preview34_spot_ticker_feed.dart';
import 'preview34_public_history.dart';
import 'preview34_spot_ticker_wire.dart';
import 'preview34_market_quote_details.dart';
import 'preview34_markets_browse.dart';
import 'preview34_quant_workspace.dart';
import 'preview34_quant_paper_desk.dart';
import 'preview34_quant_launcher.dart';
import 'preview34_watchlist_collections.dart';
import 'preview34_symbol_picker.dart' show previewExplicitTicker, previewFindSymbols;

class Preview34Shell extends StatefulWidget {
  const Preview34Shell({
    super.key,
    required this.dark,
    required this.onDark,
    required this.locale,
    required this.onLocale,
    this.marketLoader,
    this.statsLoader,
    this.marketRefreshEnabled = false,
    this.spotCatalogLoader,
    this.exactSpotCatalogLoader,
    this.marketTickerEnabled = false,
    this.tickerOpener,
    this.issueQuoteCapability,
    this.marketClock = DateTime.now,
  });
  final bool dark;
  final ValueChanged<bool> onDark;
  final Locale locale;
  final ValueChanged<Locale> onLocale;
  final PreviewMarketLoader? marketLoader;
  final Future<PreviewMarketStat> Function(String)? statsLoader;
  final bool marketRefreshEnabled;
  final Future<List<TradeSymbol>> Function()? spotCatalogLoader;
  final Future<TradeSymbol?> Function(String)? exactSpotCatalogLoader;
  final bool marketTickerEnabled;
  final PreviewTickerOpener? tickerOpener;
  final PreviewQuoteCapabilityIssuer? issueQuoteCapability;
  final DateTime Function() marketClock;
  @override
  State<Preview34Shell> createState() => _Preview34ShellState();
}

class _Preview34ShellState extends State<Preview34Shell>
    with WidgetsBindingObserver {
  final _watch = WatchlistController(
    preferenceKey: 'tradelab-preview34-watchlist-v1',
  );
  final _symbol = ValueNotifier<TradeSymbol?>(null);
  final _ctrader = Preview34CTrader.forBuild();
  final _research = PreviewQuantWorkspace();
  final _quantLauncher = PreviewQuantNativeLauncher();
  static const _quantTab = 4;
  int _quantEpoch = 0;
  bool _quantMounted = false;

  // The native worker must not accept results from an earlier visit, even
  // when the user returns to the same tab or the OS resumes the app.
  bool Function() _captureQuantVisit() {
    final epoch = _quantEpoch;
    final visibleAtLaunch = mounted && _foreground && _tab == _quantTab;
    return () => visibleAtLaunch && mounted && _foreground &&
        _tab == _quantTab && _quantEpoch == epoch;
  }
  bool _paperDeskOpen = false;
  int _quantRouteEpoch = 0;

  bool Function() _captureResumableQuantRoute() {
    final epoch = _quantRouteEpoch;
    return () => mounted && _foreground && _tab == _quantTab &&
        _quantRouteEpoch == epoch;
  }

  Future<void> _openPaperDesk() async {
    if (!mounted || !_foreground || _tab != _quantTab || _paperDeskOpen) return;
    _paperDeskOpen = true;
    final epoch = _quantRouteEpoch;
    final journal = PaperJournalController(store: SqlitePaperJournalStore());
    var retired = false;
    late MaterialPageRoute<void> route;
    bool current() => !retired && mounted && _foreground &&
        _tab == _quantTab && _quantRouteEpoch == epoch && route.isActive;
    final service = PaperTradeService(
      journal: journal,
      quotes: const DeskBinancePaperQuoteProvider(),
      contextCurrent: current,
      contextGeneration: () => _quantEpoch,
    );
    route = MaterialPageRoute<void>(builder: (_) =>
      Preview34QuantPaperDesk(service: service, current: current));
    try {
      await Navigator.of(context).push(route);
    } finally {
      retired = true;
      journal.dispose();
      _paperDeskOpen = false;
    }
  }

  int _tab = 1;
  bool _immersive = false;
  bool _marketHistoryOpen = false;
  final _market = PreviewSpotStats();
  final _catalogReader = PreviewSpotCatalog();
  final _exactCatalogReader = PreviewSpotCatalog();
  Timer? _exactLookupDelay;
  int _exactLookupGeneration = 0;
  String? _requestedExact;
  bool _exactLookupActive = false;
  bool get _exactLookupWaiting => _requestedExact != null &&
      (_exactLookupActive || _exactLookupDelay != null);
  PreviewSpotFailure? _exactCatalogFailure;
  var _spotCatalog = const <TradeSymbol>[];
  var _visibleMarketPage = const <TradeSymbol>[];
  var _watchQuoteScope = const <TradeSymbol>[];
  bool _marketScopeObserved = false, _watchScopeObserved = false;
  bool get _tickerEnabled => widget.marketRefreshEnabled &&
      widget.marketTickerEnabled &&
      (widget.statsLoader == null || widget.tickerOpener != null);

  final _socketQuoteScope = <String>{};
  // Keep ordering for this page after a five-second streamed price expires.
  // REST snapshots have a longer lifetime and must not revive the same close.
  final _lastStream = <String, ({int close, int event})>{};
  final _publishedStream = <String>{};
  PreviewTickerStatus _tickerState = PreviewTickerStatus.inactive;
  PreviewSpotFailure? _tickerProblem;
  Timer? _scopeDelay;
  late final _ticker = Preview34TickerFeed(
    open: widget.tickerOpener ?? openPreviewTickerSocket,
    clock: () => widget.marketClock().millisecondsSinceEpoch,
    onBatch: _acceptTickerBatch,
    onState: _tickerStatusChanged,
  );

  void _tickerStatusChanged(PreviewTickerStatus status, PreviewSpotFailure? error) {
    if (!mounted || !_tickerEnabled) return;
    if (error?.requiresManualRetry == true) {
      // The REST and WSS paths serve the same provider; honor its refusal
      // even if the handshake was retired by a page navigation.
      _manualRetryOnly = true;
      _quoteRefresh?.cancel();
      _pendingManualQuoteGeneration = null;
      _quoteGeneration++;
    }
    setState(() {
      _publishedStream.clear();
      _tickerState = status;
      _tickerProblem = error;
      if (error?.requiresManualRetry == true) {
        _spotFailure = error;
        _quoting = false;
      }
    });
  }

  void _acceptTickerBatch(Map<String, PreviewMarketStat> batch) {
    if (!mounted || !_marketVisible || _manualRetryOnly) return;
    final now = widget.marketClock().millisecondsSinceEpoch;
    final fresh = <String, PreviewMarketStat>{
      for (final item in batch.entries)
        if (_socketQuoteScope.contains(item.key) &&
            item.value.symbol == item.key &&
            item.value.streamEventTime != null &&
            item.value.streamEventTime! > (_lastStream[item.key]?.event ?? 0) &&
            item.value.closeTime >= (_lastStream[item.key]?.close ?? 0) &&
            item.value.freshAt(now) &&
            (_quotes[item.key]?.closeTime ?? 0) <= item.value.closeTime)
          item.key: item.value,
    };
    if (fresh.isEmpty) return;
    setState(() {
      _quotes.addAll(fresh);
      _publishedStream.addAll(fresh.keys);
      for (final item in fresh.entries) {
        _lastStream[item.key] =
            (event: item.value.streamEventTime!, close: item.value.closeTime);
      }
    });
    for (final item in fresh.entries) {
      _expireQuote(item.key, Duration(milliseconds: item.value.freshnessDeadline - now));
    }
  }

  bool get _streamVisible {
    if (_tickerState != PreviewTickerStatus.live) return false;
    final now = widget.marketClock().millisecondsSinceEpoch;
    return _publishedStream.any((code) {
      final quote = _quotes[code];
      return _socketQuoteScope.contains(code) && quote != null &&
          quote.streamEventTime != null && quote.freshAt(now);
    });
  }

  String? _tickerCaption(BuildContext context) => switch (_tickerState) {
    PreviewTickerStatus.inactive || PreviewTickerStatus.blocked => null,
    PreviewTickerStatus.connecting => previewLabel(context,
        'جارٍ الاتصال ببث الأسعار…', 'Connecting to the live price stream…'),
    PreviewTickerStatus.live when !_streamVisible => previewLabel(context,
        'بانتظار أسعار حديثة من البث…', 'Waiting for fresh stream prices…'),
    PreviewTickerStatus.live => previewLabel(context,
        'بث أسعار Binance Spot متصل', 'Binance Spot price stream connected'),
    PreviewTickerStatus.reconnecting => previewLabel(context,
        'جارٍ إعادة الاتصال ببث الأسعار…', 'Reconnecting the live price stream…'),
    PreviewTickerStatus.snapshotsOnly => [
        previewLabel(context, 'البث غير متاح. تُعرض لقطات الأسعار فقط.',
          'Live stream unavailable. Showing quote snapshots only.'),
        if (_tickerProblem case final issue?) issue.label(context),
      ].join('\n'),
  };

  void _scheduleScopedQuotes() {
    _scopeDelay?.cancel();
    if (!_marketVisible || _manualRetryOnly) return;
    _scopeDelay = Timer(const Duration(milliseconds: 280), () {
      _scopeDelay = null;
      unawaited(_refresh());
    });
  }

  void _watchQuotesChanged(List<TradeSymbol> symbols) {
    if (!_tickerEnabled || _tab != 0) return;
    final changed = !_watchScopeObserved ||
        _watchQuoteScope.map((s) => s.code).join(',') !=
            symbols.map((s) => s.code).join(',');
    _watchScopeObserved = true;
    if (!changed) return;
    _watchQuoteScope = List.unmodifiable(symbols);
    _stopQuoteCycle();
    _scheduleScopedQuotes();
  }
  PreviewSpotCatalogStatus? _catalogStatus;
  PreviewSpotFailure? _catalogFailure;
  bool get _catalogEnabled => widget.marketRefreshEnabled &&
      (widget.statsLoader == null || widget.spotCatalogLoader != null);

  Future<void> _loadCatalog({bool manual = false}) async {
    if (!_catalogEnabled || !_marketVisible || (_manualRetryOnly && !manual) ||
        _catalogStatus == PreviewSpotCatalogStatus.loading ||
        _catalogStatus == PreviewSpotCatalogStatus.ready ||
        (_catalogStatus == PreviewSpotCatalogStatus.unavailable && !manual)) return;
    setState(() {
      _catalogStatus = PreviewSpotCatalogStatus.loading;
      _catalogFailure = null;
    });
    try {
      final rows = await (widget.spotCatalogLoader ?? _catalogReader.load)();
      if (!mounted) return;
      final accepted = <String, TradeSymbol>{};
      for (final symbol in rows) {
        if (!symbol.admittedPublicSpotFeed || !symbol.spotCatalogAdmitted ||
            accepted.containsKey(symbol.code) ||
            accepted.length >= PreviewSpotCatalog.maxSpotRows) {
          throw const FormatException('Unexpected public catalog identity');
        }
        accepted[symbol.code] = symbol;
      }
      if (accepted.isEmpty) throw const FormatException('Empty catalog');
      final base = tradeSymbols.where((s) => s.source == TradeSource.binance);
      setState(() {
        _spotCatalog = List.unmodifiable([
          for (final s in base) if (accepted.containsKey(s.code)) accepted.remove(s.code)!,
          ...accepted.values,
        ]);
        _catalogStatus = PreviewSpotCatalogStatus.ready;
      });
      _watch.replaceSpotCatalog(_spotCatalog);
      if (_tab == 0 && _marketVisible && !_manualRetryOnly) {
        if (_tickerEnabled) {
          _stopQuoteCycle();
          _scheduleScopedQuotes();
        } else {
          _stopQuoteCycle();
          unawaited(_refresh());
        }
      }
    } on Object catch (error) {
      if (!mounted) return;
      final issue = _catalogIssue(error);
      _honorCatalogRefusal(issue);
      setState(() {
        _catalogStatus = PreviewSpotCatalogStatus.unavailable;
        _catalogFailure = issue;
      });
    }
  }

  PreviewSpotFailure _catalogIssue(Object error) => PreviewSpotFailure(
    error is PreviewSpotCatalogFailure ? switch (error.kind) {
      PreviewSpotCatalogFailureKind.network => PreviewSpotFailureKind.network,
      PreviewSpotCatalogFailureKind.timeout => PreviewSpotFailureKind.timeout,
      PreviewSpotCatalogFailureKind.access => PreviewSpotFailureKind.access,
      PreviewSpotCatalogFailureKind.rateLimit => PreviewSpotFailureKind.rateLimit,
      PreviewSpotCatalogFailureKind.invalid => PreviewSpotFailureKind.invalid,
    } : error is TimeoutException ? PreviewSpotFailureKind.timeout :
        error is FormatException ? PreviewSpotFailureKind.invalid :
        PreviewSpotFailureKind.network,
  );

  void _honorCatalogRefusal(PreviewSpotFailure issue) {
    if (!issue.requiresManualRetry) return;
    _manualRetryOnly = true;
    _stopQuoteCycle();
  }

  static final _spotTicker = RegExp(r'^[A-Z0-9]{1,16}USDT$');

  void _requestExactMarket(String raw) {
    _exactLookupDelay?.cancel();
    _exactLookupDelay = null;
    _exactLookupGeneration++;
    final parts = raw.trim().toUpperCase().split(':');
    final token = parts.last.replaceAll(RegExp(r'[\s/._-]+'), '');
    final recognized = parts.length == 1 ||
        (parts.length == 2 && const {'BINANCE', 'BINANCE SPOT'}.contains(parts.first.trim()));
    _requestedExact = _catalogEnabled && (widget.spotCatalogLoader == null ||
            widget.exactSpotCatalogLoader != null) &&
            _marketVisible && _tab == 3 && !_manualRetryOnly &&
            _catalogStatus != PreviewSpotCatalogStatus.ready && recognized &&
            _spotTicker.hasMatch(token) && token != 'USDTUSDT' &&
            !tradeSymbols.any((s) => s.admittedPublicSpotFeed && s.code == token) &&
            !_spotCatalog.any((s) => s.code == token)
        ? token : null;
    setState(() => _exactCatalogFailure = null);
    if (_requestedExact == null || _exactLookupActive) return;
    _exactLookupDelay = Timer(const Duration(milliseconds: 450), () {
      _exactLookupDelay = null;
      unawaited(_probeExactMarket());
    });
  }

  Future<void> _probeExactMarket() async {
    final code = _requestedExact;
    if (!mounted || code == null || _exactLookupActive || !_marketVisible ||
        _tab != 3 || _manualRetryOnly || _catalogStatus == PreviewSpotCatalogStatus.ready) return;
    final generation = _exactLookupGeneration;
    setState(() => _exactLookupActive = true);
    try {
      final result = await (widget.exactSpotCatalogLoader ?? _exactCatalogReader.loadExact)(code);
      if (!mounted || !_marketVisible || _tab != 3 || _manualRetryOnly ||
          _catalogStatus == PreviewSpotCatalogStatus.ready ||
          generation != _exactLookupGeneration || result == null) return;
      if (result.code != code || !result.admittedPublicSpotFeed ||
          !result.spotCatalogAdmitted) throw const FormatException('Exact catalog identity');
      if (_spotCatalog.any((s) => s.code == code) ||
          _spotCatalog.length >= PreviewSpotCatalog.maxSpotRows) return;
      setState(() => _spotCatalog = List.unmodifiable([..._spotCatalog, result]));
      _watch.replaceSpotCatalog(_spotCatalog);
    } on Object catch (error) {
      if (!mounted) return;
      final issue = _catalogIssue(error);
      _honorCatalogRefusal(issue);
      if (generation == _exactLookupGeneration || issue.requiresManualRetry) {
        setState(() => _exactCatalogFailure = issue);
      }
    } finally {
      if (mounted) {
        setState(() => _exactLookupActive = false);
        if (generation == _exactLookupGeneration) {
          _requestedExact = null;
        } else if (_requestedExact != null && !_manualRetryOnly) {
          unawaited(_probeExactMarket());
        }
      }
    }
  }

  List<TradeSymbol> get _browseCatalog {
    if (_catalogStatus == PreviewSpotCatalogStatus.ready || _spotCatalog.isEmpty) {
      return _spotCatalog;
    }
    return List.unmodifiable([
      ...tradeSymbols.where((s) => s.admittedPublicSpotFeed &&
          !_spotCatalog.any((other) => other.code == s.code)),
      ..._spotCatalog,
    ]);
  }

  void _visibleMarketsChanged(List<TradeSymbol> symbols) {
    if ((!_catalogEnabled && !_tickerEnabled) || _tab != 3) return;
    final initialFallback = !_marketScopeObserved && _spotCatalog.isEmpty &&
        _visibleMarketPage.isEmpty && symbols.isNotEmpty;
    final changed = !_marketScopeObserved ||
        _visibleMarketPage.map((s) => s.code).join(',') !=
            symbols.map((s) => s.code).join(',');
    _marketScopeObserved = true;
    if (!changed) return;
    _visibleMarketPage = List.unmodifiable(symbols);
    if (initialFallback && !_tickerEnabled) return;
    _stopQuoteCycle();
    // An explicitly empty filter/watchlist must not subscribe to fallback pairs.
    if (symbols.isEmpty) return;
    if (_tickerEnabled) {
      _scheduleScopedQuotes();
    } else if (_marketVisible && !_manualRetryOnly) {
      unawaited(_refresh());
    }
  }

  Future<void> _openMarketsHistory() async {
    if (!_marketVisible || _tab != 3) return;
    setState(() => _marketHistoryOpen = true);
    _stopQuoteCycle();
    try {
      await showPreview34PublicHistory(context,
        openWorker: NativePreview34PineSession.startPublicHistory);
    } finally {
      if (mounted) {
        setState(() => _marketHistoryOpen = false);
        if (_marketVisible && _tab == 3 && !_manualRetryOnly) {
          if (_tickerEnabled) {
            _scheduleScopedQuotes();
          } else {
            unawaited(_refresh());
          }
        }
      }
    }
  }

  void _manualRefresh() {
    _scopeDelay?.cancel();
    _scopeDelay = null;
    unawaited(_loadCatalog(manual: true));
    unawaited(_refresh(manual: true));
  }
  final _quotes = <String, PreviewMarketStat>{};
  final _quoteExpiry = <String, Timer>{};
  bool _quoting = false;
  bool _foreground = true;
  bool _manualRetryOnly = false;
  bool _quoteRequestActive = false;
  PreviewSpotFailure? _spotFailure;
  Timer? _quoteRefresh;
  int _quoteGeneration = 0;
  int? _pendingManualQuoteGeneration;
  bool get _quoteWaiting => _quoting || _pendingManualQuoteGeneration != null;

  bool get _marketVisible => _foreground && !_marketHistoryOpen && (_tab == 0 || _tab == 3);

  void _stopQuoteCycle() {
    _scopeDelay?.cancel();
    _scopeDelay = null;
    if (_tickerEnabled) {
      _socketQuoteScope.clear();
      _lastStream.clear();
      _publishedStream.clear();
      _ticker.stop();
    }
    _quoteRefresh?.cancel();
    _quoteRefresh = null;
    _pendingManualQuoteGeneration = null;
    _quoteGeneration++;
    _quoting = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_foreground && !resumed) _quantEpoch++;
    _foreground = resumed;
    if (!widget.marketRefreshEnabled) return;
    if (!_foreground) {
      _stopQuoteCycle();
    } else if (_marketVisible && !_manualRetryOnly) {
      unawaited(_loadCatalog());
      if (_tickerEnabled) {
        _scheduleScopedQuotes();
      } else {
        unawaited(_refresh());
      }
    }
  }

  void _openSymbol(TradeSymbol symbol) {
    if (!mounted) return;
    if (widget.marketRefreshEnabled && _marketVisible) _stopQuoteCycle();
    if (_tab == _quantTab) {
      _quantEpoch++;
      _quantRouteEpoch++;
    }
    setState(() => _tab = 1);
    _symbol.value = symbol;
    _symbol.value = null;
  }

  static Future<PreviewQuoteCapability?> _issueOwnerQuote(
    Preview34CTrader broker,
    TradeSymbol symbol,
  ) => broker.issueOwnerQuote(symbol);

  void _cancelQuoteExpiry() {
    for (final timer in _quoteExpiry.values) {
      timer.cancel();
    }
    _quoteExpiry.clear();
  }

  void _expireQuote(String code, Duration delay) {
    _quoteExpiry.remove(code)?.cancel();
    _quoteExpiry[code] = Timer(delay, () {
      _quoteExpiry.remove(code);
      if (mounted) setState(() => _quotes.remove(code));
    });
  }

  Future<void> _refresh({bool manual = false}) async {
    if (_quoting || (widget.marketRefreshEnabled && !_marketVisible)) return;
    if (!manual && _manualRetryOnly) return;
    if ((_tab == 3 && _marketScopeObserved && _visibleMarketPage.isEmpty) ||
        (_tickerEnabled && _tab == 0 && _watchScopeObserved && _watchQuoteScope.isEmpty)) {
      return;
    }
    if (_quoteRequestActive) {
      if (manual && _pendingManualQuoteGeneration != _quoteGeneration) {
        setState(() => _pendingManualQuoteGeneration = _quoteGeneration);
      }
      return;
    }
    _quoteRequestActive = true;
    _quoteRefresh?.cancel();
    if (manual) _manualRetryOnly = false;
    final generation = ++_quoteGeneration;
    if (!widget.marketRefreshEnabled) _cancelQuoteExpiry();
    setState(() {
      _quoting = true;
      _spotFailure = null;
      if (!widget.marketRefreshEnabled) _quotes.clear();
    });
    PreviewSpotFailure? failure;
    bool current() => mounted && generation == _quoteGeneration;
    final base = tradeSymbols.where((s) => s.source == TradeSource.binance);
    final wanted = _tab == 3 && _visibleMarketPage.isNotEmpty
        ? _visibleMarketPage
        : _tab == 0 && _tickerEnabled && _watchScopeObserved
            ? _watchQuoteScope
        : _tab == 0 && _spotCatalog.isNotEmpty
            ? _watch.visible(favoritesOnly: true)
                .where((s) => s.admittedPublicSpotFeed).take(20).toList()
            : base.toList();
    final page = wanted.isEmpty ? base.toList() : wanted;
    var acceptedQuotes = 0;

    void accept(TradeSymbol symbol, PreviewMarketStat quote) {
      if (!current()) return;
      final now = widget.marketClock().millisecondsSinceEpoch;
      if (quote.symbol != symbol.code || !quote.freshAt(now)) {
        throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
      }
      acceptedQuotes++;
      final prior = _quotes[symbol.code];
      if ((prior != null && prior.closeTime > quote.closeTime) ||
          (_lastStream[symbol.code]?.close ?? 0) >= quote.closeTime) return;
      setState(() => _quotes[symbol.code] = quote);
      final expiry = widget.marketRefreshEnabled
          ? quote.freshnessDeadline
          : quote.previewExpiryAt(now);
      _expireQuote(symbol.code, Duration(milliseconds: expiry - now));
    }

    void reject(Object error) {
      if (!mounted) return;
      final issue = error is PreviewSpotFailure ? error :
          PreviewSpotFailure(error is TimeoutException
              ? PreviewSpotFailureKind.timeout : PreviewSpotFailureKind.network);
      if (issue.requiresManualRetry) {
        setState(() {
          _manualRetryOnly = true;
          _spotFailure = issue;
          _pendingManualQuoteGeneration = null;
        });
        if (_tickerEnabled) {
          _socketQuoteScope.clear();
          _ticker.stop();
        }
      }
      if (failure == null || issue.requiresManualRetry) failure = issue;
    }

    if (_catalogEnabled && widget.statsLoader == null) {
      try {
        final quotes = await _market.loadVisible(page);
        for (final symbol in page) {
          final quote = quotes[symbol.code];
          if (quote != null) accept(symbol, quote);
        }
      } on Object catch (error) {
        reject(error);
      }
    } else {
      await Future.wait(page.map((symbol) async {
        try {
          accept(symbol, await (widget.statsLoader ?? _market.load)(symbol.code)
              .timeout(const Duration(seconds: 8)));
        } on Object catch (error) {
          reject(error);
        }
      }));
    }
    _quoteRequestActive = false;
    if (!current()) {
      if (mounted && widget.marketRefreshEnabled && _marketVisible &&
          _scopeDelay == null) {
        final manual = _pendingManualQuoteGeneration == _quoteGeneration;
        if (manual) setState(() => _pendingManualQuoteGeneration = null);
        unawaited(_refresh(manual: manual));
      }
      return;
    }
    if (failure == null && acceptedQuotes == 0 && page.isNotEmpty) {
      failure = const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
    }
    setState(() {
      _spotFailure = failure;
      _manualRetryOnly = failure?.requiresManualRetry ?? false;
      _quoting = false;
    });
    if (_tickerEnabled && _marketVisible && !_manualRetryOnly) {
      final admitted = page.where((symbol) => symbol.admittedPublicSpotFeed);
      // A network timeout or malformed REST snapshot is not a provider
      // refusal. An independently valid stream can still supply fresh data.
      if (admitted.isNotEmpty) {
        final plan = Preview34TickerPlan(admitted);
        _socketQuoteScope
          ..clear()
          ..addAll(plan.symbols.keys);
        _lastStream.removeWhere((code, _) => !_socketQuoteScope.contains(code));
        _ticker.start(plan, manual: manual && !_streamVisible);
      }
    }
    if (widget.marketRefreshEnabled && _marketVisible && !_manualRetryOnly) {
      _quoteRefresh = Timer(const Duration(seconds: 30), () => unawaited(_refresh()));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    unawaited(_watch.load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _stopQuoteCycle();
    _cancelQuoteExpiry();
    _market.close();
    _catalogReader.close();
    _exactLookupDelay?.cancel();
    _exactCatalogReader.close();
    _watch.dispose();
    _research.dispose();
    _ctrader.dispose();
    _symbol.dispose();
    super.dispose();
  }

  void _select(int index) {
    final wasVisible = _marketVisible;
    final previousTab = _tab;
    if (previousTab == _quantTab && index != _quantTab) _quantRouteEpoch++;
    if (previousTab != index && (index == _quantTab || previousTab == _quantTab)) {
      _quantEpoch++;
    }
    setState(() {
      _tab = index;
      if (index == _quantTab) _quantMounted = true;
    });
    if (!widget.marketRefreshEnabled) {
      if (index == 0) unawaited(_refresh());
      return;
    }
    if (wasVisible && !_marketVisible) _stopQuoteCycle();
    if (_tickerEnabled && _marketVisible && previousTab != index) {
      _stopQuoteCycle();
      unawaited(_loadCatalog());
      _scheduleScopedQuotes();
    } else if (!wasVisible && _marketVisible) {
      unawaited(_loadCatalog());
      unawaited(_refresh());
    } else if (_marketVisible && previousTab != index && _catalogEnabled) {
      _stopQuoteCycle();
      unawaited(_loadCatalog());
      unawaited(_refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final l = (String ar, String en) => previewLabel(context, ar, en);
    final size = MediaQuery.sizeOf(context);
    // Keep the compact layout on shorter displays and enlarged text.
    final insetTabs = size.width >= 360 && size.height >= 680 &&
        size.height > size.width && MediaQuery.textScalerOf(context).scale(14) <= 17.5;
    final tabs = [
      (0, l('المراقبة', 'Watchlist'), Icons.bookmark_border),
      (3, l('الأسواق', 'Markets'), Icons.search),
      (1, l('الشارت', 'Chart'), Icons.show_chart),
      (_quantTab, l('مكتب البحث الكمي', 'Quant Desk'),
        Icons.insights_outlined),
      (2, l('الإعدادات', 'Settings'), Icons.settings_outlined),
    ];
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: [
            Preview34Markets(
              active: _tab == 0,
              clock: widget.marketClock,
              watch: _watch,
              quotes: Map.unmodifiable(_quotes),
              refreshing: _quoteWaiting,
              onRefresh: _manualRefresh,
              showSpotHealth: widget.marketRefreshEnabled,
              spotFailure: _spotFailure,
              tickerCaption: _tickerCaption(context),
              onQuoteScope: _tickerEnabled ? _watchQuotesChanged : null,
              onSelected: _openSymbol,
            ),
            TickerMode(
              enabled: _tab == 1,
              child: Preview34ChartScreen(
                active: _tab == 1,
                symbols: _symbol,
                spotCatalog: _browseCatalog,
                loadMarket: widget.marketLoader,
                researchWorkspace: _research,
                quantLauncher: _quantLauncher,
                cTrader: _ctrader,
                issueQuoteCapability:
                    widget.issueQuoteCapability ??
                    (previewCTraderOwnerQuotes ? _issueOwnerQuote : null),
                onAccount: () =>
                    unawaited(showPreview34Account(context, cTrader: _ctrader,
                        onOpenBrokerChart: _openSymbol)),
                onImmersive: (expanded) {
                  if (mounted && expanded != _immersive)
                    setState(() => _immersive = expanded);
                },
              ),
            ),
            Preview34Settings(
              cTrader: _ctrader,
              researchWorkspace: _research,
              onOpenBrokerChart: _openSymbol,
              openPublicHistory:
                  defaultTargetPlatform == TargetPlatform.android &&
                      widget.marketLoader == null
                  ? NativePreview34PineSession.startPublicHistory
                  : null,
              dark: widget.dark,
              onDark: widget.onDark,
              locale: widget.locale,
              onLocale: widget.onLocale,
            ),
            Preview34MarketsBrowse(
              active: _tab == 3,
              clock: widget.marketClock,
              spotCatalog: _browseCatalog,
              catalogStatus: _catalogStatus,
              catalogFailure: _exactCatalogFailure ?? _catalogFailure,
              probing: _exactLookupWaiting,
              onExactMarketQuery: _requestExactMarket,
              onHistory: defaultTargetPlatform == TargetPlatform.android &&
                      widget.marketLoader == null
                  ? () => unawaited(_openMarketsHistory())
                  : null,
              onVisibleMarkets: (_catalogEnabled || _tickerEnabled)
                  ? _visibleMarketsChanged : null,
              watch: _watch,
              quotes: Map.unmodifiable(_quotes),
              refreshing: _quoteWaiting,
              onRefresh: _manualRefresh,
              showSpotHealth: widget.marketRefreshEnabled,
              spotFailure: _spotFailure,
              tickerCaption: _tickerCaption(context),
              onChart: _openSymbol,
            ),
            if (!_quantMounted)
              const SizedBox.shrink()
            else TickerMode(
              enabled: _tab == _quantTab,
              child: Preview34QuantWorkspaceScreen(
                workspace: _research,
                launcher: _quantLauncher,
                researchCurrent: _captureQuantVisit,
                researchRouteCurrent: _captureResumableQuantRoute,
                openPaperDesk: () => unawaited(_openPaperDesk()),
                embedded: true,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _tab == 1 && _immersive
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: insetTabs
                    ? const EdgeInsets.fromLTRB(6.5, 6, 6.5, 0)
                    : EdgeInsets.zero,
                child: DecoratedBox(
                  key: const Key('preview34-bottom-bar'),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: insetTabs
                        ? Border.all(color: p.line)
                        : Border(top: BorderSide(color: p.line)),
                    borderRadius: insetTabs ? BorderRadius.circular(13) : null,
                  ),
                  child: Row(
                    children: [
                      for (final (index, label, icon) in tabs)
                        Expanded(
                          child: PreviewAction(
                            key: ValueKey('preview34-tab-$index'),
                            label: label,
                            visibleLabel: index == _quantTab
                                ? l('الأبحاث', 'Quant')
                                : null,
                            size: insetTabs ? 58 : 52,
                            horizontalPadding: 3,
                            stacked: true,
                            icon: icon,
                            iconSize: 21,
                            showLabel: true,
                            flatSelection: true,
                            tabIndicator: true,
                            indicatorAtTop: !insetTabs,
                            selected: _tab == index,
                            onPressed: () => _select(index),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class Preview34Markets extends StatefulWidget {
  const Preview34Markets({
    super.key,
    required this.watch,
    required this.quotes,
    required this.refreshing,
    required this.onRefresh,
    required this.onSelected,
    this.active = true,
    this.showSpotHealth = false,
    this.spotFailure,
    this.tickerCaption,
    this.onQuoteScope,
    this.clock = DateTime.now,
  });
  final WatchlistController watch;
  final Map<String, PreviewMarketStat> quotes;
  final bool refreshing;
  final VoidCallback onRefresh;
  final ValueChanged<TradeSymbol> onSelected;
  final DateTime Function() clock;
  final bool active;
  final bool showSpotHealth;
  final PreviewSpotFailure? spotFailure;
  final String? tickerCaption;
  final ValueChanged<List<TradeSymbol>>? onQuoteScope;
  @override
  State<Preview34Markets> createState() => _Preview34MarketsState();
}

class _Preview34MarketsState extends State<Preview34Markets> {
  late bool _only;
  late int? _activeListId;
  late String? _activeListName;
  late bool _compactQuotes;
  String _query = '';
  String? _reportedQuoteScope;
  int _searchRevision = 0;
  bool _broadenedSearch = false;
  final _rowsScroll = ScrollController(keepScrollOffset: false);
  double _savedBrowseOffset = 0;
  int _scrollRevision = 0;
  InstrumentKind? _category;
  late ({PreviewMarketSort field, bool descending}) _quoteOrder;
  PreviewMarketSort get _sort => _quoteOrder.field;
  bool get _descending => _quoteOrder.descending;

  @override
  void initState() {
    super.initState();
    // Capture the pre-load preference snapshot now. A lazy initializer could
    // read the newly restored ID inside its own notification and miss the
    // transition from the unscoped view to the exact active watchlist.
    _activeListId = widget.watch.activeCollectionId;
    _activeListName = widget.watch.activeCollectionName;
    _only = _activeListId != null;
    _compactQuotes = widget.watch.compactQuotes;
    _quoteOrder = widget.watch.quoteOrder;
    widget.watch.addListener(_syncQuotePreferences);
  }

  @override
  void didUpdateWidget(covariant Preview34Markets oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.watch, widget.watch)) {
      oldWidget.watch.removeListener(_syncQuotePreferences);
      _activeListId = widget.watch.activeCollectionId;
      _activeListName = widget.watch.activeCollectionName;
      _only = _activeListId != null;
      _broadenedSearch = false;
      _savedBrowseOffset = 0;
      _jumpRows(0);
      _compactQuotes = widget.watch.compactQuotes;
      _quoteOrder = widget.watch.quoteOrder;
      widget.watch.addListener(_syncQuotePreferences);
    }
  }

  void _syncQuotePreferences() {
    final compact = widget.watch.compactQuotes;
    final order = widget.watch.quoteOrder;
    final active = widget.watch.activeCollectionId;
    final name = widget.watch.activeCollectionName;
    if (compact != _compactQuotes || order != _quoteOrder ||
        active != _activeListId || name != _activeListName) {
      setState(() {
        if (active != _activeListId) {
          _activeListId = active;
          _only = active != null;
          _broadenedSearch = false;
          _savedBrowseOffset = 0;
          _jumpRows(0);
        }
        _activeListName = name;
        _compactQuotes = compact;
        _quoteOrder = order;
      });
    }
  }

  @override
  void dispose() {
    widget.watch.removeListener(_syncQuotePreferences);
    _rowsScroll.dispose();
    super.dispose();
  }

  void _submitSearch(String raw) {
    // Leave broad, blank or venue-only searches in the list rather than
    // unexpectedly opening the one symbol that happens to survive a filter.
    final matching = previewFindSymbols(
      raw,
      extra: widget.watch.spotCatalog,
      category: _effectiveCategory,
    ).map((symbol) => (symbol.source, symbol.code)).toSet();
    final eligible = widget.watch
        .visible(favoritesOnly: _effectiveOnly, category: _effectiveCategory)
        .where((symbol) =>
            matching.contains((symbol.source, symbol.code)) &&
            previewExplicitTicker(raw, symbol))
        .take(2)
        .toList(growable: false);
    if (eligible.length != 1) return;
    _openSearchResult(eligible.single);
  }

  void _openSearchResult(TradeSymbol symbol) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onSelected(symbol);
  }

  void _jumpRows(double offset) {
    final revision = ++_scrollRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _scrollRevision || !_rowsScroll.hasClients) return;
      final position = _rowsScroll.position;
      if (!position.hasContentDimensions) return;
      _rowsScroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent).toDouble());
    });
  }

  void _changeQuery(String value) {
    final before = _query.trim();
    final next = value.trim();
    if (before == next) return;
    final start = before.isEmpty && next.isNotEmpty;
    final finish = before.isNotEmpty && next.isEmpty;
    if (start) _savedBrowseOffset = _rowsScroll.hasClients ? _rowsScroll.offset : 0;
    setState(() {
      _query = value;
      if (finish) _broadenedSearch = false;
    });
    _jumpRows(finish ? _savedBrowseOffset : 0);
  }

  void _applyScope(InstrumentKind? category, bool only) {
    setState(() {
      _category = category;
      _only = only;
      _broadenedSearch = false;
      _savedBrowseOffset = 0;
    });
    _jumpRows(0);
  }

  void _clearFilters() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _query = '';
      _category = null;
      _only = false;
      _broadenedSearch = false;
      _savedBrowseOffset = 0;
      _searchRevision++;
    });
    _jumpRows(0);
  }

  bool get _hasScopeFilter => _only || _category != null;
  bool get _effectiveOnly => !_broadenedSearch && _only;
  InstrumentKind? get _effectiveCategory => _broadenedSearch ? null : _category;

  void _toggleSearchScope({bool toggle = true}) {
    if (_query.trim().isEmpty || !_hasScopeFilter) return;
    setState(() => _broadenedSearch = toggle ? !_broadenedSearch : true);
    _jumpRows(0);
  }

  Widget _searchStatus(BuildContext context, int count) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final compact = MediaQuery.sizeOf(context).width < 300 ||
        MediaQuery.textScalerOf(context).scale(13) > 16;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.line.withAlpha(48),
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 0),
        child: Row(children: [
          PreviewGlyph(Icons.search, size: 15, color: p.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  l('نتائج البحث: $count', 'Search results: $count'),
                  key: const Key('preview34-market-search-count'),
                  style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: p.ink),
                ),
              ),
            ),
          ),
          if (_hasScopeFilter)
            Flexible(
              child: PreviewAction(
                key: const Key('preview34-market-expand-scope'),
                label: _broadenedSearch
                    ? l('العودة للفلاتر الحالية', 'Return to current filters')
                    : l('البحث في كل الرموز', 'Search all symbols'),
                visibleLabel: _broadenedSearch
                    ? (compact ? l('النطاق', 'Scope') : l('الفلاتر الحالية', 'Current filters'))
                    : (compact ? l('الكل', 'All') : l('كل الرموز', 'All symbols')),
                horizontalPadding: compact ? 4 : 10,
                showLabel: true,
                labelLines: 2,
                onPressed: () => _toggleSearchScope(),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _emptyResults(
    BuildContext context, {
    required bool noFavorites,
    required bool scopedSearch,
  }) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final title = noFavorites
        ? (_activeListName == null
            ? l('لا توجد رموز مفضلة', 'No favorites yet')
            : l('القائمة فارغة', 'This watchlist is empty'))
        : l('لا نتائج مطابقة', 'No matching symbols');
    final body = scopedSearch
        ? l('لا يوجد تطابق ضمن الفلاتر الحالية.',
            'No matches within the current filters.')
        : noFavorites
        ? l(
            'اعرض كل الرموز واضغط على النجمة لإضافة رمز إلى القائمة.',
            'Browse all symbols, then star one to add it to this list.',
          )
        : l(
            'جرّب اسمًا أو رمزًا أو مصدر بيانات مختلفًا.',
            'Try a different name, symbol, or venue.',
          );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          key: const Key('preview34-market-empty'),
          mainAxisSize: MainAxisSize.min,
          children: [
            PreviewGlyph(
              noFavorites ? Icons.star_border : Icons.search,
              size: 24,
              color: p.muted,
            ),
            const SizedBox(height: 8),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: p.ink,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 13),
            ),
            const SizedBox(height: 8),
            PreviewAction(
              key: const Key('preview34-market-clear-filters'),
              label: scopedSearch
                  ? l('البحث في كل الرموز', 'Search all symbols')
                  : _broadenedSearch
                  ? l('العودة للفلاتر الحالية', 'Return to current filters')
                  : noFavorites
                  ? l('عرض كل الرموز', 'Browse all symbols')
                  : l('مسح عوامل التصفية', 'Clear filters'),
              showLabel: true,
              onPressed: scopedSearch
                  ? () => _toggleSearchScope(toggle: false)
                  : _broadenedSearch
                      ? () => _toggleSearchScope()
                      : _clearFilters,
            ),
          ],
        ),
      ),
    );
  }

  void _order(PreviewMarketSort selected) => widget.watch.setQuoteOrder(
    selected,
    descending:
        selected == _sort ? !_descending : selected != PreviewMarketSort.symbol,
  );

  Future<void> _showLists() async {
    final accepted = await showPreviewWatchlistCollections(context, widget.watch);
    if (!mounted || !accepted) return;
    setState(() {
      _only = true;
      _category = null;
      _query = '';
      _broadenedSearch = false;
      _savedBrowseOffset = 0;
      _searchRevision++;
    });
    _jumpRows(0);
  }

  Iterable<TradeSymbol> _inspectableRows() {
    final query = _query.trim();
    final matches = query.isEmpty
        ? null
        : previewFindSymbols(query, category: _effectiveCategory, extra: widget.watch.spotCatalog)
            .map((s) => (s.source, s.code)).toSet();
    return widget.watch.visible(
      favoritesOnly: _effectiveOnly, category: _effectiveCategory,
    ).where((s) => preview34CanInspectPublicQuote(s) &&
        (matches == null || matches.contains((s.source, s.code))));
  }

  Future<void> _inspectQuote(TradeSymbol chosen) async {
    bool matches(TradeSymbol row) =>
        row.source == chosen.source && row.code == chosen.code;
    if (!mounted || !widget.active || !_inspectableRows().any(matches)) return;
    final watch = widget.watch;
    final scope = (_query, _category, _only, _activeListId, _broadenedSearch);
    bool owned() => mounted && widget.active && identical(widget.watch, watch) &&
        scope == (_query, _category, _only, _activeListId, _broadenedSearch);
    final move = watch.draftPublicMove(chosen);
    final requested = await showPreview34PublicQuoteDetails(
      context, symbol: chosen, quotes: widget.quotes,
      sampledAt: widget.clock().millisecondsSinceEpoch, offerChart: true,
      failure: widget.spotFailure,
      moveToWatchlist: move == null ? null : (panel) =>
          showPreviewWatchlistMove(panel, watch, move, current: owned),
    );
    if (!owned() || !requested ||
        ModalRoute.of(context)?.isCurrent != true) return;
    for (final eligible in _inspectableRows()) {
      if (matches(eligible)) {
        _openSearchResult(eligible);
        return;
      }
    }
  }

  Future<void> _chooseQuote() async {
    if (!mounted) return;
    final rows = _inspectableRows().toList();
    if (rows.isEmpty) return;
    final chosen = await showPreviewPanel<TradeSymbol>(
      context,
      previewLabel(context, 'اختر رمزًا للتفاصيل', 'Choose a quote to inspect'),
      Builder(builder: (panel) => Column(
        children: [
          for (final s in rows)
            PreviewRow(
              key: ValueKey('preview34-watchlist-inspect-picker-${s.code}'),
              title: s.code, titleDirection: TextDirection.ltr,
              subtitle: previewVenue(s),
              onTap: () => Navigator.pop(panel, s),
            ),
        ],
      )),
      fitContent: true,
    );
    if (chosen != null) await _inspectQuote(chosen);
  }

  Future<void> _menu({bool compact = false}) async {
    if (compact) FocusManager.instance.primaryFocus?.unfocus();
    final selection = await showPreviewPanel<VoidCallback>(
      context,
      compact
          ? previewLabel(context, 'التصفية والفرز', 'Filter and sort')
          : previewLabel(context, 'عرض قائمة المراقبة', 'Watchlist view'),
      Builder(
        builder: (panel) => Column(
          children: [
            if (compact) ...[
              if (_query.trim().isNotEmpty && _hasScopeFilter)
                PreviewRow(
                  key: const Key('preview34-market-compact-search-scope'),
                  title: _broadenedSearch
                      ? previewLabel(panel, 'العودة للفلاتر الحالية', 'Return to current filters')
                      : previewLabel(panel, 'البحث في كل الرموز', 'Search all symbols'),
                  onTap: () => Navigator.pop<VoidCallback>(panel, () => _toggleSearchScope()),
                ),
              PreviewRow(
                key: const Key('preview34-market-compact-refresh'),
                title: widget.refreshing
                    ? previewLabel(panel, 'جارٍ تحديث الأسعار', 'Refreshing quotes')
                    : previewLabel(panel, 'تحديث الأسعار', 'Refresh quotes'),
                onTap: widget.refreshing
                    ? null
                    : () => Navigator.pop<VoidCallback>(panel, () {
                        if (!widget.refreshing) widget.onRefresh();
                      }),
              ),
            ],
            PreviewRow(
              key: const Key('preview34-market-watchlists'),
              title: previewLabel(panel, 'قوائم المراقبة', 'Watchlists'),
              subtitle: _activeListName ?? previewLabel(panel, 'المفضلة', 'Favorites'),
              onTap: () => Navigator.pop<VoidCallback>(
                panel, () => unawaited(_showLists())),
            ),
            if (_inspectableRows().isNotEmpty)
              PreviewRow(
                key: const Key('preview34-watchlist-inspect-menu'),
                title: previewLabel(panel, 'تفاصيل السوق', 'Quote details'),
                subtitle: previewLabel(panel,
                  'اضغط مطولًا على صف Binance أو اختر رمزًا هنا',
                  'Hold a Binance row or choose a symbol here'),
                onTap: () => Navigator.pop<VoidCallback>(
                  panel, () => unawaited(_chooseQuote())),
              ),
            if (compact) ...[
              PreviewMarketFilters(
                selected: _effectiveCategory,
                onSelect: (kind) => Navigator.pop<VoidCallback>(
                  panel,
                  () => _applyScope(kind, _effectiveOnly),
                ),
              ),
              PreviewRow(
                title: previewLabel(panel, 'المفضلة', 'Favorites'),
                subtitle: _effectiveOnly
                    ? previewLabel(panel, 'عرض المفضلة فقط', 'Favorites only')
                    : previewLabel(panel, 'عرض كل الرموز', 'All symbols'),
                onTap: () => Navigator.pop<VoidCallback>(
                  panel,
                  () => _applyScope(_effectiveCategory, !_effectiveOnly),
                ),
              ),
            ],
            PreviewRow(
              key: const ValueKey('preview34-market-layout-mode'),
              title: previewLabel(panel, 'عرض السوق', 'Quote layout'),
              subtitle: _compactQuotes
                  ? previewLabel(panel, 'مضغوط', 'Compact')
                  : previewLabel(panel, 'جدول', 'Table'),
              trailing: Padding(
                padding: const EdgeInsetsDirectional.only(end: 14),
                child: PreviewGlyph(
                  Icons.swap_vert,
                  color: PreviewPalette.of(panel).muted,
                  size: 16,
                ),
              ),
              onTap: () => Navigator.pop<VoidCallback>(
                panel,
                () => widget.watch.setCompactQuotes(!_compactQuotes),
              ),
            ),
            for (final item in [
              (
                PreviewMarketSort.listed,
                previewLabel(panel, 'ترتيب القائمة', 'Listed order'),
              ),
              (
                PreviewMarketSort.symbol,
                previewLabel(panel, 'الرمز', 'Symbol'),
              ),
              (
                PreviewMarketSort.price,
                previewLabel(panel, 'آخر سعر', 'Last price'),
              ),
              (
                PreviewMarketSort.change,
                previewLabel(panel, 'التغير خلال 24 ساعة', '24h change'),
              ),
            ])
              PreviewRow(
                key: ValueKey('preview34-market-sort-${item.$1.name}'),
                title: item.$2,
                subtitle: item.$1 == _sort
                    ? previewLabel(panel, 'الحالي', 'Current')
                    : null,
                trailing: item.$1 == _sort && _sort != PreviewMarketSort.listed
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 16),
                        child: Text(
                          _descending
                              ? previewLabel(panel, 'تنازلي', 'Descending')
                              : previewLabel(panel, 'تصاعدي', 'Ascending'),
                        ),
                      )
                    : null,
                onTap: () =>
                    Navigator.pop<VoidCallback>(panel, () => _order(item.$1)),
              ),
          ],
        ),
      ),
      fitContent: true,
    );
    if (mounted) selection?.call();
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return LayoutBuilder(
      builder: (context, frame) => _buildMarkets(
        context,
        p,
        l,
        tightHeight:
            frame.maxHeight < 224 ||
            (frame.maxHeight < 260 &&
                MediaQuery.textScalerOf(context).scale(16) > 24),
      ),
    );
  }

  void _reportQuoteScope(List<TradeSymbol> symbols) {
    if (!widget.active) {
      _reportedQuoteScope = null;
      return;
    }
    if (widget.onQuoteScope == null) return;
    final eligible = symbols.where((x) => x.admittedPublicSpotFeed)
        .take(Preview34TickerPlan.limit).toList(growable: false);
    final identity = eligible.map((s) => s.code).join(',');
    if (identity == _reportedQuoteScope) return;
    _reportedQuoteScope = identity;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active && identity == _reportedQuoteScope) {
        widget.onQuoteScope?.call(eligible);
      }
    });
  }

  Widget _buildMarkets(
    BuildContext context,
    PreviewPalette p,
    String Function(String, String) l, {
    required bool tightHeight,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: widget.watch,
          builder: (context, _) => widget.watch.restoreBlocked
              ? TextButton.icon(
                  key: const Key('watchlist-restore-retry'),
                  icon: const Icon(Icons.refresh),
                  onPressed: widget.watch.restoring ? null : widget.watch.load,
                  label: Text(l('التغييرات مؤقتة · استعد القائمة المحفوظة',
                      'Changes are temporary · Restore saved list')),
                )
              : const SizedBox.shrink(),
        ),
        if (!tightHeight)
          PreviewChromeBar(
            key: const ValueKey('preview34-watchlist-header'),
            title: _activeListName ?? l('قائمة المراقبة', 'Watchlist'),
            titleControl: PreviewTapRegion(
              key: const Key('preview34-watchlist-switcher'),
              label: l('تبديل قوائم المراقبة', 'Switch watchlists'),
              value: _activeListName ?? l('المفضلة', 'Favorites'),
              onTap: () => unawaited(_showLists()),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Flexible(child: PreviewHeading(
                      title: _activeListName ?? l('قائمة المراقبة', 'Watchlist'),
                      size: PreviewHeadingSize.compact,
                    )),
                    const SizedBox(width: 4),
                    PreviewGlyph(Icons.expand_more, color: p.muted, size: 16),
                  ],
                ),
              ),
            ),
            drawDivider: false,
            actions: [
              PreviewAction(
                key: const Key('preview34-market-sort'),
                label: l('عرض وفرز', 'View and sort'),
                icon: Icons.more_horiz,
                onPressed: _menu,
              ),
              PreviewAction(
                label: widget.refreshing
                    ? l('جارٍ تحديث الأسعار', 'Refreshing quotes')
                    : l('تحديث الأسعار', 'Refresh quotes'),
                icon: Icons.refresh,
                onPressed: widget.refreshing ? null : widget.onRefresh,
              ),
            ],
          ),
        if (widget.showSpotHealth)
          ListenableBuilder(
            listenable: widget.watch,
            builder: (context, _) {
              final visible = previewMarketSnapshot(
                _inspectableRows(), widget.quotes,
                widget.clock().millisecondsSinceEpoch,
                sort: PreviewMarketSort.listed, descending: false,
              );
              return PreviewSpotHealth(refreshing: widget.refreshing,
                quotes: visible.where((row) => row.stat != null).length,
                failure: widget.spotFailure, tickerCaption: widget.tickerCaption);
            },
          ),
        Padding(
          key: const Key('preview34-market-search-slot'),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: PreviewSearch(
                  key: ValueKey(_searchRevision),
                  label: l('ابحث عن رمز أو سوق', 'Search symbol or venue'),
                  onChanged: _changeQuery,
                  onSubmitted: _submitSearch,
                ),
              ),
              if (tightHeight)
                PreviewAction(
                  key: const Key('preview34-market-compact-controls'),
                  label: l('التصفية والفرز', 'Filter and sort'),
                  icon: Icons.more_horiz,
                  selected:
                      _only ||
                      _category != null ||
                      _sort != PreviewMarketSort.listed,
                  onPressed: () => _menu(compact: true),
                ),
            ],
          ),
        ),
        tightHeight
            ? const SizedBox.shrink()
            : Row(
                children: [
                  Expanded(
                    child: PreviewMarketFilters(
                      selected: _effectiveCategory,
                      onSelect: (v) => _applyScope(v, _effectiveOnly),
                    ),
                  ),
                  PreviewAction(
                    key: const Key('preview34-market-favorites-filter'),
                    label: _activeListName == null
                        ? l('المفضلة', 'Favorites')
                        : l('رموز القائمة', 'Watchlist symbols'),
                    icon: _effectiveOnly ? Icons.star : Icons.star_border,
                    selected: _effectiveOnly,
                    onPressed: () => _applyScope(_effectiveCategory, !_effectiveOnly),
                  ),
                ],
              ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scaler = MediaQuery.textScalerOf(context);
              final columns = _MarketColumns.forWidth(
                constraints.maxWidth,
                scaledMetricSize: scaler.scale(12),
              );
              final stacked = columns.stacked;
              const badgeWidth = _MarketColumns.badge;
              const actionWidth = _MarketColumns.favorite;
              // Quotes share one aligned rail in compact mode, rather than
              // consume separate full-width columns. Narrow or large-text
              // rows retain the accessible stacked fallback.
              final inlineCompact =
                  _compactQuotes &&
                  constraints.maxWidth >= 280 &&
                  scaler.scale(12) <= 18;
              final priceWidth = columns.price;
              final changeWidth = columns.change;
              return Column(
                children: [
                  if (!tightHeight && !_compactQuotes && _query.trim().isEmpty)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: p.line)),
                      ),
                      child: Row(
                        children: [
                          if (!stacked) const SizedBox(width: badgeWidth),
                          Expanded(
                            child: _header(
                              l('الرمز', 'Symbol'),
                              PreviewMarketSort.symbol,
                              sortControl: stacked,
                            ),
                          ),
                          if (stacked) ...[
                            Expanded(
                              child: _header(
                                l('آخر سعر', 'Last'),
                                PreviewMarketSort.price,
                                sortControl: true,
                              ),
                            ),
                            Expanded(
                              child: _header(
                                l('24س %', '24h %'),
                                PreviewMarketSort.change,
                                sortControl: true,
                              ),
                            ),
                          ] else ...[
                            SizedBox(
                              width: priceWidth,
                              child: _header(
                                l('آخر سعر', 'Last'),
                                PreviewMarketSort.price,
                              ),
                            ),
                            SizedBox(
                              width: changeWidth,
                              child: _header(
                                l('24س %', '24h %'),
                                PreviewMarketSort.change,
                              ),
                            ),
                            const SizedBox(width: actionWidth),
                          ],
                        ],
                      ),
                    ),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: widget.watch,
                      builder: (context, _) {
                        // Use the chart picker's provider-qualified search,
                        // without replacing the user's watchlist sort order.
                        final matchingSymbols = _query.trim().isEmpty
                            ? null
                            : previewFindSymbols(
                                _query,
                                extra: widget.watch.spotCatalog,
                                category: _effectiveCategory,
                              ).map((symbol) => (symbol.source, symbol.code)).toSet();
                        final scoped = widget.watch.visible(
                          favoritesOnly: _effectiveOnly,
                          category: _effectiveCategory,
                        ).where((s) => matchingSymbols?.contains(
                            (s.source, s.code)) ?? true).toList();
                        _reportQuoteScope(scoped);
                        final visible = previewMarketSnapshot(
                          scoped, widget.quotes,
                          widget.clock().millisecondsSinceEpoch,
                          sort: _sort,
                          descending: _descending,
                        );
                        final searching = matchingSymbols != null;
                        if (visible.isEmpty) {
                          return _emptyResults(
                            context,
                            scopedSearch: searching && _hasScopeFilter && !_broadenedSearch,
                            noFavorites: !searching &&
                                _only &&
                                widget.watch.visible(favoritesOnly: true).isEmpty,
                          );
                        }
                        // The quote feed can reorder a sorted watchlist
                        // without any gesture. Preserve the focused row by
                        // instrument identity, never by the replacing index.
                        final positions = {
                          for (final (index, row) in visible.indexed)
                            ValueKey('preview34-market-row-${row.symbol.code}'):
                                index,
                        };
                        final rows = ListView.builder(
                          key: const Key('preview34-market-rows'),
                          controller: _rowsScroll,
                          findChildIndexCallback: (key) => positions[key],
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final row = visible[index];
                            final symbol = row.symbol, stat = row.stat;
                            final change = stat?.changePercent;
                            final favorite = widget.watch.isFavorite(
                              symbol.code,
                            );
                            final changeText = change == null
                                ? '—'
                                : '${change > 0 ? '+' : ''}${change.toStringAsFixed(2)}%';
                            final value = stat?.compactLast ?? '—';
                            final description = previewInstrumentTitle(
                              context,
                              symbol,
                            );
                            final venue = previewVenue(symbol);
                            final changeInk = change == null || change == 0
                                ? p.muted
                                : change > 0
                                ? (Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? const Color(0xff57d1a9)
                                      : const Color(0xff00775f))
                                : (Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? const Color(0xffff8e95)
                                      : const Color(0xffb72336));
                            final identity = Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    symbol.code,
                                    key: ValueKey('market-${symbol.code}'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textDirection: TextDirection.ltr,
                                    style: TextStyle(
                                      color: p.ink,
                                      fontSize: 14,
                                      height: 1.2,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$venue · $description',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.muted,
                                      height: 1.2,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            );
                            final badge = SizedBox(
                              width: badgeWidth,
                              child: _MarketBadge(symbol: symbol),
                            );
                            final priceKey = ValueKey(
                              'preview34-price-${symbol.code}',
                            );
                            final changeKey = ValueKey(
                              'preview34-change-${symbol.code}',
                            );
                            final priceInk = stat == null ? p.muted : p.ink;
                            final content = inlineCompact
                                ? Row(
                                    key: ValueKey(
                                      'preview34-compact-${symbol.code}',
                                    ),
                                    children: [
                                      badge,
                                      Expanded(child: identity),
                                      SizedBox(
                                        width: math.max(
                                          priceWidth,
                                          changeWidth,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _metric(
                                              value,
                                              double.infinity,
                                              priceInk,
                                              priceKey,
                                            ),
                                            if (stat != null)
                                              _metric(
                                                changeText,
                                                double.infinity,
                                                changeInk,
                                                changeKey,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                : stacked
                                ? Column(
                                    key: ValueKey(
                                      'preview34-stacked-${symbol.code}',
                                    ),
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          badge,
                                          Expanded(child: identity),
                                          if (stat == null)
                                            _metric(
                                              value,
                                              28,
                                              priceInk,
                                              priceKey,
                                            ),
                                        ],
                                      ),
                                      if (stat != null)
                                        Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                start: 12,
                                                bottom: 5,
                                              ),
                                          child: LayoutBuilder(
                                            builder: (context, metricRoom) {
                                              if (scaler.scale(12) > 15 &&
                                                  metricRoom.maxWidth <
                                                      priceWidth +
                                                          changeWidth) {
                                                return Column(
                                                  children: [
                                                    _metric(
                                                      value,
                                                      double.infinity,
                                                      priceInk,
                                                      priceKey,
                                                    ),
                                                    _metric(
                                                      changeText,
                                                      double.infinity,
                                                      changeInk,
                                                      changeKey,
                                                    ),
                                                  ],
                                                );
                                              }
                                              return Row(
                                                children: [
                                                  Expanded(
                                                    flex: 3,
                                                    child: _metric(
                                                      value,
                                                      double.infinity,
                                                      priceInk,
                                                      priceKey,
                                                    ),
                                                  ),
                                                  Expanded(
                                                    flex: 2,
                                                    child: _metric(
                                                      changeText,
                                                      double.infinity,
                                                      changeInk,
                                                      changeKey,
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                    ],
                                  )
                                : Row(
                                    children: [
                                      badge,
                                      Expanded(child: identity),
                                      _metric(
                                        value,
                                        priceWidth,
                                        priceInk,
                                        priceKey,
                                      ),
                                      _metric(
                                        changeText,
                                        changeWidth,
                                        changeInk,
                                        changeKey,
                                      ),
                                    ],
                                  );
                            return DecoratedBox(
                              key: ValueKey(
                                'preview34-market-row-${symbol.code}',
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: p.line),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: PreviewTapRegion(
                                      key: ValueKey(
                                        'preview34-market-open-${symbol.code}',
                                      ),
                                      label:
                                          '${symbol.code} · $description · $venue',
                                      value: stat == null
                                          ? l(
                                              'السعر غير متاح',
                                              'Quote unavailable',
                                            )
                                          : '$value · $changeText',
                                      onTap: () => _openSearchResult(symbol),
                                      onLongPress: preview34CanInspectPublicQuote(symbol)
                                          ? () => unawaited(_inspectQuote(symbol))
                                          : null,
                                      longPressLabel: l('تفاصيل سوق ${symbol.code}',
                                          '${symbol.code} quote details'),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 48,
                                        ),
                                        child: content,
                                      ),
                                    ),
                                  ),
                                  PreviewAction(
                                    key: ValueKey(
                                      'preview34-favorite-${symbol.code}',
                                    ),
                                    size: actionWidth,
                                    iconSize: 18,
                                    label: _activeListName != null
                                        ? (favorite
                                            ? l('إزالة من القائمة', 'Remove from watchlist')
                                            : l('إضافة إلى القائمة', 'Add to watchlist'))
                                        : favorite
                                        ? l(
                                            'إزالة من المفضلة',
                                            'Remove favorite',
                                          )
                                        : l(
                                            'إضافة إلى المفضلة',
                                            'Add favorite',
                                          ),
                                    icon: favorite
                                        ? Icons.star
                                        : Icons.star_border,
                                    selected: favorite,
                                    flatSelection: true,
                                    onPressed: () {
                                      final watch = widget.watch;
                                      if (!watch.isFavorite(symbol.code) &&
                                          !watch.hasMemberRoom(watch.activeCollectionId)) {
                                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                          SnackBar(content: Text(l(
                                            'القائمة ممتلئة. أزل رمزًا لإضافة آخر.',
                                            'List full. Remove a symbol before adding another.',
                                          ))),
                                        );
                                        return;
                                      }
                                      watch.toggleFavorite(symbol.code);
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                        if (!searching || constraints.maxHeight < 125) {
                          return rows;
                        }
                        return Column(children: [
                          _searchStatus(context, visible.length),
                          Expanded(child: rows),
                        ]);
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _header(
    String label,
    PreviewMarketSort id, {
    bool sortControl = false,
  }) {
    final active = id == _sort;
    final direction = _descending
        ? previewLabel(context, 'تنازلي', 'Descending')
        : previewLabel(context, 'تصاعدي', 'Ascending');
    final actionLabel = sortControl
        ? previewLabel(context, 'فرز حسب $label', 'Sort by $label')
        : label;
    return PreviewAction(
      key: ValueKey('preview34-market-column-${id.name}'),
      selected: active,
      label: active ? '$actionLabel · $direction' : actionLabel,
      visibleLabel: label,
      horizontalPadding: 5,
      flatSelection: true,
      iconSize: 14,
      contentAlignment: id == PreviewMarketSort.symbol
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      icon: active
          ? (_descending ? Icons.arrow_downward : Icons.arrow_upward)
          : null,
      showLabel: true,
      onPressed: () => _order(id),
    );
  }

  Widget _metric(String value, double width, Color ink, Key key) => SizedBox(
    key: key,
    width: width,
    child: Padding(
      padding: const EdgeInsetsDirectional.only(end: 5, start: 4),
      child: Text(
        value,
        textAlign: Directionality.of(context) == TextDirection.ltr
            ? TextAlign.right
            : TextAlign.left,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: ink,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );
}

/// Geometry is resolved once for the entire table, including rows without a
/// quote. Sample text metrics are not a viewport breakpoint: fallback fonts
/// can have much wider glyphs and must not make a normal 320 dp table silently
/// switch to an unrelated header and cell geometry.
final class _MarketColumns {
  const _MarketColumns(this.price, this.change, {required this.stacked});

  static const badge = 42.0;
  static const favorite = 48.0;
  static const _minIdentity = 72.0;
  static const _minPrice = 80.0;
  static const _minChange = 67.0;
  static const _tableMinimum =
      badge + _minIdentity + _minPrice + _minChange + favorite;

  // Allow metrics more room for accessibility scaling, without pushing the
  // symbol or favorite off the table. At insufficient width, use two-line
  // cards with independent sort controls rather than pretending they align.
  factory _MarketColumns.forWidth(
    double width, {
    required double scaledMetricSize,
  }) {
    final scale = math.max(1.0, scaledMetricSize / 15.0);
    final price = math.max(
      _minPrice,
      (width >= 350 ? 96.0 : _minPrice) * scale,
    );
    final change = math.max(
      _minChange,
      (width >= 350 ? 78.0 : _minChange) * scale,
    );
    final stack =
        width < _tableMinimum ||
        badge + _minIdentity * scale + price + change + favorite > width;
    return _MarketColumns(price, change, stacked: stack);
  }

  final double price, change;
  final bool stacked;
}

/// TradeLab's own instrument marks. These are initials, not exchange logos.
class _MarketBadge extends StatelessWidget {
  const _MarketBadge({required this.symbol});
  final TradeSymbol symbol;
  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final mark = switch (symbol.code) {
      'BTCUSDT' => 'B',
      'ETHUSDT' => 'E',
      'XAUUSD' => 'Au',
      _ => symbol.code.substring(0, 2),
    };
    return Center(
      child: Container(
        width: 25,
        height: 25,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: p.layer, shape: BoxShape.circle),
        child: Text(
          mark,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            color: p.ink,
            fontSize: 11,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
          textScaler: TextScaler.noScaling,
        ),
      ),
    );
  }
}
