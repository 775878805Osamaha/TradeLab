// Host Flutter engine render; never part of an Android or production build.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

class _Host extends WidgetsFlutterBinding {
  @override
  ViewConfiguration createViewConfigurationFor(RenderView view) =>
      const ViewConfiguration(
        logicalConstraints: BoxConstraints.tightFor(width: 393, height: 780),
        physicalConstraints: BoxConstraints.tightFor(width: 786, height: 1560),
        devicePixelRatio: 2,
      );
}

Future<void> _font(String name, String file) async {
  final loader = FontLoader(name);
  loader.addFont(
      Future.value(ByteData.sublistView(await File(file).readAsBytes())));
  await loader.load();
}

Future<void> main() async {
  final host = _Host();
  await _font('MaterialIcons', 'icons.otf');
  await _font('WitnessLatin', 'latin.ttf');
  await _font('WitnessArabic', 'arabic.ttf');
  final boundary = GlobalKey();
  final nav = GlobalKey<NavigatorState>();
  final locale = ValueNotifier<Locale>(const Locale('en'));
  final dark = ValueNotifier(false);
  final rows =
      File('tradingview-data-window-displayed.csv').readAsLinesSync().skip(1);
  final bars = rows.map((line) {
    final cells = line.split(',');
    final t =
        DateTime.parse('2026-12-10T${cells[0]}:00Z').millisecondsSinceEpoch;
    final n = cells.skip(1).map(double.parse).toList();
    return PineChartCandle(
        TradeCandle(n[0], n[1], n[2], n[3], sourceVolume: n[4]), t, t + 300000);
  }).toList(growable: false);
  if (bars.length != 61)
    throw StateError('Expected 61 original displayed rows');

  runApp(ListenableBuilder(
      listenable: Listenable.merge([locale, dark]),
      builder: (context, _) => RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            navigatorKey: nav,
            builder: (context, child) => Banner(
              message: 'HOST TEST / SAMPLE',
              location: BannerLocation.topEnd,
              child: child,
            ),
            debugShowCheckedModeBanner: false,
            themeAnimationDuration: Duration.zero,
            locale: locale.value,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(Brightness.light,
                fontFamily: 'WitnessLatin',
                fontFamilyFallback: const ['WitnessArabic']),
            darkTheme: preview34Theme(Brightness.dark,
                fontFamily: 'WitnessLatin',
                fontFamilyFallback: const ['WitnessArabic']),
            themeMode: dark.value ? ThemeMode.dark : ThemeMode.light,
            home: Preview34Shell(
              dark: dark.value,
              onDark: (value) => dark.value = value,
              locale: locale.value,
              onLocale: (next) => locale.value = next,
              marketLoader: (symbol, interval) async => PreviewFixture(
                  'TradingView Data Window · historical evidence only',
                  'BINANCE:${symbol.code}',
                  '5',
                  bars,
                  const [],
                  null),
              statsLoader: (symbol) async {
                final now = DateTime.now().millisecondsSinceEpoch;
                // Synthetic numbers are marked in every witnessed screen.
                return PreviewMarketStat.decode(
                    symbol,
                    {
                      'symbol': symbol,
                      'lastPrice': symbol == 'BTCUSDT' ? '47397.44' : '3251.11',
                      'priceChangePercent':
                          symbol == 'BTCUSDT' ? '1.25' : '-0.90',
                      'closeTime': now,
                    },
                    now);
              },
            ),
          ))));
  await host.endOfFrame;

  Future<void> settled() async {
    await Future<void>.delayed(const Duration(milliseconds: 480));
    host.scheduleFrame();
    await host.endOfFrame;
  }

  Future<void> picture(String title) async {
    await settled();
    final surface =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final screen = await surface.toImage(pixelRatio: 2);
    try {
      final bytes = (await screen.toByteData(format: ui.ImageByteFormat.png))!;
      await File('$title.png').writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      screen.dispose();
    }
  }

  RenderBox find(bool Function(Widget) where) {
    RenderBox? box;
    void visit(Element node) {
      if (box == null && where(node.widget)) {
        box = node.findRenderObject() as RenderBox?;
      }
      if (box == null) node.visitChildren(visit);
    }

    visit(host.rootElement!);
    return box ?? (throw StateError('Missing mounted control'));
  }

  var pointer = 20;
  Future<void> tap(Key key) async {
    final box = find((w) => w.key == key);
    final pos = box.localToGlobal(box.size.center(Offset.zero));
    host.handlePointerEvent(PointerDownEvent(position: pos, pointer: pointer));
    host.handlePointerEvent(PointerUpEvent(position: pos, pointer: pointer++));
    await settled();
  }

  Future<void> selectType(bool line) async {
    await tap(const Key('preview34-chart-more'));
    await tap(const Key('preview34-chart-type-row'));
    await tap(Key(line ? 'preview34-type-line' : 'preview34-type-candles'));
  }

  await picture('TradeLab-chart-light');
  await selectType(true);
  await picture('TradeLab-close-line-light');
  await selectType(false);
  await tap(const Key('preview34-symbol'));
  await picture('TradeLab-symbol-search-light');
  nav.currentState!.pop();
  await settled();
  await tap(const Key('preview34-interval'));
  await picture('TradeLab-timeframe-light');
  nav.currentState!.pop();
  await settled();
  await tap(const ValueKey('preview34-tab-0'));
  await picture('TradeLab-watchlist-light');
  await tap(const ValueKey('preview34-tab-2'));
  await picture('TradeLab-settings-light');
  await tap(const Key('preview34-theme-choice'));
  await picture('TradeLab-appearance-panel-light');
  await tap(const Key('preview34-theme-false'));
  await tap(const Key('preview34-language-choice'));
  await picture('TradeLab-language-panel-en');
  await tap(const Key('preview34-lang-en'));
  await tap(const ValueKey('preview34-account'));
  await picture('TradeLab-account-light');
  nav.currentState!.pop();
  await settled();
  await tap(const Key('preview34-theme-choice'));
  await tap(const Key('preview34-theme-true'));
  await tap(const Key('preview34-language-choice'));
  await tap(const Key('preview34-lang-ar'));
  await picture('TradeLab-settings-dark-rtl');
  await tap(const Key('preview34-theme-choice'));
  await picture('TradeLab-appearance-panel-dark-rtl');
  await tap(const Key('preview34-theme-true'));
  await tap(const Key('preview34-language-choice'));
  await picture('TradeLab-language-panel-ar');
  await tap(const Key('preview34-lang-ar'));
  await tap(const ValueKey('preview34-account'));
  await picture('TradeLab-account-dark-rtl');
  nav.currentState!.pop();
  await settled();
  await tap(const ValueKey('preview34-tab-1'));
  await picture('TradeLab-chart-dark-rtl');
  await selectType(true);
  await picture('TradeLab-close-line-dark-rtl');
  await selectType(false);
  await tap(const Key('preview34-symbol'));
  await picture('TradeLab-symbol-search-dark-rtl');
  nav.currentState!.pop();
  await settled();
  await tap(const Key('preview34-interval'));
  await picture('TradeLab-timeframe-dark-rtl');
  nav.currentState!.pop();
  await settled();
  await tap(const ValueKey('preview34-tab-0'));
  await picture('TradeLab-watchlist-dark-rtl');
  await tap(const ValueKey('preview34-tab-1'));
  await tap(const Key('preview34-fullscreen'));
  await picture('TradeLab-fullscreen-dark-rtl');
  stdout.writeln(
      'PASS: nineteen images from mounted preview shell, original historical chart rows and clearly labeled synthetic watchlist samples; no Android assertion.');
  exit(0);
}
