import 'package:tradelab_flutter/engineering_preview/preview34_indicator_studies.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_indicator_library.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:tradelab_flutter/engineering_preview/preview34_execution_audit.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_model_evidence.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_research.dart';
import 'package:flutter/services.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

// Read the same published asset bytes synchronously inside the widget test clock.
class _Reports extends CachingAssetBundle {
  _Reports({this.corrupt = false});
  final bool corrupt;
  @override
  Future<ByteData> load(String key) async {
    if (corrupt && key == 'assets/research/execution-audit.json') {
      final data = jsonDecode(File(key).readAsStringSync());
      data['synthetic'][2]['trace']['pine']['fills'][0][3] = '95.00';
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(jsonEncode(data))));
    }
    if (key == 'assets/research/execution-audit.json' ||
        key == 'assets/research/january-risk.json' ||
        key == 'assets/research/close-control.json') {
      return ByteData.sublistView(File(key).readAsBytesSync());
    }
    return rootBundle.load(key);
  }
}

Finder keyed(String key) => find.byKey(ValueKey(key));

class _RecordingSession implements Preview34PineSession {
  PineWorkspaceSnapshot saved = PineWorkspaceSnapshot([]);

  @override
  Future<PineWorkspaceSnapshot> load() async => saved;

  @override
  Future<void> save(PineWorkspaceSnapshot value) async => saved = value;

  @override
  Future<List<PineWorkspaceLane>> evaluate(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  ) async => [];

  @override
  Future<PineReplayPlaybackWorker> openReplay(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  ) => throw UnsupportedError('No replay in indicator navigation witness');

  @override
  void invalidate() {}

  @override
  Future<void> close() async {}
}

Future<void> _capture(WidgetTester tester, String file) async {
  final directory = Platform.environment['TRADELAB_STAGE46_INDICATOR_RENDER'];
  if (directory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    keyed('evidence'),
  );
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(directory).createSync(recursive: true);
  File('$directory/$file.png')..parent.createSync(recursive:true)..writeAsBytesSync(bytes!);
}

