import 'dart:async';

import 'package:flutter/material.dart';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart';
import 'preview34_chart_screen.dart';
import 'preview34_ui.dart';

class Preview34Shell extends StatefulWidget {
  const Preview34Shell({
    super.key,
    required this.dark,
    required this.onDark,
    required this.locale,
    required this.onLocale,
    this.marketLoader,
    this.quoteLoader,
  });
  final bool dark;
  final ValueChanged<bool> onDark;
  final Locale locale;
  final ValueChanged<Locale> onLocale;
  final PreviewMarketLoader? marketLoader;
  final Future<MarketQuote> Function(String)? quoteLoader;
  @override
  State<Preview34Shell> createState() => _Preview34ShellState();
}

class _Preview34ShellState extends State<Preview34Shell> {
  final _watch = WatchlistController();
  final _symbol = ValueNotifier<TradeSymbol?>(null);
  int _tab = 1;
  bool _immersive = false;
  final _market = MarketApi();
  final _quotes = <String, MarketQuote>{};
  Timer? _quoteExpiry;
  bool _quoting = false;

  Future<void> _refresh() async {
    if (_quoting) return;
    _quoteExpiry?.cancel();
    setState(() {
      _quoting = true;
      _quotes.clear();
    });
    await Future.wait(
      tradeSymbols.where((s) => s.source == TradeSource.binance).map((
        symbol,
      ) async {
        try {
          final quote =
              await (widget.quoteLoader ?? _market.binanceQuote)(symbol.code)
                  .timeout(const Duration(seconds: 8));
          quote.assertFresh(nowMs: DateTime.now().millisecondsSinceEpoch);
          if (mounted) setState(() => _quotes[symbol.code] = quote);
        } on Object {
          // A failed symbol never suppresses a healthy independent quote.
        }
      }),
    );
    if (!mounted) return;
    setState(() => _quoting = false);
    // The batch has an eight-second deadline, so no quote stays visible
    // more than eighteen seconds after receipt.
    _quoteExpiry = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(_quotes.clear);
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(_watch.load());
  }

  @override
  void dispose() {
    _quoteExpiry?.cancel();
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
            Preview34ChartScreen(
              active: _tab == 1,
              symbols: _symbol,
              loadMarket: widget.marketLoader,
              onAccount: () => unawaited(_account(context)),
              onImmersive: (expanded) {
                if (mounted && expanded != _immersive)
                  setState(() => _immersive = expanded);
              },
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
  final Map<String, MarketQuote> quotes;
  final bool refreshing;
  final VoidCallback onRefresh;
  final ValueChanged<TradeSymbol> onSelected;
  @override
  State<Preview34Markets> createState() => _Preview34MarketsState();
}

class _Preview34MarketsState extends State<Preview34Markets> {
  bool _only = false;
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final l = (String ar, String en) => previewLabel(context, ar, en);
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
              label: l('تحديث الأسعار', 'Refresh quotes'),
              icon: Icons.refresh,
              onPressed: widget.refreshing ? null : widget.onRefresh,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 5),
          child: PreviewSearch(
            label: l('ابحث عن رمز', 'Search symbols'),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              PreviewAction(
                label: l('الكل', 'All'),
                showLabel: true,
                selected: !_only,
                onPressed: () => setState(() => _only = false),
              ),
              PreviewAction(
                label: l('المفضلة', 'Favorites'),
                showLabel: true,
                selected: _only,
                onPressed: () => setState(() => _only = true),
              ),
            ],
          ),
        ),
        Expanded(
          child: AnimatedBuilder(
            animation: widget.watch,
            builder: (context, _) {
              final visible = widget.watch.visible(
                query: _query,
                favoritesOnly: _only,
              );
              if (visible.isEmpty)
                return Center(child: Text(l('لا توجد رموز', 'No symbols')));
              return ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final symbol = visible[index];
                  // Never show unverified cached prices: this contract checks source
                  // and freshness; the previous compact watchlist used raw maps.
                  final quote = widget.quotes[symbol.code];
                  final price = quote?.bid;
                  final active = widget.watch.isFavorite(symbol.code);
                  return PreviewRow(
                    key: ValueKey('market-${symbol.code}'),
                    title: symbol.code,
                    subtitle:
                        '${symbol.source == TradeSource.binance ? 'Binance' : 'cTrader'} · ${price == null ? l('لا سعر حديث', 'No fresh quote') : 'Bid ${price.toStringAsFixed(2)}'}',
                    onTap: () => widget.onSelected(symbol),
                    trailing: PreviewAction(
                      label: active
                          ? l('إزالة من المفضلة', 'Remove favorite')
                          : l('إضافة إلى المفضلة', 'Add favorite'),
                      icon: active ? Icons.star : Icons.star_border,
                      selected: active,
                      onPressed: () => widget.watch.toggleFavorite(symbol.code),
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
          title: l('المظهر', 'Appearance'),
          subtitle: dark ? l('داكن', 'Dark') : l('فاتح', 'Light'),
          onTap: () => onDark(!dark),
          trailing: PreviewAction(
            label: l('تبديل المظهر', 'Toggle appearance'),
            icon: dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            onPressed: () => onDark(!dark),
          ),
        ),
        PreviewRow(
          title: l('اللغة', 'Language'),
          subtitle: locale.languageCode == 'ar' ? 'العربية' : 'English',
          onTap: () =>
              onLocale(Locale(locale.languageCode == 'ar' ? 'en' : 'ar')),
        ),
        PreviewRow(
          key: const ValueKey('preview34-account'),
          title: l('الحساب ومصادر السوق', 'Account & market sources'),
          subtitle: l('محلي · المحاكاة فقط', 'Local · Simulation only'),
          onTap: () => unawaited(_account(context)),
          trailing: PreviewAction(
              label: l('فتح الحساب', 'Open account'),
              icon: Icons.chevron_right,
              onPressed: () => unawaited(_account(context))),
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

Future<void> _account(BuildContext context) => Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (context) => const _PreviewAccount()),
    );

class _PreviewAccount extends StatelessWidget {
  const _PreviewAccount();

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Scaffold(
        backgroundColor: p.surface,
        body: SafeArea(
            child: Column(children: [
          DecoratedBox(
              decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.line))),
              child: Row(children: [
                PreviewAction(
                    label: l('رجوع', 'Back'),
                    icon: Icons.arrow_back,
                    onPressed: () => Navigator.of(context).pop()),
                Expanded(
                    child: Text(
                        l('الحساب ومصادر السوق', 'Account & market sources'),
                        style: TextStyle(
                            color: p.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 18))),
              ])),
          Expanded(
              child: ListView(children: [
            PreviewRow(
                title: l('جلسة محلية', 'Local session'),
                subtitle: l('محاكاة فقط. لا تُرسل أي أوامر تداول.',
                    'Simulation only. No broker orders are submitted.')),
            PreviewRow(
                title: 'Binance',
                subtitle: l('أسعار وشموع العملات الرقمية، دون تسجيل دخول.',
                    'Public digital-asset quotes and candles. No sign-in.')),
            PreviewRow(
                title: 'cTrader',
                subtitle: l('غير متصل. تفعيل القراءة فقط يتطلب موافقة منفصلة.',
                    'Disconnected. Read-only access requires separate approval.')),
          ])),
        ])));
  }
}
