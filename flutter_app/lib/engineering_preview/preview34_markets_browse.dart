import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart';
import '../widgets/trade_design_system.dart';
import 'ep40_spot_scan.dart';
import 'preview34_market_discovery.dart';
import 'preview34_market_table.dart';
import 'preview34_market_quote_details.dart';
import 'preview34_symbol_picker.dart';
import 'preview34_ui.dart';

enum _MarketOrder { listed, changeHigh, changeLow, turnoverHigh, turnoverLow }

extension on _MarketOrder {
  bool get turnover =>
      this == _MarketOrder.turnoverHigh || this == _MarketOrder.turnoverLow;
  bool get descending =>
      this == _MarketOrder.turnoverHigh || this == _MarketOrder.changeHigh;

  String label(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return switch (this) {
      _MarketOrder.listed => l('ترتيب القائمة', 'Listed order'),
      _MarketOrder.changeHigh => l('أعلى تغير 24 س', 'Highest 24h change'),
      _MarketOrder.changeLow => l('أدنى تغير 24 س', 'Lowest 24h change'),
      _MarketOrder.turnoverHigh =>
        l('أعلى تداول USDT', 'Highest USDT turnover'),
      _MarketOrder.turnoverLow => l('أدنى تداول USDT', 'Lowest USDT turnover'),
    };
  }
}

enum PreviewSpotCatalogStatus { loading, unavailable, ready }

/// The public preview catalog. Broker lists are never implied by the static
/// watchlist symbols; this destination requests no account-backed data.
class Preview34MarketsBrowse extends StatefulWidget {
  const Preview34MarketsBrowse({
    super.key,
    required this.quotes,
    required this.refreshing,
    required this.onRefresh,
    required this.onChart,
    this.watch,
    this.active = true,
    this.showSpotHealth = false,
    this.spotCatalog = const [],
    this.onVisibleMarkets,
    this.catalogStatus,
    this.catalogFailure,
    this.spotFailure,
    this.tickerCaption,
    this.onHistory,
    this.onExactMarketQuery,
    this.probing = false,
    this.clock = DateTime.now,
  });

  final Map<String, PreviewMarketStat> quotes;
  final bool refreshing;
  final VoidCallback onRefresh;
  final ValueChanged<TradeSymbol> onChart;
  final WatchlistController? watch;
  final bool active;
  final bool showSpotHealth;
  final List<TradeSymbol> spotCatalog;
  final ValueChanged<List<TradeSymbol>>? onVisibleMarkets;
  final PreviewSpotCatalogStatus? catalogStatus;
  final PreviewSpotFailure? catalogFailure;
  final PreviewSpotFailure? spotFailure;
  final String? tickerCaption;
  final VoidCallback? onHistory;
  final ValueChanged<String>? onExactMarketQuery;
  final bool probing;
  final DateTime Function() clock;

  @override
  State<Preview34MarketsBrowse> createState() => _Preview34MarketsBrowseState();
}

