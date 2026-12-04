import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'data/market_controller.dart';
import 'data/theme_preference_store.dart';
import 'paper/paper_journal_controller.dart';
import 'paper/paper_journal_store.dart';

import 'screens/account_screen.dart';
import 'screens/chart_screen.dart';
import 'screens/markets_screen.dart';
import 'screens/results_screen.dart';
import 'screens/reference_lab_screen.dart';

import 'theme/tradelab_theme.dart';

const referenceLabEnabled = bool.fromEnvironment('TRADELAB_REFERENCE_LAB');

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
  const TradeLabApp({this.controller, this.journal, this.themeStore, super.key});

  final MarketController? controller;
  final PaperJournalController? journal;
  /// Override for isolated tests; production uses app-private storage.
  final ThemePreferenceStore? themeStore;

  @override
  State<TradeLabApp> createState() => _TradeLabAppState();
}

class _TradeLabAppState extends State<TradeLabApp> {
  ThemeMode _themeMode = ThemeMode.light;
  late final ThemePreferenceStore _themeStore =
      widget.themeStore ?? SecureThemePreferenceStore();
  int _themeSelectionRevision = 0;
  Future<void> _pendingThemeWrite = Future<void>.value();

  @override
  void initState() {
    super.initState();
    unawaited(_restoreDarkMode());
  }

  Future<void> _restoreDarkMode() async {
    final revision = _themeSelectionRevision;
    try {
      final saved = await _themeStore.loadDarkMode();
      // A slow read must not override a new switch choice made on the phone.
      if (!mounted || revision != _themeSelectionRevision || saved == null) {
        return;
      }
      setState(() => _themeMode =
          saved ? ThemeMode.dark : ThemeMode.light);
    } catch (_) {
      // Storage failures leave the safe default; the user can still switch
      // appearance for this session without blocking the main chart.
    }
  }

  void _changeDarkMode(bool enabled) {
    _themeSelectionRevision++;
    setState(() => _themeMode =
        enabled ? ThemeMode.dark : ThemeMode.light);
    // Keep the final selection authoritative even after rapid toggle taps,
    // regardless of how long a platform-channel write takes to finish.
    _pendingThemeWrite = _pendingThemeWrite.then((_) =>
        _themeStore.saveDarkMode(enabled)).catchError(
        (Object _, StackTrace __) {});
  }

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
          onDarkModeChanged: _changeDarkMode,
        ),
      );
}

class TradeLabShell extends StatefulWidget {
  const TradeLabShell({
    this.controller,
    this.journal,
    required this.darkMode,
    required this.onDarkModeChanged,
    super.key,
  });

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
  bool _chartFocusMode = false;
  String _requestedChartSymbol = 'XAUUSD';
  late final MarketController _market = widget.controller ?? MarketController();
  late final PaperJournalController _journal = widget.journal ??
      PaperJournalController(store: SqlitePaperJournalStore());

  @override
  void initState() {
    super.initState();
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
    if (widget.controller == null) _market.dispose();
    if (widget.journal == null) _journal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final destinations = const [
      NavigationDestination(
        icon: Icon(Icons.bookmark_border),
        selectedIcon: Icon(Icons.bookmark, color: Colors.white),
        label: 'قائمة المراقبة',
      ),
      NavigationDestination(
        icon: Icon(Icons.show_chart_outlined),
        selectedIcon: Icon(Icons.show_chart, color: Colors.white),
        label: 'رسوم بيانية',
      ),
      NavigationDestination(
        icon: Icon(Icons.bar_chart_outlined),
        selectedIcon: Icon(Icons.bar_chart, color: Colors.white),
        label: 'النتائج',
      ),
      NavigationDestination(
        icon: Icon(Icons.account_balance_outlined),
        selectedIcon: Icon(Icons.account_balance, color: Colors.white),
        label: 'الحساب',
      ),
      if (referenceLabEnabled) NavigationDestination(
        icon: Icon(Icons.science_outlined),
        selectedIcon: Icon(Icons.science, color: Colors.white),
        label: 'مختبر',
      ),
    ];

    return PopScope(
      canPop: !_chartFocusMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _chartFocusMode) {
          setState(() => _chartFocusMode = false);
        }
      },
      child: Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Each redesigned dashboard owns its verified source indicator.
            // The duplicated global blue ribbon hid useful chart/list space.
            Expanded(
              child: IndexedStack(
                index: _selectedIndex,
                children: [
                  MarketsScreen(controller: _market,
                    onSymbolSelected: (symbol) => setState(() {
                      _requestedChartSymbol = symbol.code;
                      _chartFocusMode = false;
                      _selectedIndex = 1;
                    })),
                  ChartScreen(controller: _market, journal: _journal,
                    requestedSymbolCode: _requestedChartSymbol,
                    active: _selectedIndex == 1,
                    focusMode: _chartFocusMode,
                    onToggleFocusMode: () => setState(
                      () => _chartFocusMode = !_chartFocusMode),
                    onOpenAccount: () => setState(() {
                      _chartFocusMode = false;
                      _selectedIndex = 3;
                    })),
                  ResultsScreen(controller: _market, journal: _journal,
                    active: _selectedIndex == 2),
                  AccountScreen(
                    controller: _market,
                    darkMode: widget.darkMode,
                    onDarkModeChanged: widget.onDarkModeChanged,
                  ),
                  if (referenceLabEnabled) const ReferenceLabScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _chartFocusMode && _selectedIndex == 1
        ? null : NavigationBar(
        height: 70,
        selectedIndex: _selectedIndex,
        destinations: destinations,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
          if (index == 0) _market.refreshQuotes();
        },
      ),
    ));
  }
}

class MarketSourceNotice extends StatelessWidget {
  const MarketSourceNotice({required this.controller, super.key});

  final MarketController controller;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'حالة ربط مصادر بيانات السوق',
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          color: TradeColors.blue.withValues(alpha: .08),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.link_outlined,
                  size: 15, color: TradeColors.blue),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  controller.ctraderConnected
                    ? 'cTrader مرتبط للقراءة فقط · بيانات الرموز الأخرى حسب مصدرها'
                    : controller.binanceConnected
                      ? 'Binance متصل · cTrader يتطلب ربط حسابك'
                      : 'cTrader غير مرتبط · لا تُعرض شموع الذهب والفوركس قبل تسجيل الدخول',
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: TradeColors.blue,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ],
          ),
        ),
      );
}
