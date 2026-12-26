// Host Flutter engine render; never part of an Android or production build.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_full_replay_ipc.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_editor.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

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
    Future.value(ByteData.sublistView(await File(file).readAsBytes())),
  );
  await loader.load();
}

Future<void> main() async {
  final host = _Host();
  await _font('MaterialIcons', 'icons.otf');
  await _font('WitnessLatin', 'latin.ttf');
  await _font('WitnessArabic', 'arabic.ttf');
  if (File('mono.ttf').existsSync()) await _font('monospace', 'mono.ttf');
  final boundary = GlobalKey();
  final nav = GlobalKey<NavigatorState>();
  final locale = ValueNotifier<Locale>(const Locale('en'));
  final dark = ValueNotifier(false);
  final rows = File('tradingview-data-window-displayed.csv')
      .readAsLinesSync()
      .skip(1);
  final bars = rows
      .map((line) {
        final cells = line.split(',');
        final t = DateTime.parse('2026-12-10T${cells[0]}:00Z')
            .millisecondsSinceEpoch;
        final n = cells.skip(1).map(double.parse).toList();
        return PineChartCandle(
          TradeCandle(n[0], n[1], n[2], n[3], sourceVolume: n[4]),
          t,
          t + 300000,
        );
      })
      .toList(growable: false);
  if (bars.length != 61)
    throw StateError('Expected 61 original displayed rows');

  runApp(
    ListenableBuilder(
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
          theme: preview34Theme(
            Brightness.light,
            fontFamily: 'WitnessLatin',
            fontFamilyFallback: const ['WitnessArabic'],
          ),
          darkTheme: preview34Theme(
            Brightness.dark,
            fontFamily: 'WitnessLatin',
            fontFamilyFallback: const ['WitnessArabic'],
          ),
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
              null,
            ),
            statsLoader: (symbol) async {
              final now = DateTime.now().millisecondsSinceEpoch;
              // Synthetic numbers are marked in every witnessed screen.
              return PreviewMarketStat.decode(symbol, {
                'symbol': symbol,
                'lastPrice': symbol == 'BTCUSDT' ? '47397.44' : '3251.11',
                'priceChangePercent': symbol == 'BTCUSDT' ? '1.25' : '-0.90',
                'closeTime': now,
              }, now);
            },
          ),
        ),
      ),
    ),
  );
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
  Future<void> tap(Key key, {double fraction = 0.5}) async {
    final box = find((w) => w.key == key);
    final pos = box.localToGlobal(
      Offset(box.size.width * fraction, box.size.height / 2),
    );
    host.handlePointerEvent(PointerDownEvent(position: pos, pointer: pointer));
    host.handlePointerEvent(PointerUpEvent(position: pos, pointer: pointer++));
    await settled();
  }

  Future<void> selectType(bool line) async {
    await tap(const Key('preview34-chart-more'));
    await tap(const Key('preview34-chart-type-row'));
    await tap(Key(line ? 'preview34-type-line' : 'preview34-type-candles'));
  }

  if (PreviewFullReplayClient.enabled) {
    await tap(const Key('preview34-chart-more'));
    await tap(const Key('preview34-full-context-option'));
    for (var i = 0; i < 40; i++) {
      await settled();
      try {
        find((w) => w.key == const Key('preview34-full-context-prepare'));
        break;
      } on StateError {
        if (i == 39) rethrow;
      }
    }
    const resume = Key('preview34-full-context-resume');
    bool mountedWidget(bool Function(Widget) predicate) {
      try {
        find(predicate);
        return true;
      } on StateError {
        return false;
      }
    }

    if (Platform.environment['TRADELAB_WITNESS_REOPEN'] == '1') {
      await settled();
      if (!mountedWidget((w) => w.key == resume) ||
          mountedWidget((w) => w is PineWorkspaceChart)) {
        throw StateError(
          'Restart must offer resume without revealing any candle',
        );
      }
      await picture('TradeLab-replay-reopen-fenced-light');
      await tap(resume);
      find(
        (w) =>
            w is PineWorkspaceChart &&
            w.historicalCandles.length == 128 &&
            w.historicalCandles.last.closeUtcMs < 120000000,
      );
      await picture('TradeLab-replay-reopen-resumed-light');
      await tap(const Key('preview34-full-context-exit'));
      stdout.writeln(
        'PASS: separate Flutter host process reopened the owned session without a frame, then restored exactly the requested prefix.',
      );
      exit(0);
    }
    await picture('TradeLab-replay-isolated-empty-light');
    await tap(const Key('preview34-full-context-prepare'));
    for (var i = 0; i < 240; i++) {
      await settled();
      try {
        find((w) => w is Text && w.data == 'Verified index: 638 / 638');
        break;
      } on StateError {
        if (i == 239) rethrow;
      }
    }
    await tap(const Key('preview34-full-context-position'), fraction: 0.96);
    await tap(const Key('preview34-full-context-seek'));
    final first = find(
      (w) =>
          w is PineWorkspaceChart &&
          w.historicalCandles.length == 128 &&
          w.historicalCandles.last.closeUtcMs > 600000000,
    );
    if (!first.hasSize) throw StateError('Late position did not render');
    await picture('TradeLab-replay-isolated-seek-light');
    await tap(const Key('preview34-full-context-position'), fraction: 0.13);
    await tap(const Key('preview34-full-context-seek'));
    find(
      (w) =>
          w is PineWorkspaceChart &&
          w.historicalCandles.length == 128 &&
          w.historicalCandles.last.closeUtcMs < 120000000,
    );
    await picture('TradeLab-replay-isolated-rewind-light');
    const restart = Key('preview34-full-context-restart');
    if (mountedWidget((w) => w.key == restart)) {
      await tap(restart);
      for (var i = 0; i < 40; i++) {
        await settled();
        if (mountedWidget((w) => w.key == resume)) break;
        if (i == 39)
          throw StateError('No authenticated bookmark after worker restart');
      }
      if (mountedWidget((w) => w is PineWorkspaceChart)) {
        throw StateError('New worker published a frame before resume');
      }
      await picture('TradeLab-replay-worker-restarted-light');
      await tap(resume);
      find(
        (w) =>
            w is PineWorkspaceChart &&
            w.historicalCandles.length == 128 &&
            w.historicalCandles.last.closeUtcMs < 120000000,
      );
      await picture('TradeLab-replay-worker-resumed-light');
      stdout.writeln(
        'PASS: worker restarted and accepted explicit resume using its authenticated bookmark.',
      );
    }
    await tap(const Key('preview34-full-context-exit'));
    stdout.writeln(
      'PASS: Flutter chart control reached a real worker, built and audited 638 checkpoints, sought and rewound.',
    );
  }

  Future<void> editor(String suffix) async {
    final future = showPineStrategyEditor(
      nav.currentState!.overlay!.context,
      workspace: PineWorkspaceSnapshot([]),
      script: PineWorkspaceScript(
        id: 'witness',
        title: 'EMA 20',
        kind: PineLaneKind.indicator,
        enabled: true,
        inputs: const {},
        source: '//@version=6\nindicator("EMA 20")\nplot(ta.ema(close, 20), color=color.blue)',
      ),
    );
    await picture('TradeLab-pine-editor-$suffix');
    await tap(const ValueKey('pine-source-transfer'));
    await picture('TradeLab-pine-transfer-$suffix');
    nav.currentState!.pop();
    await settled();
    nav.currentState!.pop();
    await future;
    await settled();
  }

  await editor('light');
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
  await tap(const Key('preview34-market-sort'));
  await picture('TradeLab-watchlist-sort-light');
  await tap(const ValueKey('preview34-market-sort-price'));
  await picture('TradeLab-watchlist-last-price-light');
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
  await editor('dark-rtl');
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
  await tap(const Key('preview34-market-sort'));
  await picture('TradeLab-watchlist-sort-dark-rtl');
  await tap(const ValueKey('preview34-market-sort-price'));
  await picture('TradeLab-watchlist-last-price-dark-rtl');
  await tap(const ValueKey('preview34-tab-1'));
  await tap(const Key('preview34-fullscreen'));
  await picture('TradeLab-fullscreen-dark-rtl');
  stdout.writeln(
    'PASS: gallery images from mounted preview shell, original historical chart rows and clearly labeled synthetic watchlist samples; no Android assertion.',
  );
  exit(0);
}
