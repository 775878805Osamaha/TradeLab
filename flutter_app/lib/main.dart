import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dart:async';

import 'data/market_controller.dart';
import 'data/tradelab_data.dart';
import 'data/watchlist_controller.dart';
import 'paper/paper_journal_controller.dart';
import 'paper/paper_journal_store.dart';

import 'screens/account_screen.dart';
import 'screens/chart_screen.dart';
import 'screens/markets_screen.dart';
import 'screens/results_screen.dart';
import 'theme/tradelab_theme.dart';

void main() {
  // Release builds otherwise replace a failed widget with an opaque grey area.
  // Keep a visible recovery message without exposing broker or account data.
  ErrorWidget.builder = (FlutterErrorDetails details) {
    // Flutter has already reported the build error. Re-reporting here can
    // duplicate diagnostics and obscure the original exception.
    return const Material(
      color: Color(0xFFF7F8FB),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 36, color: Color(0xFFB42318)),
              SizedBox(height: 12),
              Text('تعذر عرض هذا القسم',
                textAlign: TextAlign.center,
                textDirection: TextDirection.rtl,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              SizedBox(height: 8),
              Text('حدث خطأ في واجهة التطبيق. جرّب فتح قسم آخر ثم العودة.',
                textAlign: TextAlign.center,
                textDirection: TextDirection.rtl),
            ],
          ),
        ),
      ),
    );
  };
  runApp(const TradeLabApp());
}

class TradeLabApp extends StatefulWidget {
  const TradeLabApp({this.controller, this.journal, super.key});

  final MarketController? controller;
  final PaperJournalController? journal;

  @override
  State<TradeLabApp> createState() => _TradeLabAppState();
}

class _TradeLabAppState extends State<TradeLabApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TradeLab',
        debugShowCheckedModeBanner: false,
        theme: TradeTheme.light(),
        darkTheme: TradeTheme.dark(),
        themeMode: _themeMode,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: TradeLabShell(
          controller: widget.controller,
          journal: widget.journal,
          darkMode: _themeMode == ThemeMode.dark,
          onDarkModeChanged: (enabled) => setState(() {
            _themeMode = enabled ? ThemeMode.dark : ThemeMode.light;
          }),
        ),
      );
}

/// Optional in-shell chart substitution; the production entrypoint supplies none.
typedef TradeLabChartSlot = Widget Function(
  BuildContext context,
  bool active,
  ValueNotifier<TradeSymbol?> symbolRequest,
  VoidCallback openAccount,
  ValueChanged<bool> setImmersive,
);

class TradeLabShell extends StatefulWidget {
  const TradeLabShell({
    this.controller,
    this.journal,
    required this.darkMode,
    required this.onDarkModeChanged,
    this.chartSlot,
    super.key,
  });

  final TradeLabChartSlot? chartSlot;
  final bool darkMode;
  final MarketController? controller;
  final PaperJournalController? journal;
  final ValueChanged<bool> onDarkModeChanged;

  @override
  State<TradeLabShell> createState() => _TradeLabShellState();
}

class _TradeLabShellState extends State<TradeLabShell> {
  // Preserve the four implemented TradeLab destinations. Do not invent
  // TradingView community/discovery screens to fill a five-tab reference.
  // Chart opens in ANALYSIS mode, never an implicit Replay session.
  int _selectedIndex = 1;
  bool _immersiveChart = false;
  final _watchlist = WatchlistController();
  final _symbolRequest = ValueNotifier<TradeSymbol?>(null);
  late final MarketController _market = widget.controller ?? MarketController();
  late final PaperJournalController _journal = widget.journal ??
      PaperJournalController(store: SqlitePaperJournalStore());

  @override
  void initState() {
    super.initState();
    unawaited(_watchlist.load());
    _market.addListener(_onAccountChanged);
    _journal.useAccount(_market.accountId);
    if (widget.controller == null) _market.initialize();
  }

  void _onAccountChanged() {
    if (_market.accountId != null || _journal.accountKey != 'local:guest') {
      _journal.useAccount(_market.accountId);
    }
  }

  @override
  void dispose() {
    _market.removeListener(_onAccountChanged);
    _watchlist.dispose();
    _symbolRequest.dispose();
    if (widget.controller == null) _market.dispose();
    if (widget.journal == null) _journal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final destinations = const [
      NavigationDestination(
        icon: Icon(Icons.bookmark_border),
        selectedIcon: Icon(Icons.bookmark, color: TradeColors.blue),
        label: 'قائمة المراقبة',
      ),
      NavigationDestination(
        icon: Icon(Icons.show_chart_outlined),
        selectedIcon: Icon(Icons.show_chart, color: TradeColors.blue),
        label: 'رسوم بيانية',
      ),
      NavigationDestination(
        icon: Icon(Icons.bar_chart_outlined),
        selectedIcon: Icon(Icons.bar_chart, color: TradeColors.blue),
        label: 'النتائج',
      ),
      NavigationDestination(
        icon: Icon(Icons.account_balance_outlined),
        selectedIcon: Icon(Icons.account_balance, color: TradeColors.blue),
        label: 'الحساب',
      ),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (_selectedIndex != 1)
              AnimatedBuilder(animation: _market,
                builder: (context, _) => MarketSourceNotice(controller: _market)),
            Expanded(
              child: IndexedStack(
                index: _selectedIndex,
                children: [
                  MarketsScreen(controller: _market, watchlist: _watchlist,
                    onOpenSymbol: (symbol) {
                      _symbolRequest.value = symbol;
                      _symbolRequest.value = null;
                      setState(() => _selectedIndex = 1);
                    }),
                  if (widget.chartSlot case final chart?)
                    chart(context, _selectedIndex == 1, _symbolRequest, () {
                      setState(() { _selectedIndex = 3; _immersiveChart = false; });
                    }, (enabled) {
                      if (_immersiveChart != enabled) setState(() => _immersiveChart = enabled);
                    })
                  else
                    ChartScreen(controller: _market, journal: _journal, active: _selectedIndex == 1,
                      watchlist: _watchlist, symbolRequest: _symbolRequest,
                      onOpenAccount: () => setState(() => _selectedIndex = 3)),
                  ResultsScreen(controller: _market, journal: _journal),
                  AccountScreen(
                    controller: _market,
                    darkMode: widget.darkMode,
                    onDarkModeChanged: widget.onDarkModeChanged,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _selectedIndex == 1 && _immersiveChart ? null : DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outline))),
        child: NavigationBar(
        selectedIndex: _selectedIndex,
        destinations: destinations,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
          if (index == 0) _market.refreshQuotes();
        },
      )),
    );
  }
}

class MarketSourceNotice extends StatelessWidget {
  const MarketSourceNotice({required this.controller, super.key});

  final MarketController controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget status(String label, bool connected) => Expanded(
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.circle, size: 7, color: connected ? TradeColors.positive : colors.onSurfaceVariant),
        const SizedBox(width: 6),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant, fontWeight: FontWeight.w600))),
      ]),
    );
    return Semantics(label: 'حالة ربط مصادر بيانات السوق',
      child: Container(
        key: const Key('market-source-strip'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.outlineVariant))),
        child: Row(children: [
          status(controller.ctraderConnected ? 'cTrader · قراءة فقط' : 'cTrader · غير مرتبط',
            controller.ctraderConnected),
          Container(width: 1, height: 12, color: colors.outlineVariant),
          status(controller.binanceConnected ? 'Binance · متصل' : 'Binance · لا أسعار بعد',
            controller.binanceConnected),
        ]),
      ),
    );
  }
}
