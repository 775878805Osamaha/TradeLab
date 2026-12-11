import 'dart:async';

import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart';
import 'preview34_chart_screen.dart';
import 'preview34_ui.dart';
import 'preview34_market_table.dart';

class Preview34Shell extends StatefulWidget {
  const Preview34Shell({
    super.key,
    required this.dark,
    required this.onDark,
    required this.locale,
    required this.onLocale,
    this.marketLoader,
    this.statsLoader,
  });
  final bool dark;
  final ValueChanged<bool> onDark;
  final Locale locale;
  final ValueChanged<Locale> onLocale;
  final PreviewMarketLoader? marketLoader;
  final Future<PreviewMarketStat> Function(String)? statsLoader;
  @override
  State<Preview34Shell> createState() => _Preview34ShellState();
}

class _Preview34ShellState extends State<Preview34Shell> {
  final _watch = WatchlistController(
    preferenceKey: 'tradelab-preview34-watchlist-v1',
  );
  final _symbol = ValueNotifier<TradeSymbol?>(null);
  int _tab = 1;
  bool _immersive = false;
  final _market = PreviewSpotStats();
  final _quotes = <String, PreviewMarketStat>{};
  final _quoteExpiry = <String, Timer>{};
  bool _quoting = false;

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

  Future<void> _refresh() async {
    if (_quoting) return;
    _cancelQuoteExpiry();
    setState(() {
      _quoting = true;
      _quotes.clear();
    });
    await Future.wait(
      tradeSymbols.where((s) => s.source == TradeSource.binance).map((
        symbol,
      ) async {
        try {
          final quote = await (widget.statsLoader ?? _market.load)(symbol.code)
              .timeout(const Duration(seconds: 8));
          final now = DateTime.now().millisecondsSinceEpoch;
          if (!mounted || quote.symbol != symbol.code || !quote.freshAt(now))
            return;
          setState(() => _quotes[symbol.code] = quote);
          _expireQuote(
            symbol.code,
            Duration(milliseconds: quote.previewExpiryAt(now) - now),
          );
        } on Object {
          // A failed symbol never suppresses a healthy independent quote.
        }
      }),
    );
    if (mounted) setState(() => _quoting = false);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_watch.load());
  }

  @override
  void dispose() {
    _cancelQuoteExpiry();
    _market.close();
    _watch.dispose();
    _symbol.dispose();
    super.dispose();
  }

  void _select(int index) {
    setState(() => _tab = index);
    if (index == 0) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final l = (String ar, String en) => previewLabel(context, ar, en);
    final tabs = [
      (l('المراقبة', 'Watchlist'), Icons.bookmark_border),
      (l('الشارت', 'Chart'), Icons.show_chart),
      (l('الإعدادات', 'Settings'), Icons.settings_outlined),
    ];
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: [
            Preview34Markets(
              watch: _watch,
              quotes: Map.unmodifiable(_quotes),
              refreshing: _quoting,
              onRefresh: () => unawaited(_refresh()),
              onSelected: (value) {
                setState(() => _tab = 1);
                _symbol.value = value;
                _symbol.value = null;
              },
            ),
            TickerMode(
              enabled: _tab == 1,
              child: Preview34ChartScreen(
                active: _tab == 1,
                symbols: _symbol,
                loadMarket: widget.marketLoader,
                onAccount: () => unawaited(_account(context)),
                onImmersive: (expanded) {
                  if (mounted && expanded != _immersive)
                    setState(() => _immersive = expanded);
                },
              ),
            ),
            _Preferences(
              dark: widget.dark,
              onDark: widget.onDark,
              locale: widget.locale,
              onLocale: widget.onLocale,
            ),
          ],
        ),
      ),
      bottomNavigationBar: _tab == 1 && _immersive
          ? null
          : SafeArea(
              top: false,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.line)),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: PreviewAction(
                            key: ValueKey('preview34-tab-$i'),
                            label: tabs[i].$1,
                            stacked: true,
                            icon: tabs[i].$2,
                            showLabel: true,
                            selected: _tab == i,
                            onPressed: () => _select(i),
                          ),
                        ),
                      ),
                  ],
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
  });
  final WatchlistController watch;
  final Map<String, PreviewMarketStat> quotes;
  final bool refreshing;
  final VoidCallback onRefresh;
  final ValueChanged<TradeSymbol> onSelected;
  @override
  State<Preview34Markets> createState() => _Preview34MarketsState();
}

class _Preview34MarketsState extends State<Preview34Markets> {
  bool _only = false;
  String _query = '';
  InstrumentKind? _category;
  PreviewMarketSort _sort = PreviewMarketSort.listed;
  bool _descending = false;

  void _order(PreviewMarketSort selected) => setState(() {
        _descending = selected != PreviewMarketSort.listed &&
            (selected == _sort
                ? !_descending
                : selected != PreviewMarketSort.symbol);
        _sort = selected;
      });