class _Preview34MarketsBrowseState extends State<Preview34MarketsBrowse> {
  static final _catalog = List<TradeSymbol>.unmodifiable(
    tradeSymbols.where((symbol) =>
        symbol.source == TradeSource.binance &&
        const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code)),
  );
  int _page = 0;
  String _lastVisible = '';
  String _query = '';
  PreviewMarketCategory _category = PreviewMarketCategory.all;
  final _scroll = ScrollController();
  _MarketOrder _order = _MarketOrder.listed;
  Ep40SpotScan _scan = const Ep40SpotScan();

  Future<void> _configureScan() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await showPreviewPanel<Ep40SpotScan>(
      context,
      previewLabel(context, 'ماسح الأسواق', 'Market scanner'),
      Ep40SpotScanEditor(_scan),
      fitContent: true,
    );
    if (!mounted || !widget.active || result == null) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _scan = result);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _chooseOrder() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await showPreviewPanel<_MarketOrder>(
      context,
      previewLabel(context, 'ترتيب الأسواق', 'Sort markets'),
      Builder(
        builder: (panel) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in _MarketOrder.values)
              PreviewAction(
                key: ValueKey('preview34-markets-sort-${option.name}'),
                label: option.label(panel),
                showLabel: true,
                labelLines: 2,
                selected: _order == option,
                icon: _order == option ? Icons.check : null,
                contentAlignment: AlignmentDirectional.centerStart,
                onPressed: () {
                  if (ModalRoute.of(panel)?.isCurrent == true) {
                    Navigator.of(panel).pop(option);
                  }
                },
              ),
          ],
        ),
      ),
      fitContent: true,
    );
    if (!mounted || result == null || _order == result) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _order = result);
  }

  PreviewMarketCategory get _effectiveCategory =>
      _category == PreviewMarketCategory.activeWatchlist &&
              widget.watch?.activeCollectionId == null
          ? PreviewMarketCategory.all
          : _category;

  List<TradeSymbol> _search(String query) {
    final watch = widget.watch;
    return PreviewMarketDiscovery(
      widget.spotCatalog.isEmpty ? _catalog : widget.spotCatalog,
    ).search(
      query,
      category: _effectiveCategory,
      favorites: watch?.builtInFavorites ?? const {},
      watchlist: watch?.favorites ?? const {},
    );
  }

  void _selectCategory(PreviewMarketCategory category) {
    if (category == _effectiveCategory) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _category = category;
      _page = 0;
    });
  }

  void _submit(String raw) {
    final exact =
        _search(raw).where((s) => previewExplicitTicker(raw, s)).toList();
    if (exact.length == 1) _open(exact.single);
  }

  void _open(TradeSymbol symbol) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onChart(symbol);
  }

  Future<void> _watchlists(TradeSymbol symbol) async {
    final watch = widget.watch;
    if (watch == null || watch.publicTargets(symbol).isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showPreviewPanel<PublicWatchlistTarget>(
      context,
      previewLabel(context, 'حفظ في قوائم المراقبة', 'Save to watchlists'),
      AnimatedBuilder(
        animation: watch,
        builder: (panel, _) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                child: Text(
                  'Binance Spot · ${symbol.code}',
                  key: const Key('preview34-markets-watchlist-symbol'),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.start,
                ),
              ),
              for (final target in watch.publicTargets(symbol))
                PreviewRow(
                  key: ValueKey(
                      'preview34-markets-watchlist-target-${target.id ?? 0}'),
                  title: target.name ?? l('المفضلة', 'Favorites'),
                  subtitle: target.saved
                      ? l('محفوظ', 'Saved')
                      : watch.hasMemberRoom(target.id)
                          ? l('غير محفوظ', 'Not saved')
                          : l('القائمة ممتلئة', 'List full'),
                  trailing: PreviewAction(
                    key: ValueKey(
                        'preview34-markets-watchlist-edit-${target.id ?? 0}'),
                    label: target.saved
                        ? l('أزل ${symbol.code} من ${target.name ?? 'المفضلة'}',
                            'Remove ${symbol.code} from ${target.name ?? 'Favorites'}')
                        : l('أضف ${symbol.code} إلى ${target.name ?? 'المفضلة'}',
                            'Add ${symbol.code} to ${target.name ?? 'Favorites'}'),
                    visibleLabel:
                        target.saved ? l('إزالة', 'Remove') : l('إضافة', 'Add'),
                    showLabel: true,
                    onPressed: !target.saved && !watch.hasMemberRoom(target.id) ? null : () {
                      if (ModalRoute.of(panel)?.isCurrent == true) {
                        Navigator.pop(panel, target);
                      }
                    },
                  ),
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (!mounted || !identical(widget.watch, watch) || selected == null) return;
    final saved = !selected.saved;
    final updated = watch.setPublicMembership(
      symbol,
      collectionId: selected.id,
      saved: saved,
    );
    final message = !updated
        ? previewLabel(context, 'القائمة غير متاحة الآن.',
            'That list is no longer available.')
        : saved
            ? previewLabel(context, 'تم حفظ ${symbol.code} في القائمة.',
                '${symbol.code} saved to the list.')
            : previewLabel(context, 'تمت إزالة ${symbol.code} من القائمة.',
                '${symbol.code} removed from the list.');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _details(TradeSymbol symbol) async {
    if (!widget.active || !preview34CanInspectPublicQuote(symbol)) return;
    final query = _query;
    final category = _effectiveCategory;
    final requested = await showPreview34PublicQuoteDetails(
      context,
      symbol: symbol,
      quotes: widget.quotes,
      sampledAt: widget.clock().millisecondsSinceEpoch,
      offerChart: true,
      failure: widget.spotFailure,
    );
    if (!mounted ||
        !widget.active ||
        !requested ||
        _query != query ||
        _effectiveCategory != category ||
        ModalRoute.of(context)?.isCurrent != true) return;
    for (final eligible in _search(query)) {
      if (eligible.source == symbol.source && eligible.code == symbol.code) {
        _open(eligible);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final watch = widget.watch;
    return watch == null
        ? _content(context)
        : ListenableBuilder(
            listenable: watch,
            builder: (context, _) => _content(context),
          );
  }

  Widget _content(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final snapshot = PreviewMarketDiscovery.page(_search(_query), _page);
    final lastPage = snapshot.pages - 1;
    final page = snapshot.index;
    final visible = snapshot.symbols;
    final category = _effectiveCategory;
    final categories = [
      (
        PreviewMarketCategory.all,
        l('كل الأسواق', 'All markets'),
        Icons.grid_view
      ),
      if (widget.watch != null)
        (
          PreviewMarketCategory.favorites,
          l('المفضلة', 'Favorites'),
          Icons.bookmark_outline
        ),
      if (widget.watch?.activeCollectionName case final name?)
        (PreviewMarketCategory.activeWatchlist, name, Icons.list_alt),
    ];
    final pageIdentity = visible.map((s) => s.code).join(',');
    if (widget.active &&
        widget.onVisibleMarkets != null &&
        pageIdentity != _lastVisible) {
      _lastVisible = pageIdentity;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active && _lastVisible == pageIdentity) {
          widget.onVisibleMarkets?.call(visible);
        }
      });
    }
    final checked = previewMarketSnapshot(
      visible,
      widget.quotes,
      widget.clock().millisecondsSinceEpoch,
      sort: _order == _MarketOrder.listed || _order.turnover
          ? PreviewMarketSort.listed
          : PreviewMarketSort.change,
      descending: _order.descending,
    );
    // Keep subscription ownership with the unfiltered page. New ticks
    // may move any of its rows back into the visible set.
    final rows = checked.where((row) => _scan.accepts(row.stat)).toList();
    if (_order.turnover) {
      rows.sort((a, b) {
        final x = a.stat?.rollingWindow;
        final y = b.stat?.rollingWindow;
        final byCode = a.symbol.code.compareTo(b.symbol.code);
        if (x == null || y == null) {
          if (x == null && y == null) return byCode;
          return x == null ? 1 : -1;
        }
        final rank = x.compareQuoteTurnover(y);
        return rank == 0 ? byCode : (_order.descending ? -rank : rank);
      });
    }
    return Column(
      key: const Key('preview34-markets-browse'),
      children: [
        PreviewChromeBar(title: l('الأسواق', 'Markets'), actions: [
          if (widget.onHistory != null)
            PreviewAction(
              key: const Key('preview34-markets-history'),
              label: l('البيانات التاريخية', 'Historical data'),
              icon: Icons.history,
              onPressed: widget.onHistory,
            ),
          PreviewAction(
            key: const Key('preview34-markets-sort'),
            label: l('ترتيب الأسواق', 'Sort markets'),
            icon: Icons.sort,
            selected: _order != _MarketOrder.listed,
            onPressed: _chooseOrder,
          ),
          PreviewAction(
            key: const Key('preview34-markets-refresh'),
            label: l('تحديث الأسعار', 'Refresh prices'),
            icon: Icons.refresh,
            onPressed: widget.refreshing ? null : widget.onRefresh,
          ),
        ]),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 6),
          child: PreviewSearch(
            label: l('ابحث بالرمز أو المصدر', 'Search symbol or source'),
            onChanged: (query) {
              if (_scroll.hasClients) _scroll.jumpTo(0);
              setState(() {
                _query = query;
                _page = 0;
              });
              widget.onExactMarketQuery?.call(query);
            },
            onSubmitted: _submit,
          ),
        ),
        if (categories.length > 1)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (kind, label, icon) in categories)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: PreviewAction(
                      key: ValueKey('preview34-market-category-${kind.name}'),
                      label: label,
                      icon: icon,
                      showLabel: true,
                      selected: category == kind,
                      onPressed: () => _selectCategory(kind),
                    ),
                  ),
              ]),
            ),
          ),
        Expanded(
          child: ListView(
            key: const Key('preview34-markets-browse-scroll'),
            controller: _scroll,
            padding: const EdgeInsetsDirectional.fromSTEB(12, 5, 12, 15),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              WorkbenchSurface(
                highlight: true,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Binance Spot',
                          textDirection: TextDirection.ltr,
                          textAlign:
                              Directionality.of(context) == TextDirection.rtl
                                  ? TextAlign.right
                                  : TextAlign.left,
                          style: TextStyle(
                              color: p.ink,
                              fontSize: 18,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(
                          l('أزواج عامة للقراءة فقط. لا تُعرض حسابات الوسيط هنا.',
                              'Public, read-only pairs. Broker accounts are not shown here.'),
                          style: TextStyle(color: p.muted, fontSize: 12)),
                      PreviewAction(
                        key: const Key('ep40-scan-open'),
                        label: l('ماسح الأسواق', 'Market scanner'),
                        showLabel: true,
                        selected: _scan.active,
                        onPressed: widget.active ? _configureScan : null,
                      ),
                      if (_scan.active)
                        Text(l('نتائج الصفحة ${rows.length} من ${checked.length} · تُستبعد البيانات الناقصة',
                            'Page matches ${rows.length} of ${checked.length} · missing fields excluded'),
                            key: const Key('ep40-scan-count'),
                            style: TextStyle(color: p.muted, fontSize: 12)),
                      if (_order != _MarketOrder.listed)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _order.label(context),
                              key: const Key('preview34-markets-sorted-by'),
                              style: TextStyle(color: p.ink, fontSize: 12),
                            ),
                          ),
                        ),
                      if (widget.catalogStatus != null)
                        Text(
                          switch (widget.catalogStatus!) {
                            PreviewSpotCatalogStatus.loading => l(
                                'جارٍ قراءة قائمة Binance Spot…',
                                'Loading Binance Spot catalog…'),
                            PreviewSpotCatalogStatus.unavailable => l(
                                'تعذّرت القائمة الكاملة. تظهر الأزواج الأساسية أو المتحققة فقط.',
                                'Full catalog unavailable. Showing base or individually verified pairs.'),
                            PreviewSpotCatalogStatus.ready => l(
                                '${snapshot.matches} زوجًا مطابقًا · ترتيب الصفحة الحالية',
                                '${snapshot.matches} matching pairs · sort applies to this page'),
                          },
                          key: const Key('preview34-spot-catalog-status'),
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      if (widget.catalogFailure case final issue?)
                        Text(issue.label(context),
                            key: const Key('preview34-spot-catalog-failure'),
                            style: TextStyle(color: p.muted, fontSize: 12)),
                      if (widget.showSpotHealth)
                        PreviewSpotHealth(
                            refreshing: widget.refreshing,
                            quotes:
                                checked.where((row) => row.stat != null).length,
                            failure: widget.spotFailure,
                            tickerCaption: widget.tickerCaption),
                      if (widget.showSpotHealth)
                        Text(
                          l('أسعار حديثة في الصفحة: ${checked.where((row) => row.stat != null).length} من ${checked.length}',
                              'Fresh quotes on this page: ${checked.where((row) => row.stat != null).length} of ${checked.length}'),
                          key: const Key('preview34-markets-visible-quality'),
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                    ]),
              ),
              if (widget.refreshing && !widget.showSpotHealth)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(
                            l('جارٍ تحديث بيانات السوق…',
                                'Refreshing market data…'),
                            key: const Key('preview34-markets-loading'),
                            style: TextStyle(color: p.muted, fontSize: 12)))),
              if (rows.isNotEmpty &&
                  MediaQuery.sizeOf(context).width >= 314 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 16.1)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l('آخر سعر (USDT) · التغيّر وتداول 24 ساعة · وقت المصدر',
                        'Last (USDT) · 24h change & turnover · source time'),
                    key: const Key('preview34-market-live-fields'),
                    style: TextStyle(color: p.muted, fontSize: 11),
                  ),
                ),
              const SizedBox(height: 10),
              if (rows.isEmpty && checked.isNotEmpty && _scan.active)
                Text(l('لا نتائج في هذه الصفحة. عدّل الشروط أو حدّث الأسعار.',
                    'No matches on this page. Edit filters or refresh prices.'),
                    key: const Key('ep40-scan-empty'))
              else if (rows.isEmpty && widget.probing)
                Text(
                    l('جارٍ التحقق من الرمز لدى Binance…',
                        'Checking this symbol with Binance…'),
                    key: const Key('preview34-markets-exact-lookup'))
              else if (rows.isEmpty)
                Text(
                    category == PreviewMarketCategory.all
                        ? l('لا توجد أزواج عامة تطابق بحثك.',
                            'No matching public pairs.')
                        : l('لا توجد رموز محفوظة تطابق البحث.',
                            'No saved symbols match the search.'),
                    key: const Key('preview34-markets-empty'),
                    style: TextStyle(color: p.ink))
              else
                LayoutBuilder(builder: (context, constraints) {
                  const gap = 10.0;
                  final textScale =
                      MediaQuery.textScalerOf(context).scale(14) / 14;
                  final minCardWidth = 270 + (textScale - 1).clamp(0, 2) * 125;
                  final available = constraints.maxWidth;
                  final columns =
                      rows.length > 1 && available >= minCardWidth * 2 + gap
                          ? 2
                          : 1;
                  final width = (available - gap * (columns - 1)) / columns;
                  final compact = width >= 290 && textScale <= 1.15;
                  return Wrap(
                    key: const Key('preview34-markets-responsive-grid'),
                    spacing: gap,
                    children: [
                      for (final row in rows)
                        SizedBox(
                          width: width,
                          child: _PublicMarketCard(
                            key: ValueKey(
                                'preview34-markets-row-${row.symbol.code}'),
                            symbol: row.symbol,
                            stat: row.stat,
                            compact: compact,
                            showTurnover: _order.turnover ||
                                widget.spotCatalog.isNotEmpty,
                            onChart: () => _open(row.symbol),
                            onDetails: () => _details(row.symbol),
                            onWatchlists: widget.watch == null ||
                                    widget.watch!
                                        .publicTargets(row.symbol)
                                        .isEmpty
                                ? null
                                : () => _watchlists(row.symbol),
                          ),
                        ),
                    ],
                  );
                }),
              if (lastPage > 0)
                Row(
                  children: [
                    Expanded(
                        child: PreviewAction(
                      key: const Key('preview34-markets-prev-page'),
                      label: l('السابق', 'Previous'),
                      showLabel: true,
                      onPressed: page == 0
                          ? null
                          : () {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              setState(() => _page = page - 1);
                            },
                    )),
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text('${page + 1} / ${lastPage + 1}')),
                    Expanded(
                        child: PreviewAction(
                      key: const Key('preview34-markets-next-page'),
                      label: l('التالي', 'Next'),
                      showLabel: true,
                      onPressed: page == lastPage
                          ? null
                          : () {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              setState(() => _page = page + 1);
                            },
                    )),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PublicMarketCard extends StatelessWidget {
  const _PublicMarketCard(
      {super.key,
      required this.symbol,
      required this.stat,
      required this.compact,
      required this.showTurnover,
      required this.onChart,
      required this.onDetails,
      this.onWatchlists});
  final TradeSymbol symbol;
  final PreviewMarketStat? stat;
  final bool compact;
  final bool showTurnover;
  final VoidCallback onChart;
  final VoidCallback onDetails;
  final VoidCallback? onWatchlists;

  static String _asOf(int timestamp) {
    final iso = DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true)
        .toIso8601String();
    return '${iso.substring(0, 10)} ${iso.substring(11, 19)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final quote = stat;
    final change = quote?.changePercent;
    final up = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff57d1a9)
        : const Color(0xff00775f);
    final down = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffff8e95)
        : const Color(0xffb72336);
    final code = symbol.code;
    Widget data(String key, String label, String value, {Color? ink}) =>
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
            Text(value,
                key: ValueKey('preview34-markets-$key-$code'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                    color: ink ?? p.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700)),
          ]),
        );

    if (compact) {
      final turnover = quote?.rollingWindow?.quoteVolume;
      final rtl = Directionality.of(context) == TextDirection.rtl;
      Widget cell(String name, String label, String value,
          {Color? color, double size = 12, bool start = false}) {
        final semantic = '$label: $value';
        return Tooltip(
          message: semantic,
          excludeFromSemantics: true,
          child: Text(
            value,
            key: ValueKey('preview34-markets-$name-$code'),
            semanticsLabel: semantic,
            textAlign: start == rtl ? TextAlign.right : TextAlign.left,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color ?? p.ink,
              fontSize: size,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );
      }

      return DecoratedBox(
        key: ValueKey('preview34-compact-market-$code'),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(bottom: BorderSide(color: p.line)),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(6, 3, 0, 7),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  flex: 5,
                  child: PreviewAction(
                    key: ValueKey('preview34-markets-chart-$code'),
                    label: l('افتح شارت $code', 'Open $code chart'),
                    visibleLabel: code,
                    showLabel: true,
                    horizontalPadding: 0,
                    contentAlignment: AlignmentDirectional.centerStart,
                    onPressed: onChart,
                  )),
              const SizedBox(width: 6),
              Expanded(
                  flex: 5,
                  child: quote == null
                      ? Text(
                          l('لا يوجد سعر حديث مؤكد',
                              'No verified recent price'),
                          key: ValueKey('preview34-markets-unavailable-$code'),
                          maxLines: 2,
                          style: TextStyle(color: p.muted, fontSize: 11),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                              cell(
                                  'price',
                                  l('آخر سعر · USDT', 'Last price · USDT'),
                                  quote.last.toString(),
                                  size: 14),
                              cell('change', l('تغير 24 ساعة', '24h change'),
                                  '${change! > 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                                  color: change > 0
                                      ? up
                                      : change < 0
                                          ? down
                                          : p.ink),
                            ])),
              const SizedBox(width: 4),
              PreviewAction(
                key: ValueKey('preview34-markets-details-$code'),
                label: l('تفاصيل سوق $code', '$code quote details'),
                icon: Icons.info_outline,
                horizontalPadding: 1,
                onPressed: onDetails,
              ),
              if (onWatchlists != null)
                PreviewAction(
                  key: ValueKey('preview34-markets-watchlists-$code'),
                  label: l('قوائم مراقبة $code', '$code watchlists'),
                  icon: Icons.bookmark_border,
                  horizontalPadding: 1,
                  onPressed: onWatchlists,
                ),
            ]),
            if (quote != null || showTurnover)
              Row(children: [
                if (quote != null)
                  Expanded(
                      flex: 6,
                      child: cell(
                        'time',
                        l('وقت المصدر', 'Provider timestamp'),
                        _asOf(quote.closeTime),
                        color: p.muted,
                        size: 11,
                        start: true,
                      )),
                if (quote != null && showTurnover) const SizedBox(width: 8),
                if (showTurnover)
                  Expanded(
                      flex: 5,
                      child: turnover != null
                          ? cell(
                              'turnover',
                              l('تداول 24 ساعة · USDT', '24h turnover · USDT'),
                              turnover,
                              color: p.muted,
                              size: 11)
                          : Text(
                              l('تداول 24 ساعة غير متاح',
                                  '24h turnover unavailable'),
                              key: ValueKey(
                                  'preview34-markets-turnover-unavailable-$code'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.muted, fontSize: 11),
                            )),
              ]),
          ]),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsetsDirectional.fromSTEB(11, 9, 11, 3),
      decoration: BoxDecoration(
          color: p.layer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(code,
                textDirection: TextDirection.ltr,
                textAlign: Directionality.of(context) == TextDirection.rtl
                    ? TextAlign.right
                    : TextAlign.left,
                style: TextStyle(
                    color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          PreviewAction(
            key: ValueKey('preview34-markets-details-$code'),
            label: l('تفاصيل سوق $code', '$code quote details'),
            icon: Icons.info_outline,
            onPressed: onDetails,
          ),
          if (onWatchlists != null)
            PreviewAction(
              key: ValueKey('preview34-markets-watchlists-$code'),
              label: l('قوائم مراقبة $code', '$code watchlists'),
              icon: Icons.bookmark_border,
              onPressed: onWatchlists,
            ),
        ]),
        Text(previewInstrumentTitle(context, symbol),
            style: TextStyle(color: p.muted, fontSize: 12)),
        PreviewAction(
          key: ValueKey('preview34-markets-chart-$code'),
          label: l('افتح شارت $code', 'Open $code chart'),
          visibleLabel: l('فتح الشارت', 'Open chart'),
          showLabel: true,
          icon: Icons.show_chart,
          contentAlignment: AlignmentDirectional.centerStart,
          horizontalPadding: 0,
          onPressed: onChart,
        ),
        if (quote == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(l('لا يوجد سعر حديث مؤكد', 'No verified recent price'),
                key: ValueKey('preview34-markets-unavailable-$code'),
                style: TextStyle(color: p.muted, fontSize: 12)),
          )
        else ...[
          Wrap(spacing: 18, children: [
            data('price', l('آخر سعر · USDT', 'Last price · USDT'),
                quote.last.toString()),
            data('change', l('تغير 24 ساعة', '24h change'),
                '${change! > 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                ink: change > 0
                    ? up
                    : change < 0
                        ? down
                        : p.ink),
          ]),
          data('time', l('وقت المصدر', 'Provider timestamp'),
              _asOf(quote.closeTime)),
        ],
        if (showTurnover)
          if (quote?.rollingWindow?.quoteVolume case final String turnover)
            data('turnover', l('تداول 24 ساعة · USDT', '24h turnover · USDT'),
                turnover)
          else
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                l('تداول 24 ساعة غير متاح', '24h turnover unavailable'),
                key: ValueKey('preview34-markets-turnover-unavailable-$code'),
                style: TextStyle(color: p.muted, fontSize: 11),
              ),
            ),
      ]),
    );
  }
}
