import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../data/market_controller.dart';
import '../main.dart' show TradeLabShell;
import '../theme/tradelab_theme.dart';
import 'preview34_chart_screen.dart';

/// Deliberately separate entrypoint. The default and the delivered Build 1340
/// are not switched to it, and no package builder is triggered.
void main() => runApp(const EngineeringPreview34());

class EngineeringPreview34 extends StatefulWidget {
  const EngineeringPreview34({super.key});

  @override
  State<EngineeringPreview34> createState() => _EngineeringPreview34State();
}

class _PlanningReadOnlyMarket extends MarketController {
  @override
  Future<void> connectCTrader() async {
    error = 'ربط cTrader في المعاينة ينتظر اعتماد رابط مستقل للقراءة فقط.';
    notifyListeners();
  }
}

class _EngineeringPreview34State extends State<EngineeringPreview34> {
  final _market = _PlanningReadOnlyMarket();
  bool _dark = false;

  @override
  void dispose() {
    _market.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TradeLab Engineering Preview 34',
    debugShowCheckedModeBanner: false,
    theme: TradeTheme.light(),
    darkTheme: TradeTheme.dark(),
    themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: TradeLabShell(
      controller: _market,
      darkMode: _dark,
      onDarkModeChanged: (enabled) => setState(() => _dark = enabled),
      chartSlot: (context, active, symbols, openAccount, immersive) =>
          Preview34ChartScreen(
            active: active,
            symbols: symbols,
            onAccount: openAccount,
            onImmersive: immersive,
          ),
    ),
  );
}