void main() {
  test('Withhold audit if the fill no longer supports the gap', () async {
    await expectLater(readExecutionAudit(_Reports(corrupt: true)),
        throwsFormatException);
  });
  test('Independent study rejects future frames, invalid transitions and failed seed', () {
    final raw = File('assets/research/january-risk.json').readAsStringSync();
    expect(validateModelArchive(raw)['regime']['seed'], 97);
    for (final edit in <void Function(Map)>[
      (d) => d['confluence']['frames']['1h']['last_close'] = '2026-01-01T00:00:00Z',
      (d) => d['confluence']['frames']['1h']['provenance'] = 'other',
      (d) => d['confluence']['frames']['1h']['last_close'] = '2025-01-25T18:00:00Z',
      (d) => d['confluence']['frames']['15m']['bars'] = 2381,
      (d) => d['confluence']['frames'].remove('30m'),
      (d) => d['confluence']['market'][1] = 'ETHUSDT',
      (d) => d['confluence']['as_of'] = '2025-01-25T19:15:00Z',
      (d) => d['embargo'] = 0,
      (d) => d['first_forecast']['observations'] = 8928,
      (d) => d['validation']['last_posterior'][0] = -1,
      (d) => d['regime']['checkpoint']['transition'][0][0] = 0,
      (d) => d['regime']['seed'] = 61,
      (d) => d['first_forecast']['models']['ARCH']['next_sigma'] = -1,
    ]) {
      final data = jsonDecode(raw) as Map;
      edit(data);
      expect(() => validateModelArchive(jsonEncode(data)), throwsFormatException);
    }
  });
  testWidgets('same close timestamp correction retires agent read and gaps hide tools', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final delayed = Completer<Widget?>();
    late bool Function() lease;
    final bundle = _Reports();
    Widget host(double last, {bool gap = false}) => MaterialApp(home: DefaultAssetBundle(
      bundle: bundle, child: ChartResearch(symbol: 'BINANCE:BTCUSDT', interval: '1m',
        step: 60000, replay: false, source: 'Fixture', studies: const [],
        bars: [for (var i = 0; i < 3; i++)
          if (!gap || i != 1) PineChartCandle(TradeCandle(1, 3, 1, i == 2 ? last : 2.0,
              sourceVolume: 1), i*60000, (i+1)*60000)],
        readAgents: (current) { lease = current; return delayed.future; },
        readRuns: () async => const [],
        readPortfolio: () async => throw StateError('should be hidden'))));
    await tester.pumpWidget(host(2));
    await tester.pumpAndSettle();
    await tester.tap(keyed('research-agents'));
    await tester.pump();
    expect(lease(), isTrue);
    await tester.pumpWidget(host(2.5));
    await tester.pumpAndSettle();
    expect(lease(), isFalse);
    delayed.complete(const Text('obsolete analysis'));
    await tester.pumpAndSettle();
    expect(find.text('obsolete analysis'), findsNothing);
    await tester.pumpWidget(host(2.5, gap:true));
    await tester.pumpAndSettle();
    for (final tool in ['agents','runs','portfolio']) {
      expect(keyed('research-$tool'), findsNothing);
    }
  });

  testWidgets('corrected Pine evidence retires the agent even when candles are unchanged', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final delayed = Completer<Widget?>();
    late bool Function() lease;
    final bundle = _Reports();
    final values = <num?>[35];
    final rsi = preview34Indicators.firstWhere((item) => item.id == 'rsi');
    Widget host() => MaterialApp(home: DefaultAssetBundle(bundle: bundle,
      child: ChartResearch(symbol: 'BINANCE:BTCUSDT', interval: '1m',
        step: 60000, replay: false, source: 'Fixture',
        studies: [Preview34Study(rsi, [(bar: 2, values: values)])],
        bars: [for (var i = 0; i < 3; i++)
          PineChartCandle(TradeCandle(1, 3, 1, 2, sourceVolume: 1), i*60000, (i+1)*60000)],
        readAgents: (current) { lease = current; return delayed.future; })));
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tap(keyed('research-agents'));
    await tester.pump();
    expect(lease(), isTrue);
    values[0] = 42;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(lease(), isFalse);
    delayed.complete(const Text('obsolete study'));
    await tester.pumpAndSettle();
    expect(find.text('obsolete study'), findsNothing);
  });

  testWidgets('agent timeout retires late reader while retry can reopen a report', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final delayed = Completer<Widget?>();
    late bool Function() oldLease;
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: DefaultAssetBundle(bundle: _Reports(),
      child: ChartResearch(symbol: 'BINANCE:BTCUSDT', interval: '1m',
        step: 60000, replay: false, source: 'Fixture', studies: const [],
        bars: [for (var i = 0; i < 3; i++)
          PineChartCandle(TradeCandle(1, 3, 1, 2, sourceVolume: 1), i*60000, (i+1)*60000)],
        readAgents: (current) async {
          if (++calls == 1) {
            oldLease = current;
            return delayed.future;
          }
          expect(oldLease(), isFalse);
          return const Scaffold(body: Text('Recovered agent report'));
        }))));
    await tester.pumpAndSettle();
    await tester.tap(keyed('research-agents'));
    await tester.pump();
    expect(oldLease(), isTrue);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(oldLease(), isFalse);
    await tester.tap(keyed('research-agents'));
    await tester.pumpAndSettle();
    delayed.complete(const Text('stale'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered agent report'), findsOneWidget);
    expect(find.text('stale'), findsNothing);
    expect(calls, 2);
  });

  testWidgets('history and pending tools retire on symbol, interval and Replay changes',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'research.v1.BINANCE:BTCUSDT.5m': '["BTC saved"]',
      'research.v1.BINANCE:ETHUSDT.5m': '["ETH saved"]',
      'research.v1.BINANCE:BTCUSDT.1m': '["minute saved"]',
    });
    final pending = Completer<void>();
    final reports = _Reports();
    var reads = 0;
    await tester.binding.setSurfaceSize(const Size(480, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> open({String code = 'BTCUSDT', int minutes = 5,
        bool replay = false, int count = 3}) async {
      final step = minutes * 60000;
      await tester.pumpWidget(MaterialApp(home: DefaultAssetBundle(bundle: reports,
        child: ChartResearch(
        symbol: 'BINANCE:$code', interval: '${minutes}m', source: 'Fixture',
        step: step, replay: replay, studies: const [],
        readAgents: (_) async => const Scaffold(body: Text('Saved agent evidence')),
        readRuns: () async { reads++; await pending.future; return const []; },
        bars: [
          for (var i = 0; i < count; i++)
            PineChartCandle(TradeCandle(1, 3, 1, 2, sourceVolume: 1),
                i * step, (i + 1) * step),
        ],
      ))));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('BTC saved'), findsOneWidget);
    await tester.tap(keyed('research-agents'));
    await tester.pumpAndSettle();
    expect(find.text('Saved agent evidence'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'private draft');
    await open(code: 'ETHUSDT');
    expect(find.text('ETH saved'), findsOneWidget);
    expect(find.text('private draft'), findsNothing);
    expect(find.text('BTC saved'), findsNothing);
    await open(minutes: 1);
    expect(find.text('minute saved'), findsOneWidget);
    await tester.tap(keyed('research-runs'));
    await tester.pump();
    expect(reads, 1);
    await open(replay: true);
    pending.complete();
    await tester.pumpAndSettle();
    expect(keyed('research-runs'), findsNothing);
    expect(keyed('research-agents'), findsNothing);
    expect(keyed('answer-0'), findsNothing);
    await tester.tap(keyed('ask-Trend'));
    await tester.pumpAndSettle();
    expect(keyed('answer-0'), findsOneWidget);
    expect(find.text('Answers at this Replay close'), findsOneWidget);
    await open(replay: true, count: 2);
    expect(keyed('answer-0'), findsNothing);
    expect(keyed('research-history-scope'), findsNothing);
    await open();
    expect(find.text('BTC saved'), findsOneWidget);
    expect(keyed('answer-1'), findsNothing);
    await tester.tap(keyed('ask-Trend'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(keyed('answer-1'), findsOneWidget);
    expect(find.text('BTC saved'), findsOneWidget);
    expect(find.text('History for this symbol and interval'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Replay excludes saved answers and rejects gaps or partial bars', (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'research.v1.BINANCE:BTCUSDT.5m': '["future answer"]',
    });
    Future<void> open(int start, bool closed) async {
      final c = TradeCandle(1, 3, 1, 2, sourceVolume: 1);
      await tester.pumpWidget(MaterialApp(home: ChartResearch(
        symbol: 'BINANCE:BTCUSDT', interval: '5m', source: 'Fixture',
        step: 300000, replay: true, studies: const [],
        bars: [PineChartCandle(c,0,300000),
          PineChartCandle(c,start,start+300000,confirmed:closed)])));
      await tester.pumpAndSettle();
      expect(find.text('future answer'), findsNothing);
      expect(keyed('archived-risk'), findsNothing);
      expect(keyed('close-control'), findsNothing);
      expect(keyed('execution-audit-open'),findsNothing);
      expect(keyed('ask-study'),findsNothing);
      expect(keyed('ask-gaps'),findsNothing);
    }
    await open(300000,true);
    expect(find.byType(TextField),findsOneWidget);
    await open(600000,true);
    expect(find.byType(TextField),findsNothing);
    await open(300000,false);
    expect(find.byType(TextField),findsNothing);
  });
  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
      'Research snapshot and secure history (${locale.languageCode})',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(430, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final inset = ValueNotifier<double>(0);
        final symbols = ValueNotifier<TradeSymbol?>(null);
        addTearDown(inset.dispose);
        addTearDown(symbols.dispose);
        final reports = _Reports();
        final session = _RecordingSession();
        final lang = locale.languageCode;
        final evidence = Platform.environment['TRADELAB_STAGE46_INDICATOR_RENDER'];
        final motion = Platform.environment['TRADELAB_DESK_PAPER_MOTION'];
      if (evidence != null || motion != null) {
        for (final (family, path) in [
          ('sans-serif', Platform.environment['TRADELAB_DESK_PAPER_LATIN']!),
          ('DeskUiLatin', Platform.environment['TRADELAB_DESK_PAPER_LATIN']!),
          ('DeskUiArabic', Platform.environment['TRADELAB_DESK_PAPER_ARABIC']!),
          ('MaterialIcons', Platform.environment['TRADELAB_DESK_PAPER_ICONS']!),
        ]) {
          final raw = File(path).readAsBytesSync();
          await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }

        await tester.pumpWidget(
          RepaintBoundary(
            key: const Key('evidence'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: locale,
              supportedLocales: const [Locale('en'), Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => ValueListenableBuilder<double>(
                valueListenable: inset,
                builder: (context, height, _) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    viewInsets: EdgeInsets.only(bottom: height),
                    textScaler: const TextScaler.linear(1),
                  ),
                  child: DefaultAssetBundle(bundle: reports, child: child!),
                ),
              ),
            theme: ThemeData(
              brightness: lang == 'ar' ? Brightness.light : Brightness.dark,
              fontFamily: evidence == null && motion == null
                  ? null
                  : lang == 'ar' ? 'DeskUiArabic' : 'DeskUiLatin',
              fontFamilyFallback: evidence == null && motion == null
                  ? null
                  : const ['DeskUiLatin', 'DeskUiArabic'],
            ),
              home: Scaffold(
                body: Preview34ChartScreen(
                  active: true,
                  symbols: symbols,
                  onAccount: () {},
                  onImmersive: (_) {},
                  openPine: () async => session,
                  loadMarket: (symbol, interval) async => PreviewFixture(
                    'Synthetic · no provider request',
                    'BINANCE:${symbol.code}',
                    interval,
                    [
                      for (var i = 0; i < 24; i++)
                        PineChartCandle(
                          TradeCandle(
                            21 + i.toDouble(),
                            24 + i.toDouble(),
                            20 + i.toDouble(),
                            22 + i.toDouble(),
                            sourceVolume: 1,
                          ),
                          1700000000000 + i * 300000,
                          1700000000000 + (i + 1) * 300000,
                        ),
                    ],
                    const [],
                    null,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(keyed('preview34-pine'));
        await tester.pumpAndSettle();
        var frame = 0;
        Future<void> record(int count) async {
          for (int i=0;i<count;i++) {
            await tester.pump(const Duration(milliseconds: 50));
            await _capture(tester,'frames-$lang/frame-${(frame++).toString().padLeft(5,"0")}');
          }
        }
        final link = keyed('preview34-research-assistant');
        await tester.ensureVisible(link);
        await record(6);
        await tester.tap(link);
        await record(18);
        await tester.pumpAndSettle();
        expect(find.text('45.0'), findsOneWidget);
        await tester.tap(find.text('10'));
        await record(8);
        final topic = lang=='ar' ? 'الاتجاه' : 'Trend';
        await tester.ensureVisible(keyed('ask-$topic'));
        await tester.tap(keyed('ask-$topic'));
        await record(14);
        await tester.pumpAndSettle();
        expect(find.textContaining('25.000%'),findsNWidgets(2));
        await _capture(tester,'assistant-$lang');
        final receipt = await reports.loadString('assets/research/january-risk.json');
        expect(receipt, contains('GJR-GARCH'));
        await tester.scrollUntilVisible(keyed('archived-risk'), 140,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(keyed('archived-risk').hitTestable(), findsOneWidget);
        await tester.tap(keyed('archived-risk'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('GJR-GARCH'),200,
          scrollable: find.byType(Scrollable).first);
        await tester.drag(find.text('GJR-GARCH'),const Offset(0,-300));
        await record(16);
        await tester.pumpAndSettle();
        expect(find.text('nonconverged'),findsNWidgets(2));
        await _capture(tester,'models-$lang');
        final control = await reports.loadString('assets/research/close-control.json');
        expect(control, contains('vectorbt'));
        expect(find.textContaining('1h · RSI'), findsOneWidget);
        await tester.scrollUntilVisible(keyed('close-control'),160,
          scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(keyed('close-control'));
        await tester.pumpAndSettle();
        expect(keyed('close-control').hitTestable(), findsOneWidget);
        await tester.tap(keyed('close-control'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('vectorbt'));
        await tester.pumpAndSettle();
        expect(find.text('3414.11958 USDT'), findsNWidgets(3));
        await record(10);
        await _capture(tester,'comparison-$lang');
        for (final name in ['vectorbt','nautilus','pine_broker']) {
          await tester.ensureVisible(keyed('engine-$name'));
          await tester.pumpAndSettle();
          await tester.tap(keyed('engine-$name'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(keyed('receipt-$name'));
          await tester.pumpAndSettle();
          expect(find.textContaining('93.60774'),findsOneWidget);
          expect(find.textContaining('97.21268'),findsOneWidget);
          await record(12);
          await _capture(tester,'fills-$name-$lang');
        }
        await tester.ensureVisible(keyed('execution-equity'));
        await tester.pumpAndSettle();
        final plot = keyed('execution-equity');
        await tester.tapAt(tester.getTopLeft(plot)+const Offset(1,32));
        await tester.pumpAndSettle();
        expect(find.textContaining('01-01 01:00 UTC'), findsOneWidget);
        await tester.tap(keyed('execution-audit-open'));
        await tester.pumpAndSettle();
        expect(find.text('896 / 896'),findsOneWidget);
        await record(18);
        await _capture(tester,'training-$lang');
        await tester.tap(keyed('open-model-evidence'));
        await record(24);
        await tester.pumpAndSettle();
        expect(find.text('GJR-GARCH'), findsWidgets);
        final split = tester.widget<Text>(keyed('model-split'));
        expect(split.data, '8928 · 3 · 2973');
        expect(split.textDirection, TextDirection.ltr);
        await _capture(tester,'risk-dashboard-$lang');
        await tester.tap(keyed('model-back'));
        await tester.pumpAndSettle();
        await tester.tap(keyed('audit-tests'));
        await record(24);
        await tester.pumpAndSettle();
        expect(find.textContaining('4 / 11'),findsOneWidget);
        expect(tester.widget<Text>(keyed('difference-count')).data,
            contains('\u20664 / 11\u2069'));
        expect(find.textContaining('Pine 93 / Nautilus 95.00'),findsNWidgets(2));
        await _capture(tester,'differences-$lang');
        for (final kind in ['limit','stop_limit']) {
          final row = keyed('trace-$kind-0.2-0');
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
          await record(20);
          await tester.pumpAndSettle();
          expect(keyed('event-2'), findsOneWidget);
          if (kind == 'stop_limit') {
            expect(find.textContaining('Nautilus · triggered'), findsOneWidget);
          }
          await _capture(tester,'trace-$kind-$lang');
          await tester.drag(keyed('event-2'), const Offset(0, -320));
          await tester.pumpAndSettle();
          await tester.ensureVisible(keyed('trace-equity'));
          await tester.pumpAndSettle();
          expect(tester.widget<Table>(keyed('trace-equity')).children.length, 7);
          await _capture(tester,'equity-$kind-$lang');
          await tester.drag(keyed('trace-equity'), const Offset(0, 450));
          await tester.pumpAndSettle();
          await tester.ensureVisible(keyed('close-trace'));
          await tester.pumpAndSettle();
          await tester.tap(keyed('close-trace'));
          await tester.pumpAndSettle();
        }
        await tester.tap(keyed('audit-close'));
        await tester.pumpAndSettle();
        await record(9);
        expect(keyed('research-back'), findsOneWidget);
        await tester.tap(keyed('research-back'));
        await tester.pumpAndSettle();
        await record(6);
        await tester.tap(keyed('preview34-chart-more'));
        await record(10);
        await tester.pumpAndSettle();
        await tester.tap(keyed('chart-workspace'));
        await record(20);
        await tester.pumpAndSettle();
        await _capture(tester,'workspace-$lang');
        expect(keyed('workspace-desk'), findsNothing);
        expect(keyed('workspace-library'), findsOneWidget);
        await tester.tap(keyed('workspace-assistant'));
        await record(18);
        await tester.pumpAndSettle();
        expect(find.textContaining('25.000%'),findsOneWidget);
        await tester.ensureVisible(keyed('ask-study'));
        await tester.pumpAndSettle();
        await tester.tap(keyed('ask-study'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(keyed('answer-0'));
        await tester.pumpAndSettle();
        expect(find.textContaining('HMM 61 · nonconverged'),findsOneWidget);
        expect(find.textContaining('GJR-GARCH  0.0912%'),findsOneWidget);
        expect(find.textContaining('Kalman 105078.50'),findsOneWidget);
        await record(35);
        await _capture(tester,'archive-answer-$lang');
        // A long answer can evict the preceding actions from the lazy list.
        await tester.scrollUntilVisible(keyed('ask-gaps'), -140,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(keyed('ask-gaps').hitTestable(), findsOneWidget);
        await tester.tap(keyed('ask-gaps'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(keyed('answer-0'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Pine 103 / Nautilus 104.00'), findsOneWidget);
        expect(keyed('answer-1'), findsOneWidget);
        await record(32);
        await _capture(tester, 'gap-answer-$lang');
        expect(tester.takeException(),isNull);
      },
    );
  }
}