  Future<void> _menu() async {
    final choice = await showPreviewPanel<PreviewMarketSort>(
      context,
      previewLabel(context, 'ترتيب قائمة المراقبة', 'Watchlist order'),
      Builder(
        builder: (panel) => Column(
          children: [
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
                onTap: () => Navigator.pop(panel, item.$1),
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null) _order(choice);
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: Text(
                  l('قائمة المراقبة', 'Watchlist'),
                  style: TextStyle(
                    fontSize: 22,
                    color: p.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            PreviewAction(
              key: const Key('preview34-market-sort'),
              label: l('الفرز', 'Sort'),
              icon: Icons.more_horiz,
              onPressed: _menu,
            ),
            PreviewAction(
              label: l('تحديث الأسعار', 'Refresh quotes'),
              icon: Icons.refresh,
              onPressed: widget.refreshing ? null : widget.onRefresh,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: PreviewSearch(
            label: l('ابحث عن رمز', 'Search symbols'),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: PreviewMarketFilters(
                selected: _category,
                onSelect: (v) => setState(() => _category = v),
              ),
            ),
            PreviewAction(
              label: l('المفضلة', 'Favorites'),
              icon: _only ? Icons.star : Icons.star_border,
              selected: _only,
              onPressed: () => setState(() => _only = !_only),
            ),
          ],
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.line)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 40),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _header(
                    l('الرمز', 'Symbol'),
                    PreviewMarketSort.symbol,
                  ),
                ),
              ),
              SizedBox(
                width: 90,
                child: _header(l('آخر سعر', 'Last'), PreviewMarketSort.price),
              ),
              SizedBox(
                width: 72,
                child: _header(
                  l('24س %', '24h %'),
                  PreviewMarketSort.change,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: AnimatedBuilder(
            animation: widget.watch,
            builder: (context, _) {
              final visible = previewMarketSnapshot(
                widget.watch
                    .visible(favoritesOnly: _only, category: _category)
                    .where((s) => previewMatches(s, _query)),
                widget.quotes,
                DateTime.now().millisecondsSinceEpoch,
                sort: _sort,
                descending: _descending,
              );
              if (visible.isEmpty)
                return Center(child: Text(l('لا توجد رموز', 'No symbols')));
              return ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final row = visible[index];
                  final symbol = row.symbol, stat = row.stat;
                  final change = stat?.changePercent;
                  final favorite = widget.watch.isFavorite(symbol.code);
                  final changeText = change == null
                      ? '—'
                      : '${change > 0 ? '+' : ''}${change.toStringAsFixed(2)}%';
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.line)),
                    ),
                    child: Row(
                      children: [
                        PreviewAction(
                          size: 40,
                          label: favorite
                              ? l('إزالة من المفضلة', 'Remove favorite')
                              : l('إضافة إلى المفضلة', 'Add favorite'),
                          icon: favorite ? Icons.star : Icons.star_border,
                          selected: favorite,
                          onPressed: () =>
                              widget.watch.toggleFavorite(symbol.code),
                        ),
                        Expanded(
                          child: Semantics(
                            label:
                                '${previewInstrumentTitle(context, symbol)} · ${previewVenue(symbol)}',
                            button: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onSelected(symbol),
                              child: SizedBox(
                                height: 48,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            symbol.code,
                                            key: ValueKey(
                                              'market-${symbol.code}',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textDirection: TextDirection.ltr,
                                            style: TextStyle(
                                              color: p.ink,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            previewVenue(symbol),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: p.muted,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    _metric(
                                      stat?.last.toStringAsFixed(2) ?? '—',
                                      90,
                                      p.ink,
                                    ),
                                    _metric(
                                      changeText,
                                      72,
                                      change == null || change == 0
                                          ? p.muted
                                          : change > 0
                                              ? (Theme.of(context).brightness ==
                                                      Brightness.dark
                                                  ? const Color(0xff57d1a9)
                                                  : const Color(0xff00775f))
                                              : (Theme.of(context).brightness ==
                                                      Brightness.dark
                                                  ? const Color(0xffff8e95)
                                                  : const Color(0xffb72336)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _header(String label, PreviewMarketSort id) {
    final active = id == _sort;
    final direction = _descending
        ? previewLabel(context, 'تنازلي', 'Descending')
        : previewLabel(context, 'تصاعدي', 'Ascending');
    return PreviewAction(
      key: ValueKey('preview34-market-column-${id.name}'),
      selected: active,
      label: active ? '$label · $direction' : label,
      visibleLabel: label,
      horizontalPadding: 5,
      icon: active
          ? (_descending ? Icons.arrow_downward : Icons.arrow_upward)
          : null,
      showLabel: true,
      onPressed: () => _order(id),
    );
  }

  Widget _metric(String value, double width, Color ink) => SizedBox(
        width: width,
        child: Center(
          child: Text(
            value,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontSize: 12),
          ),
        ),
      );
}

class _Preferences extends StatelessWidget {
  const _Preferences({
    required this.dark,
    required this.onDark,
    required this.locale,
    required this.onLocale,
  });
  final bool dark;
  final ValueChanged<bool> onDark;
  final Locale locale;
  final ValueChanged<Locale> onLocale;
  Future<void> _selectTheme(BuildContext context) async {
    final selection = await showPreviewPanel<bool>(
      context,
      previewLabel(context, 'المظهر', 'Appearance'),
      Builder(
        builder: (panel) => Column(
          children: [
            for (final choice in [false, true])
              PreviewRow(
                key: ValueKey('preview34-theme-$choice'),
                title: choice
                    ? previewLabel(panel, 'داكن', 'Dark')
                    : previewLabel(panel, 'فاتح', 'Light'),
                trailing: dark == choice
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 16),
                        child: Text(
                          previewLabel(panel, 'الحالي', 'Current'),
                          style: TextStyle(
                            color: PreviewPalette.of(panel).accent,
                            fontSize: 11,
                          ),
                        ),
                      )
                    : null,
                onTap: () => Navigator.pop(panel, choice),
              ),
          ],
        ),
      ),
    );
    if (context.mounted && selection != null && selection != dark)
      onDark(selection);
  }

  Future<void> _selectLanguage(BuildContext context) async {
    final selection = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'لغة العرض', 'Display language'),
      Builder(
        builder: (panel) => Column(
          children: [
            for (final option in [('ar', 'العربية'), ('en', 'English')])
              PreviewRow(
                key: ValueKey('preview34-lang-${option.$1}'),
                title: option.$2,
                trailing: option.$1 == locale.languageCode
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(end: 16),
                        child: Text(
                          previewLabel(panel, 'الحالية', 'Current'),
                          style: TextStyle(
                            color: PreviewPalette.of(panel).accent,
                            fontSize: 11,
                          ),
                        ),
                      )
                    : null,
                onTap: () => Navigator.pop(panel, option.$1),
              ),
          ],
        ),
      ),
    );
    if (context.mounted &&
        selection != null &&
        selection != locale.languageCode) onLocale(Locale(selection));
  }

  @override
  Widget build(BuildContext context) {
    final l = (String ar, String en) => previewLabel(context, ar, en);
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            l('الإعدادات', 'Settings'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 22),
          ),
        ),
        PreviewRow(
          key: const ValueKey('preview34-theme-choice'),
          title: l('المظهر', 'Appearance'),
          subtitle: dark ? l('داكن', 'Dark') : l('فاتح', 'Light'),
          onTap: () => unawaited(_selectTheme(context)),
          trailing: PreviewAction(
            label: l('تغيير المظهر', 'Change appearance'),
            icon: dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            onPressed: () => unawaited(_selectTheme(context)),
          ),
        ),
        PreviewRow(
          key: const ValueKey('preview34-language-choice'),
          title: l('لغة العرض', 'Display language'),
          subtitle: locale.languageCode == 'ar' ? 'العربية' : 'English',
          onTap: () => unawaited(_selectLanguage(context)),
        ),
        PreviewRow(
          key: const ValueKey('preview34-account'),
          title: l('الحساب ومصادر السوق', 'Account & market sources'),
          subtitle: l('محلي · المحاكاة فقط', 'Local · Simulation only'),
          onTap: () => unawaited(_account(context)),
          trailing: PreviewAction(
            label: l('فتح الحساب', 'Open account'),
            icon: Icons.chevron_right,
            onPressed: () => unawaited(_account(context)),
          ),
        ),
        PreviewRow(
          title: 'TradeLab',
          subtitle: l(
            'معاينة معزولة · المحاكاة فقط',
            'Isolated preview · Simulation only',
          ),
        ),
      ],
    );
  }
}

Future<void> _account(BuildContext context) => Navigator.of(
      context,
    ).push<void>(
        MaterialPageRoute(builder: (context) => const _PreviewAccount()));

class _PreviewAccount extends StatelessWidget {
  const _PreviewAccount();

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.line)),
              ),
              child: Row(
                children: [
                  PreviewAction(
                    label: l('رجوع', 'Back'),
                    icon: Icons.arrow_back,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      l('الحساب ومصادر السوق', 'Account & market sources'),
                      style: TextStyle(
                        color: p.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  PreviewRow(
                    title: l('جلسة محلية', 'Local session'),
                    subtitle: l(
                      'محاكاة فقط. لا تُرسل أي أوامر تداول.',
                      'Simulation only. No broker orders are submitted.',
                    ),
                  ),
                  PreviewRow(
                    title: 'Binance',
                    subtitle: l(
                      'أسعار وشموع العملات الرقمية، دون تسجيل دخول.',
                      'Public digital-asset quotes and candles. No sign-in.',
                    ),
                  ),
                  PreviewRow(
                    title: 'cTrader',
                    subtitle: l(
                      'غير متصل. تفعيل القراءة فقط يتطلب موافقة منفصلة.',
                      'Disconnected. Read-only access requires separate approval.',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
