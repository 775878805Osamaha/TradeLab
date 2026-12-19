import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_broker_prefix.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_broker_markers.dart';
import 'package:tradelab_flutter/pine_runtime/pine_confirmed_fill_overlay.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_report.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_ledger_csv.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _renderKey = ValueKey('stage50-strategy-tester-render');

Widget _subject(List<PineWorkspaceLane> lanes, {String locale = 'en', String? font, double scale = 1}) =>
    MaterialApp(
      locale: Locale(locale),
      debugShowCheckedModeBanner: font == null,
      theme: font != null ? ThemeData(fontFamily: font,
          fontFamilyFallback: font == 'DirectionArabic' ? const ['DirectionLatin'] : null)
          : Platform.environment['TRADELAB_STAGE50_TESTER_FONT'] == null
              ? null
              : ThemeData(fontFamily: 'Stage50Evidence'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: _renderKey,
        child: Scaffold(body: Preview34StrategyResults(lanes: lanes)),
      ),
    );

final _paper = PineWorkspaceScript(
  id: 'indexed-paper',
  title: 'Indexed paper strategy',
  kind: PineLaneKind.strategy,
  source: '''
//@version=6
strategy("Indexed paper", process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==2
    strategy.close("L")
''',
);

void main() {
  test('receipt differences preserve decimal precision and direction', () {
    final report = PineStrategyReport.fromResult(PineResult.fromWire({
      'version': 1,
      'ok': true,
      'output_sha256': '0' * 64,
      'source_sha256': '1' * 64,
      'timing': <String, Object?>{},
      'cursor': {'mode': 'historical'},
      'events': [
        for (final (i, equity, realized, open) in [
          (1, '9007199254740992.010', '1e-15', '-0.50'),
          (2, '9007199254740992.020', '2e-15', '0.001'),
        ])
          {'strategy': {
            'time_close': i * 60000,
            'post_fill': {
              'equity': equity,
              'netprofit': realized,
              'openprofit': open,
              'closed_count': 0,
              'fills': [],
              'new_closed': [],
            },
          }},
      ],
    }, expectedMode: PineMode.historical))!;
    expect(report.compareObservedCloses(0, 1),
        (equity: '0.01', netProfit: '0.000000000000001', openProfit: '0.501'));
    expect(report.compareObservedCloses(1, 0),
        (equity: '-0.01', netProfit: '-0.000000000000001', openProfit: '-0.501'));
    expect(report.compareObservedCloses(0, 0), isNull);
    expect(report.compareObservedCloses(0, 2), isNull);
  });

  test('trace candidates require literal identity, role, side and witnessed bar', () {
    final trade = <String, Object?>{
      'entry_id': 'L', 'exit_id': 'X', 'direction': 'long',
      'entry_bar': 7, 'exit_bar': 8,
    };
    const entry = <String, Object?>{
      'order_id': 'L', 'side': 'buy', 'action': 'entry', 'filled_bar': 7,
    };
    const reversal = <String, Object?>{
      'order_id': 'X', 'side': 'sell', 'action': 'entry', 'filled_bar': 8,
    };
    expect(preview34IsTradeFillCandidate(trade, entry), isTrue);
    expect(preview34IsTradeFillCandidate(trade, reversal), isTrue);
    for (final mismatch in [
      {...entry, 'order_id': 'l'},
      {...entry, 'order_id': 'L-extra'},
      {...entry, 'filled_bar': 8},
      {...entry, 'side': 'sell'},
      {...entry, 'action': 'close'},
      {...reversal, 'side': 'buy'},
    ]) {
      expect(preview34IsTradeFillCandidate(trade, mismatch), isFalse);
    }
    expect(preview34IsTradeFillCandidate(
      {...trade, 'direction': null}, entry), isFalse);
    expect(preview34IsTradeFillCandidate(
      {...trade, 'direction': 'short', 'entry_bar': 8, 'entry_id': 'X'},
      reversal), isTrue);
  });

  final riskPicture = Platform.environment['TRADELAB_MONTHLY_RISK_RENDER'];
  final riskFont = Platform.environment['TRADELAB_MONTHLY_RISK_FONT'];
  if (riskPicture != null && riskFont != null) {
    setUpAll(() async {
      final loader = FontLoader('MonthlyRiskEvidence')..addFont(Future.value(
        ByteData.sublistView(File(riskFont).readAsBytesSync()),
      ));
      await loader.load();
    });
  }
  test(
    'closed metrics use the complete net-result prefix and real losses only',
    () {
      PineStrategyReport report(List<String> profits) =>
          PineStrategyReport.fromResult(
            PineResult.fromWire({
              'version': 1,
              'ok': true,
              'output_sha256': '0' * 64,
              'source_sha256': '1' * 64,
              'timing': <String, Object?>{},
              'cursor': {'mode': 'historical'},
              'events': [
                {
                  'strategy': {
                    'time_close': 60000,
                    'post_fill': {
                      'equity': '100',
                      'netprofit': '0',
                      'openprofit': '0',
                      'closed_count': profits.length,
                      'fills': [],
                      'new_closed': [
                        for (final p in profits)
                          {
                            'quantity': '1',
                            'entry_price': '100',
                            'exit_price': '100',
                            'net_profit': p,
                          },
                      ],
                    },
                  },
                },
              ],
            }, expectedMode: PineMode.historical),
          )!;
      PineCloseMetrics metrics(List<String> profits) => report(profits).closeMetrics;
      PineClosedTradePerformance averages(List<String> profits) =>
          report(profits).closedTradePerformance!;
      expect(averages(['20', '-5', '0', '-5']),
          (averageNetWin: '20', averageNetLoss: '-5', netPerClosedTrade: '2.5'));
      expect(averages([]),
          (averageNetWin: null, averageNetLoss: null, netPerClosedTrade: null));
      expect(averages(['10']),
          (averageNetWin: '10', averageNetLoss: null, netPerClosedTrade: '10'));
      expect(averages(['-5']),
          (averageNetWin: null, averageNetLoss: '-5', netPerClosedTrade: '-5'));
      expect(averages(['0']),
          (averageNetWin: null, averageNetLoss: null, netPerClosedTrade: '0'));
      expect(averages(['1', '0', '0']).netPerClosedTrade, '0.33333333');
      expect(averages(['-1', '0', '0']).netPerClosedTrade, '-0.33333333');
      expect(averages(['0.1', '0.2', '-0.3']),
          (averageNetWin: '0.15', averageNetLoss: '-0.3', netPerClosedTrade: '0'));
      expect(averages(['1e-10']).averageNetWin, '0.0000000001');
      expect(report(['1.${'0' * 129}']).closedTradePerformance, isNull);
      final mixed = metrics(['20', '-5', '0', '-5']);
      expect((mixed.wins, mixed.losses, mixed.flat), (1, 2, 1));
      expect(mixed.winRatePercent, 25);
      expect(mixed.netProfitFactor, 2);
      expect(metrics([]).winRatePercent, isNull);
      expect(metrics([]).netProfitFactor, isNull);
      expect(metrics(['10']).winRatePercent, 100);
      expect(metrics(['10']).netProfitFactor, isNull);
      expect(metrics(['-5']).netProfitFactor, 0);
      expect(metrics(['0']).netProfitFactor, isNull);
      expect(metrics(['1e308', '1e308', '-1']).netProfitFactor, isNull);
      expect(metrics(['20', '-1e308', '-1e308']).netProfitFactor, isNull);
    },
  );

  test('equity range and drawdown come from observed closes only', () {
    final levels = ['100.00', '83.50', '120.00', '113.75', '125.25'];
    final report = PineStrategyReport.fromResult(
      PineResult.fromWire({
        'version': 1,
        'ok': true,
        'output_sha256': '0' * 64,
        'source_sha256': '1' * 64,
        'timing': <String, Object?>{},
        'cursor': {'mode': 'historical'},
        'events': [
          for (var i = 0; i < levels.length; i++)
            {
              'strategy': {
                'time_close': (i + 1) * 60000,
                'post_fill': {
                  'equity': levels[i],
                  'netprofit': '0',
                  'openprofit': '0',
                  'closed_count': 0,
                  'fills': [],
                  'new_closed': [],
                },
              },
            },
        ],
      }, expectedMode: PineMode.historical),
    )!;
    expect(report.observedEquityRange, (low: '83.50', high: '125.25'));
    expect(report.closeDrawdownAmounts, [0.0, 16.5, 0.0, 6.25, 0.0]);
    expect(report.closeMetrics.amount, 16.5);
    expect(report.closeMetrics.percent, 16.5);
  });

  test(
    'broker prefix rejects premature fills and mismatched candle receipts',
    () {
      const candle = PineChartCandle(TradeCandle(100, 102, 99, 101), 0, 60000);
      PineResult receipt({
        int filledBar = 0,
        int submittedBar = 0,
        int strategyClose = 60000,
        bool confirmed = true,
        String mode = 'historical',
      }) => PineResult.fromWire({
        'version': 1,
        'ok': true,
        'output_sha256': '0' * 64,
        'source_sha256': '1' * 64,
        'timing': <String, Object?>{},
        'cursor': {
          'mode': mode,
          'updates': 1,
          'bar_index': 0,
          'confirmed': confirmed,
          'last_committed_open_ms': 0,
        },
        'events': [
          {
            'time': 0,
            'time_close': 60000,
            'tick': {'bar_index': 0, 'confirmed': confirmed},
            'strategy': {
              'time': 0,
              'time_close': strategyClose,
              'post_fill': {
                'fills': [
                  {'filled_bar': filledBar, 'submitted_bar': submittedBar},
                ],
                'new_closed': [],
              },
            },
          },
        ],
      }, expectedMode: PineMode.values.byName(mode));
      expect(
        () => verifyPreview34BrokerPrefix(receipt(), [candle]),
        returnsNormally,
      );
      for (final bad in [
        receipt(filledBar: 1),
        receipt(submittedBar: 1),
        receipt(strategyClose: 60001),
        receipt(confirmed: false),
        receipt(mode: 'realtime'),
      ]) {
        expect(
          () => verifyPreview34BrokerPrefix(bad, [candle]),
          throwsFormatException,
        );
      }
    },
  );

  test('complete UTC month risk uses the independent closing-equity oracle', () {
    const d = Duration.millisecondsPerDay;
    final first = DateTime.utc(2025, 12, 31).millisecondsSinceEpoch;
    final feb = DateTime.utc(2026, 2).millisecondsSinceEpoch;
    final mar = DateTime.utc(2026, 3).millisecondsSinceEpoch;
    final complete = (mar - first) ~/ d;

    ({PineStrategyReport report, List<PineChartCandle> candles}) scenario(
        {int? endsAt, int? gap, bool flat = false, int? zero}) {
      final stamps = [
        for (var i = 0; i < (endsAt ?? complete + 1); i++)
          if (i != gap) first + i * d,
      ];
      final candles = [
        for (final stamp in stamps)
          PineChartCandle(const TradeCandle(1, 1, 1, 1), stamp, stamp + d),
      ];
      final report = PineStrategyReport.fromResult(PineResult.fromWire({
        'version': 1,
        'ok': true,
        'output_sha256': '0' * 64,
        'source_sha256': '1' * 64,
        'timing': <String, Object?>{},
        'cursor': {'mode': 'historical'},
        'events': [
          for (final stamp in stamps) {
            'strategy': {
              'time_close': stamp + d,
              'post_fill': {
                'equity': stamp == zero ? '0' : flat ? '1000'
                    : stamp + d == feb ? '1100' : stamp + d == mar ? '990'
                    : stamp + d > mar ? '9000000' : '1000',
                'netprofit': '0', 'openprofit': '0', 'closed_count': 0,
                'fills': [], 'new_closed': [],
              },
            }
          },
        ],
      }, expectedMode: PineMode.historical))!;
      return (report: report, candles: candles);
    }

    final observed = scenario();
    final risk = observed.report.monthlyRisk(observed.candles)!;
    expect(risk.count, 2);
    expect(risk.firstUtcMs, DateTime.utc(2026).millisecondsSinceEpoch);
    expect(risk.endUtcMs, mar);
    const r = 0.02 / 12;
    expect(risk.sharpe, closeTo(-r / .1, 1e-13));
    expect(risk.sortino, closeTo(-r / ((.1 + r) / 1.4142135623730951), 1e-13));

    final flat = scenario(flat: true);
    expect(flat.report.monthlyRisk(flat.candles)!.sharpe, isNull);
    expect(flat.report.monthlyRisk(flat.candles)!.sortino, closeTo(-1, 1e-13));
    for (final incomplete in [
      scenario(endsAt: complete - 1),
      scenario(gap: 15),
      scenario(zero: first + 12 * d),
    ]) {
      expect(incomplete.report.monthlyRisk(incomplete.candles), isNull);
    }
    final brokenTail = scenario(endsAt: complete + 4, gap: complete + 1);
    expect(brokenTail.report.monthlyRisk(brokenTail.candles), risk);
    expect(observed.report.monthlyRisk(observed.candles.skip(1).toList()), isNull);
  });

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every((key) => env[key] != null);
  test('local CSV protects identifiers and retains exact numeric receipt fields', () {
    final csv = PineStrategyLedgerCsv.page(
      closedTrades: true,
      candleOpenUtcMs: [0, 60000],
      rows: [
        (rowNumber: 12, receipt: {
          'direction': 'short',
          'entry_id': '\u200b=fixture,"literal"',
          'exit_id': 'exit\nnot an extra row',
          'entry_bar': 0, 'exit_bar': 1, 'quantity': '0.500',
          'entry_price': '100.123450000000000001', 'exit_price': '100.20',
          'entry_fee': '0.10', 'exit_fee': '0.10', 'net_profit': '-0.27655',
        }),
      ],
    );
    final lines = csv.trimRight().split('\r\n');
    expect(lines, hasLength(2));
    expect(lines.first, contains('entry_candle_open_utc,exit_candle_open_utc'));
    expect(lines.last, equals(
      '12,"short","\' =fixture,""literal""","exit not an extra row",'
      '1970-01-01T00:00:00.000Z,1970-01-01T00:01:00.000Z,'
      '0.500,100.123450000000000001,100.20,0.10,0.10,-0.27655',
    ));
    expect(() => PineStrategyLedgerCsv.page(
      closedTrades: false, candleOpenUtcMs: [0],
      rows: [(rowNumber: 1, receipt: {'filled_bar': 1})],
    ), throwsFormatException);
  });

  test('closed direction breakdown sums decimal receipts exactly and refuses missing direction', () {
    PineTradeDirectionBreakdown? stats(List<(String?, String)> rows) =>
        PineStrategyReport.fromResult(PineResult.fromWire({
          'version': 1, 'ok': true, 'output_sha256': '0' * 64,
          'source_sha256': '1' * 64, 'timing': <String, Object?>{},
          'cursor': {'mode': 'historical'},
          'events': [
            {'strategy': {
              'time_close': 60000,
              'post_fill': {
                'equity': '100', 'netprofit': '0', 'openprofit': '0',
                'closed_count': rows.length, 'fills': [],
                'new_closed': [
                  for (final (side, net) in rows)
                    {
                      'direction': side, 'quantity': '1',
                      'entry_price': '100', 'exit_price': '100',
                      'net_profit': net,
                    },
                ],
              },
            }},
          ],
        }, expectedMode: PineMode.historical))!.directionBreakdown;
    final mixed = stats([
      ('long', '0.1'), ('long', '0.20'), ('short', '-3e-1'), ('short', '0')
    ])!;
    expect(mixed.all.net, '0');
    expect(mixed.all.winningNet, '0.3');
    expect(mixed.all.losingNet, '0.3');
    expect(mixed.all.profitFactor, 1);
    expect(mixed.longs.net, '0.3');
    expect(mixed.longs.profitFactor, isNull);
    expect(mixed.shorts.net, '-0.3');
    expect((mixed.shorts.wins, mixed.shorts.losses, mixed.shorts.flat), (0, 1, 1));
    expect(stats([(null, '7')]), isNull);
    expect(stats([])!.all.count, 0);
  });

  test('closed ledger uses exact direction and non-floating profit sign', () {
    bool matches(String? side, Object? net, PineClosedLedgerDirection direction,
        PineClosedLedgerOutcome outcome) => matchesPineClosedLedgerRow(
      {'direction': side, 'net_profit': net},
      direction: direction,
      outcome: outcome,
    );
    const any = PineClosedLedgerDirection.all;
    const ln = PineClosedLedgerDirection.long;
    const sn = PineClosedLedgerDirection.short;
    const win = PineClosedLedgerOutcome.win;
    const loss = PineClosedLedgerOutcome.loss;
    const flat = PineClosedLedgerOutcome.flat;
    expect(matches('long', '1e-350', ln, win), isTrue);
    expect(matches('long', '1e-350', ln, flat), isFalse);
    expect(matches('short', '-1e-350', sn, loss), isTrue);
    expect(matches('short', '-1e-350', ln, loss), isFalse);
    expect(matches('short', '-0.000', sn, flat), isTrue);
    expect(matches(null, '1', any, win), isTrue);
    expect(matches(null, '1', sn, win), isFalse);
    expect(matches('short', 'invalid', any, flat), isFalse);
  });

  testWidgets('native direction breakdown isolates long and short and rewinds',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final evidence = env['TRADELAB_DIRECTION_REPORT_RENDER'];
    final averagesEvidence = env['TRADELAB_TRADE_PERFORMANCE_RENDER'];
    final showFonts = evidence != null || averagesEvidence != null;
    if (showFonts) {
      for (final (family, file) in const [
        ('DirectionArabic', 'NotoSansArabic-Regular.ttf'),
        ('DirectionLatin', 'NotoSans-Regular.ttf'),
      ]) {
        final font = FontLoader(family)..addFont(Future.value(
          ByteData.sublistView(File('/usr/share/fonts/truetype/noto/$file').readAsBytesSync()),
        ));
        await font.load();
      }
      final icons = env['TRADELAB_STRATEGY_ICON_FONT'];
      if (icons != null) {
        final bytes = File(icons).readAsBytesSync();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    final service = (await tester.runAsync(() => PineRuntimeService.start(
      directJsonWire: true, bridgePath: env['TRADELAB_PINE_BRIDGE']!,
      pythonHome: env['TRADELAB_PY_HOME']!,
      modulesPath: env['TRADELAB_PINE_MODULES']!,
    )))!;
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final lane = PineWorkspaceScript(
      id: 'direction-witness', title: 'Direction witness', kind: PineLaneKind.strategy,
      source: """//@version=6
strategy("Direction witness",process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==1
    strategy.close("L")
if bar_index==2
    strategy.entry("S",strategy.short,qty=1)
if bar_index==3
    strategy.close("S")
""",
    );
    const closes = [100.0, 112.0, 105.0, 108.0, 110.0];
    final utcStart = DateTime.utc(2025, 12, 1, 23, 58).millisecondsSinceEpoch;
    final bars = [
      for (var i=0; i<closes.length; i++)
        PineChartCandle(TradeCandle(closes[i], closes[i]+1, closes[i]-1, closes[i], sourceVolume: 10),
            utcStart + i * 60000, utcStart + (i + 1) * 60000),
    ];
    Future<List<PineWorkspaceLane>> run({int? prefix}) async =>
        (await tester.runAsync(() => manager.evaluate(
          workspace: PineWorkspaceSnapshot([lane]), symbol: 'TEST:PAIR',
          timeframe: '1', candles: bars,
          mode: prefix == null ? PineMode.historical : PineMode.replay,
          cursorExclusive: prefix,
        )))!;
    const frame = ValueKey('strategy-direction-frame');
    const open = ValueKey('strategy-direction-breakdown');
    const net = ValueKey('strategy-direction-net');
    Future<void> mount(List<PineWorkspaceLane> lanes, String locale) async {
      expect(lanes.single.error, isNull);
      // A fresh route starts at the top of the verified report.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(RepaintBoundary(key: frame, child:
        _subject(lanes, locale: locale,
          font: showFonts ? 'DirectionArabic' : null)));
      await tester.pumpAndSettle();
    }
    Future<void> show(List<PineWorkspaceLane> lanes) async {
      await mount(lanes, 'ar');
      await tester.scrollUntilVisible(find.byKey(open), 160);
      await tester.tap(find.byKey(open));
      await tester.pumpAndSettle();
    }
    Finder hasNet(String value) => find.descendant(of: find.byKey(net), matching: find.text(value));

    Future<void> averages(
      List<PineWorkspaceLane> lanes,
      String locale, {
      required String loss,
      required String expectancy,
      bool capture = false,
    }) async {
      await mount(lanes, locale);
      final action = find.byKey(const Key('strategy-closed-trade-performance'));
      await tester.scrollUntilVisible(action, 160);
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final panel = find.byKey(const Key('strategy-closed-trade-average-panel'));
      expect(panel, findsOneWidget);
      for (final (key, value) in [
        ('strategy-closed-average-win', '12'),
        ('strategy-closed-average-loss', loss),
        ('strategy-closed-expectancy', expectancy),
      ]) {
        expect(find.descendant(of: find.byKey(Key(key)),
            matching: find.text(value)), findsOneWidget);
      }
      expect(find.text(locale == 'ar' ? 'متوسطات الصفقات المغلقة' : 'Closed-trade averages'),
          findsWidgets);
      if (capture && averagesEvidence != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await tester.runAsync(() async {
          final png = await boundary.toImage(pixelRatio: 1);
          try {
            final bytes = (await png.toByteData(format: ui.ImageByteFormat.png))!;
            File('$averagesEvidence/tradelab-closed-trade-averages-$locale.png')
                .writeAsBytesSync(bytes.buffer.asUint8List(
                    bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            png.dispose();
          }
        });
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    }

    final full = await run();
    await averages(full, 'ar', loss: '-3', expectancy: '4.5', capture: true);
    await averages(full, 'en', loss: '-3', expectancy: '4.5', capture: true);
    await show(full);
    expect(hasNet('9'), findsOneWidget);
    await tester.tap(find.text('شراء'));
    await tester.pumpAndSettle();
    expect(hasNet('12'), findsOneWidget);
    await tester.tap(find.text('بيع'));
    await tester.pumpAndSettle();
    expect(hasNet('-3'), findsOneWidget);
    if (evidence != null) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(evidence).writeAsBytesSync(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
    Navigator.of(tester.element(find.byKey(net))).pop();
    await tester.pumpAndSettle();
    final prefix = await run(prefix: 3);
    await averages(prefix, 'ar', loss: '—', expectancy: '12');
    await show(prefix);
    expect(hasNet('12'), findsOneWidget);
    await tester.tap(find.text('بيع'));
    await tester.pumpAndSettle();
    final emptyShort = find.text('لا توجد صفقات مغلقة في هذه الفئة.');
    expect(emptyShort, findsOneWidget);
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(emptyShort)).pop();
    await tester.pumpAndSettle();
    final filterLanes = await run();
    final filterRun = filterLanes.single.run!;
    verifyPreview34BrokerPrefix(filterRun.result, filterRun.revealed);
    final original = PineStrategyReport.fromResult(filterRun.result)!;
    expect(original.closed.map((row) => (row['direction'], row['net_profit'])),
      [('long', '12.00'), ('short', '-3.00')]);

    tester.view.physicalSize = const Size(240, 700);
    final filterOutput = env['TRADELAB_LEDGER_FILTER_EVIDENCE'];
    final filterFonts = env['TRADELAB_LEDGER_FILTER_FONTS'];
    if (evidence == null && filterOutput != null && filterFonts != null) {
      for (final (family, file) in [
        ('DirectionArabic', 'NotoSansArabic-Regular.ttf'),
        ('DirectionLatin', 'NotoSans-Regular.ttf'),
      ]) {
        final font = FontLoader(family)..addFont(Future.value(
          ByteData.sublistView(File('$filterFonts/$file').readAsBytesSync()),
        ));
        await font.load();
      }
    }

    Future<Finder> revealKey(Key key) async {
      final target = find.byKey(key);
      if (target.evaluate().isEmpty) {
        final ledger = find.byType(ListView);
        expect(ledger, findsOneWidget);
        final vertical = find.descendant(of: ledger, matching: find.byWidgetPredicate(
          (x) => x is Scrollable && x.axisDirection == AxisDirection.down));
        final position = tester.state<ScrollableState>(vertical).position;
        for (var i = 0; i < 20 && position.extentBefore > 1 && target.evaluate().isEmpty; i++) {
          await tester.dragFrom(tester.getRect(ledger).topCenter + const Offset(0, 20),
            const Offset(0, 180));
          await tester.pumpAndSettle();
        }
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target, 140, scrollable: vertical);
        }
      }
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget, reason: '$key');
      return target;
    }
    Future<Finder> reveal(String key) => revealKey(ValueKey(key));
    Future<void> tapFilter(String key) async {
      await tester.tap(await reveal(key));
      await tester.pumpAndSettle();
    }
    for (final locale in ['en', 'ar']) {
      final ar = locale == 'ar';
      Future<void> expectScope(int count) async {
        final scope = await reveal('strategy-ledger-closed-scope');
        expect(tester.widget<Text>(scope).data, ar
            ? 'الصفقات المطابقة: $count من 2 مؤكدة'
            : 'Matching trades: $count of 2 confirmed');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_subject(filterLanes, locale: locale, scale: 1.25,
        font: filterOutput == null || filterFonts == null ? null
            : ar ? 'DirectionArabic' : 'DirectionLatin',
      ));
      await tester.pumpAndSettle();
      expect(find.text('9.00'), findsWidgets);
      await tapFilter('strategy-view-2');
      await expectScope(2);
      await tapFilter('strategy-ledger-direction');
      await tapFilter('strategy-ledger-side-short');
      await expectScope(1);
      await tapFilter('strategy-ledger-filter-2');
      await expectScope(1);
      if (filterOutput != null) {
        final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_renderKey));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$filterOutput/TradeLab-LedgerFilter-$locale-Linux.png').writeAsBytesSync(
              bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }
      await tapFilter('strategy-ledger-filter-1');
      await expectScope(0);
      await tapFilter('strategy-ledger-direction');
      await tapFilter('strategy-ledger-side-long');
      await expectScope(1);
      await tester.enterText(await reveal('strategy-ledger-search'), 'No such order');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await expectScope(0);
      await tapFilter('strategy-ledger-reset-filters');
      await expectScope(2);

      Future<void> query(String text) async {
        await tester.enterText(await reveal('strategy-ledger-search'), text);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }
      Future<String> visibleQuery() async =>
          tester.widget<TextField>(await reveal('strategy-ledger-search')).controller!.text;

      await tapFilter('strategy-ledger-direction');
      await tapFilter('strategy-ledger-side-long');
      await tapFilter('strategy-ledger-filter-1');
      await query('L');
      await expectScope(1);
      final detail = await revealKey(
        const ValueKey(('strategy-ledger-detail', true, 1)),
      );
      await tester.tap(detail);
      await tester.pumpAndSettle();

      await tapFilter('strategy-ledger-kind-1');
      expect(await visibleQuery(), isEmpty, reason: 'Closed query is not a fill filter');
      await tapFilter('strategy-ledger-filter-2');
      await query('No such fill');
      await tapFilter('strategy-ledger-kind-0');
      expect(await visibleQuery(), 'L');
      await expectScope(1);
      // Expanded original row survived the ordinary switch.
      final trace = await revealKey(const ValueKey(('strategy-ledger-trace', 1)));
      await tester.tap(trace);
      await tester.pumpAndSettle();
      final traceCount = await reveal('strategy-ledger-trace-count');
      expect(tester.widget<Text>(traceCount).data, ar
          ? 'التنفيذات المرشحة المعروضة: 2'
          : 'Candidate fills shown: 2');
      await tapFilter('strategy-ledger-return');
      expect(await visibleQuery(), 'L');
      await expectScope(1);
      await tapFilter('strategy-ledger-kind-1');
      expect(await visibleQuery(), 'No such fill');
      final side = await reveal('strategy-ledger-filter-2');
      expect(tester.widget<PreviewAction>(find.descendant(
        of: side, matching: find.byType(PreviewAction),
      )).selected, isTrue);
      final none = await reveal('strategy-ledger-empty');
      expect(find.descendant(of: none, matching: find.text(
        ar ? 'لا توجد نتائج لهذا الفلتر.' : 'No results match this filter.',
      )), findsOneWidget);
      await tapFilter('strategy-ledger-kind-0');
      await expectScope(1);

      await tapFilter('strategy-ledger-reset-filters');
      await expectScope(2);
      await tapFilter('strategy-ledger-exit-days');
      await tester.enterText(await reveal('strategy-exit-days-from'),
          ar ? '٢٠٢٥-١٢-٠١' : '2025-12-01');
      await tester.enterText(await reveal('strategy-exit-days-through'), '2025-11-31');
      await tapFilter('strategy-exit-days-apply');
      expect(await reveal('strategy-exit-days-invalid'), findsOneWidget);
      await tester.enterText(await reveal('strategy-exit-days-through'),
          ar ? '۲۰۲۵-۱۲-۰۱' : '2025-12-01');
      await tapFilter('strategy-exit-days-apply');
      await expectScope(1);
      expect(tester.widget<Text>(await reveal('strategy-ledger-exit-days-active')).data,
          contains('2025-12-01'));
      await tapFilter('strategy-ledger-direction');
      await tapFilter('strategy-ledger-side-short');
      await expectScope(0);
      await tapFilter('strategy-ledger-kind-1');
      expect(find.byKey(const ValueKey('strategy-ledger-exit-days')), findsNothing);
      await tapFilter('strategy-ledger-kind-0');
      await expectScope(0);

      // Modal dismissal must not replace the committed date filter.
      await tapFilter('strategy-ledger-exit-days');
      await tester.enterText(await reveal('strategy-exit-days-from'), '2025-12-02');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await expectScope(0);
      // Reset clears both the UTC date scope and direction together.
      await tapFilter('strategy-ledger-reset-filters');
      await expectScope(2);
      expect(find.byKey(const ValueKey('strategy-ledger-exit-days-active')), findsNothing);

      await tapFilter('strategy-view-0');
      expect(find.text('9.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  }, skip: !hasNative);

  testWidgets('native confirmed receipts show monthly Sharpe and Sortino only for complete UTC months',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = (await tester.runAsync(() => PineRuntimeService.start(
      directJsonWire: true,
      bridgePath: env['TRADELAB_PINE_BRIDGE']!,
      pythonHome: env['TRADELAB_PY_HOME']!,
      modulesPath: env['TRADELAB_PINE_MODULES']!,
    )))!;
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final holding = PineWorkspaceScript(
      id: 'monthly-witness', title: 'Monthly witness', kind: PineLaneKind.strategy,
      source: '''//@version=6
strategy("Monthly witness", initial_capital=1000, process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
''',
    );
    const day = Duration.millisecondsPerDay;
    final first = DateTime.utc(2025, 12, 31).millisecondsSinceEpoch;
    final feb = DateTime.utc(2026, 2).millisecondsSinceEpoch;
    final mar = DateTime.utc(2026, 3).millisecondsSinceEpoch;
    final bars = [
      for (var stamp = first; stamp <= mar; stamp += day)
        PineChartCandle(
          TradeCandle(100, 210, 89, stamp + day == feb ? 200 : stamp + day == mar ? 90 : 100, sourceVolume: 3),
          stamp, stamp + day,
        ),
    ];
    Future<List<PineWorkspaceLane>> run(int? prefix) async =>
        (await tester.runAsync(() => manager.evaluate(
          workspace: PineWorkspaceSnapshot([holding]),
          symbol: 'TEST:PAIR', timeframe: '1D', candles: bars,
          mode: prefix == null ? PineMode.historical : PineMode.replay,
          cursorExclusive: prefix,
        )))!;

    const button = Key('strategy-monthly-risk');
    Future<void> show(List<PineWorkspaceLane> lanes) async {
      expect(lanes.single.error, isNull);
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('monthly-risk-capture'),
        child: _subject(lanes, font: riskPicture != null && riskFont != null
            ? 'MonthlyRiskEvidence' : null),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(button), 150);
      await tester.tap(find.byKey(button));
      await tester.pumpAndSettle();
    }

    await show(await run(null));
    expect(find.byKey(const Key('strategy-monthly-sharpe')), findsOneWidget);
    expect(find.byKey(const Key('strategy-monthly-sortino')), findsOneWidget);
    expect(find.text('2026-01-01 — 2026-03-01 UTC'), findsOneWidget);
    expect(find.text('-0.0167'), findsOneWidget);
    expect(find.text('-0.0232'), findsOneWidget);
    if (riskPicture != null) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('monthly-risk-capture')),
      );
      final png = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      });
      File(riskPicture).writeAsBytesSync(
        png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    }
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    await show(await run(40));
    expect(find.byKey(const Key('strategy-monthly-sharpe')), findsNothing);
    expect(find.textContaining('Two consecutive complete UTC months'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !hasNative);

  testWidgets('localized empty results do not imply zero trades', (
    tester,
  ) async {
    await tester.pumpWidget(_subject(const [], locale: 'ar'));
    await tester.pumpAndSettle();
    expect(find.text('مختبر الاستراتيجية'), findsOneWidget);
    expect(
      find.text('لا توجد استراتيجية مُشغّلة على هذا الشارت.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('strategy-view-0')), findsNothing);

    await tester.pumpWidget(
      _subject([PineWorkspaceLane(_paper, error: 'internal')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Strategy Tester'), findsOneWidget);
    expect(
      find.text('No confirmed simulation results to show.'),
      findsOneWidget,
    );
    expect(find.text('internal'), findsNothing);
    expect(find.byKey(const ValueKey('strategy-view-0')), findsNothing);
  });

  testWidgets(
    'strategy selection opens a separate sheet and updates the panel',
    (tester) async {
      final second = PineWorkspaceScript(
        id: 'second-strategy',
        title: 'Second paper strategy',
        kind: PineLaneKind.strategy,
        source: _paper.source,
      );
      await tester.pumpWidget(
        _subject([
          PineWorkspaceLane(_paper, error: 'not run'),
          PineWorkspaceLane(second, error: 'not run'),
        ]),
      );
      final picker = find.byKey(const ValueKey('strategy-lane-picker'));
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text('Choose strategy'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey(('strategy-lane-option', 'second-strategy'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose strategy'), findsNothing);
      expect(
        find.descendant(
          of: picker,
          matching: find.text('Second paper strategy'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('native trade trace excludes unrelated same-candle fills at 240dp', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(240, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = (await tester.runAsync(() => PineRuntimeService.start(
      directJsonWire: true,
      bridgePath: env['TRADELAB_PINE_BRIDGE']!,
      pythonHome: env['TRADELAB_PY_HOME']!,
      modulesPath: env['TRADELAB_PINE_MODULES']!,
    )))!;
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final script = PineWorkspaceScript(
      id: 'same-candle-trace',
      title: 'Same candle trace',
      kind: PineLaneKind.strategy,
      source: '''
//@version=6
strategy("Same candle trace", pyramiding=2)
if bar_index == 0
    strategy.entry("L", strategy.long, qty=1)
if bar_index == 1
    strategy.entry("Other", strategy.long, qty=1)
if bar_index == 2
    strategy.close("L", immediately=true)
''',
    );
    final bars = [
      for (var i = 0; i < 4; i++)
        PineChartCandle(
          TradeCandle(100.0 + i, 102.0 + i, 99.0 + i, 101.0 + i, sourceVolume: 10),
          1700000040000 + i * 60000,
          1700000040000 + (i + 1) * 60000,
        ),
    ];
    final lanes = (await tester.runAsync(() => manager.evaluate(
      workspace: PineWorkspaceSnapshot([script]),
      symbol: 'TEST:PAIR',
      timeframe: '1',
      candles: bars,
      mode: PineMode.historical,
    )))!;
    expect(lanes.single.error, isNull);
    final run = lanes.single.run!;
    expect(run.result.sourceSha256, sha256.convert(utf8.encode(script.source)).toString());
    expect(run.matchesInputs(script.inputs), isTrue);
    verifyPreview34BrokerPrefix(run.result, run.revealed);
    final report = PineStrategyReport.fromResult(run.result)!;
    expect(report.closed, hasLength(1));
    expect(report.fills.map((fill) => (fill['order_id'], fill['filled_bar'])),
      [('L', 1), ('Other', 2), ('L', 2)]);

    Future<void> tapKey<T>(T key, {bool activate = true}) async {
      final target = find.byKey(ValueKey<T>(key));
      if (target.evaluate().isEmpty) {
        final ledger = find.byType(ListView);
        expect(ledger, findsOneWidget);
        final verticalViewport = find.descendant(
          of: ledger,
          matching: find.byWidgetPredicate(
            (widget) => widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        );
        expect(verticalViewport, findsOneWidget);
        final position = tester.state<ScrollableState>(verticalViewport).position;
        // Seek a lazily disposed earlier control using real, bounded gestures.
        // One large fling misses top after taller multi-line fallback content.
        for (var attempts = 0;
            attempts < 20 && target.evaluate().isEmpty && position.extentBefore > 1;
            attempts++) {
          final origin = tester.getRect(ledger).topCenter + const Offset(0, 20);
          await tester.dragFrom(origin, const Offset(0, 180));
          await tester.pumpAndSettle();
        }
        if (target.evaluate().isEmpty) {
          expect(position.extentBefore, lessThanOrEqualTo(1),
            reason: 'Start below-viewport seek from the top: $key');
          await tester.scrollUntilVisible(
            target, 140, scrollable: verticalViewport,
          );
        }
      }
      await tester.ensureVisible(target);
      // The zero-duration scroll has updated the position, not the render
      // coordinates. A frame is required before checking an actual touch.
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget, reason: 'touch target $key');
      if (activate) {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
    }

    final evidence = env['TRADELAB_FILL_TRACE_EVIDENCE'];
    final fontDirectory = env['TRADELAB_FILL_TRACE_FONTS'];
    if (evidence != null && fontDirectory != null) {
      for (final (family, file) in [
        ('DirectionArabic', 'NotoSansArabic-Regular.ttf'),
        ('DirectionLatin', 'NotoSans-Regular.ttf'),
      ]) {
        final font = FontLoader(family)..addFont(Future.value(
          ByteData.sublistView(File('$fontDirectory/$file').readAsBytesSync()),
        ));
        await font.load();
      }
    }
    final semantics = tester.ensureSemantics();
    void assertRails(String prefix, List<String> labels, int selected) {
      for (var i = 0; i < labels.length; i++) {
        final control = find.byKey(ValueKey('$prefix-$i'));
        final size = tester.getSize(control);
        final bounds = tester.getRect(control);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(240));
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: control, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse,
          reason: 'Visible caption, even in compact layout: ${labels[i]}');
        for (final word in RegExp(r'\S+').allMatches(paragraph.text.toPlainText())) {
          final boxes = paragraph.getBoxesForSelection(TextSelection(
            baseOffset: word.start, extentOffset: word.end,
          ));
          expect(boxes.map((box) => box.top.round()).toSet(), hasLength(1),
            reason: 'Keep the whole word ${word.group(0)} on one line');
        }
        final node = tester.getSemantics(
          find.descendant(of: control, matching: find.bySemanticsLabel(labels[i])),
        ).getSemanticsData();
        expect(node.label, labels[i]);
        expect(node.hasAction(ui.SemanticsAction.tap), isTrue);
        expect(node.flagsCollection.isSelected.toBoolOrNull(), i == selected);
      }
    }

    try {
      for (final locale in ['en', 'ar']) {
        final ar = locale == 'ar';
        final viewNames = ar
            ? ['نظرة عامة', 'حقوق الحساب', 'الصفقات والتنفيذات']
            : ['Overview', 'Equity', 'Trades & fills'];
        final ledgerNames = ar
            ? ['الصفقات المغلقة', 'تنفيذات الأوامر', 'العمولات']
            : ['Closed trades', 'Order fills', 'Fees'];
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_subject(lanes, locale: locale, scale: 1.25,
          font: evidence == null || fontDirectory == null ? null
              : locale == 'ar' ? 'DirectionArabic' : 'DirectionLatin',
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'render Strategy Tester ($locale)');
        expect(find.byKey(const ValueKey('strategy-view-2')), findsOneWidget,
          reason: 'show the verified ledger rail ($locale)');
        assertRails('strategy-view', viewNames, 0);
        await tapKey('strategy-view-2');
        assertRails('strategy-view', viewNames, 2);
        assertRails('strategy-ledger-kind', ledgerNames, 0);
        await tapKey('strategy-ledger-kind-2');
        assertRails('strategy-ledger-kind', ledgerNames, 2);
        await tapKey('strategy-ledger-kind-0');
        await tapKey(('strategy-ledger-detail', true, 1));
        await tapKey(('strategy-ledger-trace', 1));
        assertRails('strategy-ledger-kind', ledgerNames, 1);
        final traceNames = ar
            ? ['التنفيذات المرشحة', 'كل التنفيذات']
            : ['Candidate fills', 'Both candles'];
        assertRails('strategy-ledger-trace-scope', traceNames, 0);
        final traceCount = find.byKey(const ValueKey('strategy-ledger-trace-count'));
        expect(tester.widget<Text>(traceCount).data,
          locale == 'ar' ? 'التنفيذات المرشحة المعروضة: 2' : 'Candidate fills shown: 2');

        expect(find.textContaining('#2  Other'), findsNothing);
        if (evidence != null) {
          final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_renderKey));
          await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: 1);
            try {
              final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
              File('$evidence/TradeLab-FillTrace-$locale-Linux.png').writeAsBytesSync(
                bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
              );
            } finally {
              image.dispose();
            }
          });
        }
        await tapKey('strategy-ledger-trace-scope-1');
        assertRails('strategy-ledger-trace-scope', traceNames, 1);
        expect(tester.widget<Text>(traceCount).data,
          locale == 'ar' ? 'التنفيذات المعروضة من الشمعتين: 3' : 'Fills shown from both candles: 3');

        await tapKey(('strategy-ledger-detail', false, 2));
        expect(find.textContaining('#2  Other'), findsOneWidget);
        expect(find.textContaining(locale == 'ar'
            ? 'مرحلة التنفيذ المسجلة:' : 'Recorded fill phase:'), findsOneWidget);
        await tapKey('strategy-ledger-trace-scope-0');
        expect(find.textContaining('#2  Other'), findsNothing);
        await tapKey('strategy-ledger-return');
        assertRails('strategy-ledger-kind', ledgerNames, 0);
        await tapKey(('strategy-ledger-detail', true, 1), activate: false);
        expect(find.textContaining(ar
            ? 'افتتاح شمعة الدخول بتوقيت UTC:' : 'Entry candle open UTC:'),
          findsOneWidget, reason: 'The previous trade stays expanded on return');
        expect(tester.takeException(), isNull);
      }
    } finally {
      semantics.dispose();
    }
  }, skip: !hasNative);

  testWidgets('validated native strategy separates report views and rewinds', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = (await tester.runAsync(
      () => PineRuntimeService.start(
        directJsonWire: true,
        bridgePath: env['TRADELAB_PINE_BRIDGE']!,
        pythonHome: env['TRADELAB_PY_HOME']!,
        modulesPath: env['TRADELAB_PINE_MODULES']!,
      ),
    ))!;
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final bars = [
      for (var i = 0; i < 4; i++)
        PineChartCandle(
          TradeCandle(
            100.0 + i,
            102.0 + i,
            99.0 + i,
            101.0 + i,
            sourceVolume: 10,
          ),
          1700000000000 + (i == 3 ? 10 : i) * 60000,
          1700000000000 + (i == 3 ? 11 : i + 1) * 60000,
        ),
    ];
    Future<List<PineWorkspaceLane>> run({int? prefix}) async =>
        (await tester.runAsync(
          () => manager.evaluate(
            workspace: PineWorkspaceSnapshot([_paper]),
            symbol: 'TEST:PAIR',
            timeframe: '1',
            candles: bars,
            mode: prefix == null ? PineMode.historical : PineMode.replay,
            cursorExclusive: prefix,
          ),
        ))!;

    final lanes = await run();
    expect(lanes.single.error, isNull);
    final nativeRun = lanes.single.run!;
    final closedMetrics = PineStrategyReport.fromResult(nativeRun.result)!
        .closeMetrics;
    expect(closedMetrics.winRatePercent, 100);
    expect(closedMetrics.netProfitFactor, isNull);
    final fills = preview34ConfirmedFills(lanes, nativeRun.revealed);
    expect(fills, hasLength(2));
    expect(fills.first.kind, PineConfirmedFillKind.buyEntry);
    expect(fills.last.kind, PineConfirmedFillKind.exit);
    expect(
      fills.every(
        (fill) => identical(fill.candle, nativeRun.revealed[fill.bar]),
      ),
      isTrue,
    );
    expect(preview34ConfirmedFills(lanes, bars.take(2).toList()), isEmpty);
    final replacement = [...nativeRun.revealed];
    final last = replacement.last;
    replacement[replacement.length - 1] = PineChartCandle(
      last.candle,
      last.openUtcMs,
      last.closeUtcMs,
    );
    expect(preview34ConfirmedFills(lanes, replacement), isEmpty);
    expect(
      () => verifyPreview34BrokerPrefix(nativeRun.result, nativeRun.revealed),
      returnsNormally,
    );
    expect(
      () =>
          verifyPreview34BrokerPrefix(nativeRun.result, bars.take(2).toList()),
      throwsFormatException,
    );
    // Native receipt → actual modal control → exact existing viewport.
    // Refusal keeps the currently mounted chart/cursor untouched.
    final chartFocus = ValueNotifier<PineChartCandle?>(null);
    final evidence = env['TRADELAB_TRADE_FOCUS_EVIDENCE'];
    const stage = ValueKey('trade-focus-capture');
    if (evidence != null) {
      final fonts = env['TRADELAB_TRADE_FOCUS_FONTS']!;
      for (final (family, file) in [
        ('TradeFocusLatin', 'NotoSans-Regular.ttf'),
        ('TradeFocusArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        final data = File('$fonts/$file').readAsBytesSync();
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
    }
    Future<void> capture(String tag) async {
      if (evidence == null) return;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(stage));
      await tester.runAsync(() async {
        final frame = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
          File('$evidence/TradeLab-Trade-Candle-$tag-Linux.png').writeAsBytesSync(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
        } finally {
          frame.dispose();
        }
      });
    }
    final initialSize = tester.view.physicalSize;
    final initialRatio = tester.view.devicePixelRatio;
    addTearDown(chartFocus.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(240, 660);
    for (final language in ['en', 'ar']) {
      var accepted = false;
      Preview34TradeCandleFocus? result;
      final chart = find.byType(PineWorkspaceChart);
      final crosshair = find.byKey(const ValueKey('pine-witness-crosshair'));
      ({int index, double price})? inspected() =>
          (tester.widget<CustomPaint>(crosshair).painter as dynamic)
              .inspection.value;
      await tester.pumpWidget(RepaintBoundary(
        key: stage,
        child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: evidence == null ? null : ThemeData(
          fontFamily: language == 'ar' ? 'TradeFocusArabic' : 'TradeFocusLatin',
          fontFamilyFallback: const ['TradeFocusLatin', 'TradeFocusArabic'],
        ),
        locale: Locale(language),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.25),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  key: const ValueKey('open-trade-focus-witness'),
                  onPressed: () async {
                    result = await showPreview34StrategyResults(
                      context,
                      lanes,
                      canLocateTradeCandle: (focus) =>
                          accepted && identical(focus.lane, lanes.single) &&
                          nativeRun.revealed.any((row) => identical(row, focus.candle)),
                    );
                    if (result case final chosen?) {
                      chartFocus.value = chosen.candle;
                      chartFocus.value = null;
                    }
                  },
                  child: const Text('Tester'),
                ),
                Expanded(
                  child: PineWorkspaceChart(
                    key: ValueKey(language),
                    lanes: lanes,
                    historicalCandles: nativeRun.revealed,
                    fillAvailableSpace: true,
                    navigationWitness: true,
                    drawingWitness: true,
                    fullWitnessLabel: 'TEST:PAIR · 1',
                    chartCandleFocus: chartFocus,
                  ),
                ),
              ],
            ),
          ),
        ),
      )));
      await tester.pumpAndSettle();
      final before = tester.state(chart);
      Future<void> see(Finder target) async {
        if (target.evaluate().isEmpty) {
          final scroll = find.descendant(
            of: find.byType(Preview34StrategyResults),
            matching: find.byWidgetPredicate((widget) =>
              widget is Scrollable && widget.axisDirection == AxisDirection.down),
          );
          expect(scroll, findsOneWidget);
          await tester.scrollUntilVisible(target, 120, scrollable: scroll);
        }
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
      }

      Future<void> openTrade() async {
        await tester.tap(find.byKey(const ValueKey('open-trade-focus-witness')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('strategy-view-2')));
        await tester.pumpAndSettle();
        final detail = find.byKey(const ValueKey(('strategy-ledger-detail', true, 1)));
        await see(detail);
        await tester.tap(detail);
        await tester.pumpAndSettle();
      }

      for (final (field, index) in [('entry_bar', 0), ('exit_bar', 2)]) {
        await openTrade();
        final control = find.byKey(ValueKey(('strategy-focus-candle', field, 1)));
        await see(control);
        expect(control.hitTestable(), findsOneWidget);
        expect(tester.getSize(control).height, greaterThanOrEqualTo(44));
        final buttonText = language == 'ar'
            ? field == 'entry_bar' ? 'تحديد الدخول' : 'تحديد الخروج'
            : field == 'entry_bar' ? 'Locate entry' : 'Locate exit';
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: control, matching: find.text(buttonText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        if (field == 'entry_bar') {
          await tester.tap(control);
          await tester.pumpAndSettle();
          expect(inspected(), isNull);
          expect(find.byType(Preview34StrategyResults), findsOneWidget);
          final notice = find.text(language == 'ar'
            ? 'لم تعد هذه الشمعة متاحة على الشارت الحالي. أعد فتح التقرير من الشارت.'
            : 'This candle is no longer available on the current chart. Reopen the report from the chart.');
          await see(notice);
          expect(notice.hitTestable(), findsOneWidget);
          accepted = true;
          await see(control);
        }
        if (language == 'ar' && field == 'exit_bar') await capture('ar-ledger');
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(find.byType(Preview34StrategyResults), findsNothing);
        expect(result!.candle, same(nativeRun.revealed[index]));
        expect(inspected(), (index: index, price: nativeRun.revealed[index].candle.close));
        if (language == 'ar' && field == 'exit_bar') await capture('ar-exit');
        expect(tester.state(chart), same(before));
        expect(tester.takeException(), isNull);
      }
    }
    const paneKey = ValueKey('strategy-equity-close-comparison');
    const pinKey = ValueKey('strategy-equity-set-reference');
    final equityGraph = find.byKey(const ValueKey('strategy-equity-gesture'));
    final referenceMarker = find.byKey(const ValueKey('strategy-equity-marker'));
    final comparisonPng = env['TRADELAB_EQUITY_CLOSE_COMPARE_EVIDENCE'];
    final compareFonts = env['TRADELAB_EQUITY_CLOSE_COMPARE_FONTS'];
    if (comparisonPng != null && compareFonts != null) {
      await tester.pumpWidget(const SizedBox.shrink());
      for (final (family, file) in [
        ('DirectionArabic', 'NotoSansArabic-Regular.ttf'),
        ('DirectionLatin', 'NotoSans-Regular.ttf'),
      ]) {
        final bytes = File('$compareFonts/$file').readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    for (final language in ['en', 'ar']) {
      final ar = language == 'ar';
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_subject(lanes, locale: language, scale: 1.25,
          font: comparisonPng == null || compareFonts == null
              ? null : ar ? 'DirectionArabic' : 'DirectionLatin'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('strategy-view-1')));
      await tester.pumpAndSettle();

      Future<void> show(Finder item) async {
        if (item.evaluate().isEmpty) {
          final scroll = find.descendant(
            of: find.byType(Preview34StrategyResults),
            matching: find.byWidgetPredicate((widget) =>
              widget is Scrollable && widget.axisDirection == AxisDirection.down),
          );
          expect(scroll, findsOneWidget);
          tester.state<ScrollableState>(scroll).position.jumpTo(0);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(item, 100, scrollable: scroll);
        }
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
      }

      expect(nativeRun.result.cursor['mode'], 'historical');
      await show(equityGraph);
      expect(equityGraph.hitTestable(), findsOneWidget);
      final firstMarker = tester.getRect(equityGraph);
      final firstX = firstMarker.left + 10;
      await tester.tapAt(Offset(firstX, firstMarker.center.dy));
      await tester.pumpAndSettle();
      expect((tester.widget<CustomPaint>(referenceMarker).painter as dynamic).selected, 0);
      final pin = find.byKey(pinKey);
      await show(pin);
      expect(tester.getSize(pin).height, greaterThanOrEqualTo(44));
      await tester.tap(pin);
      await tester.pumpAndSettle();
      final compare = find.byKey(paneKey);
      await show(compare);
      expect(find.text(ar ? 'اختر إغلاقًا آخر للمقارنة.' : 'Select another close to compare.'),
          findsOneWidget);

      // The graph may be unmounted above this long compact report.
      final vertical = find.descendant(
        of: find.byType(Preview34StrategyResults),
        matching: find.byWidgetPredicate((widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down),
      );
      tester.state<ScrollableState>(vertical).position.jumpTo(0);
      await tester.pumpAndSettle();
      await show(equityGraph);
      final visible = tester.getRect(equityGraph);
      await tester.tapAt(Offset(visible.right - 10, visible.center.dy));
      await tester.pumpAndSettle();
      expect((tester.widget<CustomPaint>(referenceMarker).painter as dynamic).reference, 0);
      expect((tester.widget<CustomPaint>(referenceMarker).painter as dynamic).selected, 3);
      final delta = find.byKey(const ValueKey('strategy-equity-close-delta-equity'));
      await show(delta);
      expect(find.descendant(of: delta, matching: find.text('2')), findsOneWidget);
      expect(tester.takeException(), isNull);

      if (comparisonPng != null) {
        final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_renderKey));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$comparisonPng/Strategy-Equity-Compare-$language-Linux.png')
                .writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      final clear = find.byKey(const ValueKey('strategy-equity-clear-reference'));
      await show(clear);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(compare, findsNothing);
      expect(clear, findsNothing);
      tester.state<ScrollableState>(vertical).position.jumpTo(0);
      await tester.pumpAndSettle();
      await show(equityGraph);
      expect((tester.widget<CustomPaint>(referenceMarker).painter as dynamic).reference, isNull);
    }
    tester.view.physicalSize = initialSize;
    tester.view.devicePixelRatio = initialRatio;
    await tester.pumpWidget(_subject(lanes));
    await tester.pumpAndSettle();
    final summaryTab = find.byKey(const ValueKey('strategy-view-0'));
    await tester.ensureVisible(summaryTab);
    await tester.tap(summaryTab);
    await tester.pumpAndSettle();
    expect(find.text('Realized net profit'), findsOneWidget);
    final replacedScript = PineWorkspaceScript(
      id: _paper.id,
      title: _paper.title,
      kind: _paper.kind,
      source: '${_paper.source}\n// edited source with the same candle scope',
    );
    await tester.pumpWidget(
      _subject([PineWorkspaceLane(replacedScript, run: nativeRun)]),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('No confirmed simulation results to show.'),
      findsOneWidget,
    );
    expect(find.text('Realized net profit'), findsNothing);
    await tester.pumpWidget(_subject(lanes));
    await tester.pumpAndSettle();
    expect(find.text('Lowest equity'), findsOneWidget);
    expect(find.text('Highest equity'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byKey(const ValueKey('strategy-equity-trace')), findsNothing);
    final baseline = env['TRADELAB_STAGE50_TESTER_BASELINE'] == '1';
    for (final key in ['strategy-equity-trace', 'strategy-ledger-kind-1']) {
      expect(
        find.byKey(ValueKey(key), skipOffstage: false),
        baseline ? findsOneWidget : findsNothing,
      );
    }

    if ((env['TRADELAB_STAGE50_TESTER_RENDER'] != null ||
        env['TRADELAB_LEDGER_COPY_EVIDENCE'] != null) &&
        env['TRADELAB_STAGE50_TESTER_FONT'] != null) {
      final font = FontLoader('Stage50Evidence')..addFont(Future.value(
        ByteData.sublistView(File(env['TRADELAB_STAGE50_TESTER_FONT']!).readAsBytesSync()),
      ));
      await font.load();
    }
    if (env['TRADELAB_STAGE50_TESTER_RENDER'] case final out?) {
      tester.view.physicalSize = const Size(248, 650);
      for (final language in ['ar', 'en']) {
        await tester.pumpWidget(_subject(lanes, locale: language));
        await tester.pumpAndSettle();
        final trades = tester.getRect(
          find.byKey(const ValueKey('strategy-view-2')),
        );
        final visible = trades.left >= 0 && trades.right <= 248;
        if (!baseline) expect(visible, isTrue);
        print(
          'STAGE50 tester ${language} trade_tab_visible=${visible} range=${trades.left},${trades.right}',
        );
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_renderKey),
        );
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            Directory(out).createSync(recursive: true);
            File('$out/tester-$language.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }
      tester.view.physicalSize = const Size(360, 680);
      await tester.pumpWidget(_subject(lanes));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const ValueKey('strategy-view-1')));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed closes: 4'), findsOneWidget);
    final trace = find.byKey(const ValueKey('strategy-equity-trace'));
    int pathBuilds() => preview34EquityPathBuildCount(
      tester
          .widget<CustomPaint>(
            find.descendant(of: trace, matching: find.byType(CustomPaint)),
          )
          .painter,
    );
    final initialPaths = pathBuilds();
    expect(initialPaths, 1);
    final marker = find.byKey(const ValueKey('strategy-equity-marker'));
    expect(marker, findsOneWidget); // Empty, retained compositor layer.
    final sample = find.byKey(const ValueKey('strategy-equity-sample'));
    expect(sample, findsNothing);
    // A touch in the gap chooses the nearest recorded close by UTC time.
    // It must not interpolate a return or divide the gap into bar slots.
    final graph = find.byKey(const ValueKey('strategy-equity-gesture'));
    await tester.tapAt(tester.getCenter(graph));
    await tester.pumpAndSettle();
    expect(marker, findsOneWidget);
    expect(pathBuilds(), initialPaths);
    final inspected = PineStrategyReport.fromResult(nativeRun.result)!
        .equity[2];
    String utc(int ms) => DateTime.fromMillisecondsSinceEpoch(
      ms,
      isUtc: true,
    ).toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', ' UTC');
    expect(
      find.descendant(
        of: sample,
        matching: find.text(utc(inspected.timeUtcMs)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sample, matching: find.text(inspected.equity)),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('strategy-equity-next')));
    await tester.pumpAndSettle();
    expect(pathBuilds(), initialPaths);
    final latest = PineStrategyReport.fromResult(nativeRun.result)!.equity.last;
    expect(
      find.descendant(of: sample, matching: find.text(utc(latest.timeUtcMs))),
      findsOneWidget,
    );

    final drawdownMode = find.byKey(const ValueKey('strategy-curve-1'));
    await tester.ensureVisible(drawdownMode);
    await tester.pumpAndSettle();
    expect(drawdownMode.hitTestable(), findsOneWidget);
    await tester.tap(drawdownMode);
    await tester.pumpAndSettle();
    expect(find.text('Drawdown from observed peak'), findsOneWidget);
    expect(
      find.descendant(of: sample, matching: find.text('0.00')),
      findsOneWidget,
    );
    final equityMode = find.byKey(const ValueKey('strategy-curve-0'));
    await tester.tap(equityMode);
    await tester.pumpAndSettle();
    expect(pathBuilds(), initialPaths);
    expect(
      find.descendant(of: sample, matching: find.text(utc(latest.timeUtcMs))),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('strategy-view-2')));
    await tester.pumpAndSettle();
    expect(find.text('1–1 / 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strategy-ledger-filter-2')));
    await tester.pumpAndSettle();
    expect(find.text('No results match this filter.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strategy-ledger-filter-1')));
    await tester.pumpAndSettle();
    expect(find.text('1–1 / 1'), findsOneWidget);
    final tradeDetail = find.byKey(
      const ValueKey(('strategy-ledger-detail', true, 1)),
    );
    await tester.ensureVisible(tradeDetail);
    await tester.pumpAndSettle();
    expect(tradeDetail.hitTestable(), findsOneWidget);
    await tester.tap(tradeDetail);
    await tester.pumpAndSettle();
    expect(find.textContaining('Entry candle open UTC:'), findsOneWidget);
    expect(find.textContaining('Exit candle open UTC:'), findsOneWidget);
    if (!baseline) {
      final trace = find.byKey(const ValueKey(('strategy-ledger-trace', 1)));
      await tester.ensureVisible(trace);
      await tester.pumpAndSettle();
      expect(trace.hitTestable(), findsOneWidget);
      await tester.tap(trace);
      await tester.pumpAndSettle();
      expect(find.textContaining('The ledger does not prove allocation.'), findsOneWidget);
      expect(find.text('1–2 / 2'), findsOneWidget);
      final allCandleFills = find.byKey(
        const ValueKey('strategy-ledger-trace-scope-1'),
      );
      await tester.ensureVisible(allCandleFills);
      await tester.pumpAndSettle();
      expect(allCandleFills.hitTestable(), findsOneWidget);
      await tester.tap(allCandleFills);
      await tester.pumpAndSettle();
      expect(find.textContaining('Other orders may share those candles.'), findsOneWidget);
      expect(find.text('1–2 / 2'), findsOneWidget);
      final onlyCandidates = find.byKey(
        const ValueKey('strategy-ledger-trace-scope-0'),
      );
      await tester.ensureVisible(onlyCandidates);
      await tester.pumpAndSettle();
      expect(onlyCandidates.hitTestable(), findsOneWidget);
      await tester.tap(onlyCandidates);
      await tester.pumpAndSettle();
      expect(find.textContaining('The ledger does not prove allocation.'), findsOneWidget);
      if (env['TRADELAB_TESTER_LEDGER_EVIDENCE'] case final path?) {
        final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_renderKey));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File(path).writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      expect(find.byKey(const ValueKey('strategy-ledger-search')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('strategy-ledger-return')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Entry candle open UTC:'), findsOneWidget);
      final search = find.byKey(const ValueKey('strategy-ledger-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, 'no such [id]');
      await tester.pumpAndSettle();
      expect(find.text('No results match this filter.'), findsOneWidget);
      expect(tradeDetail, findsNothing);
      expect(tester.widget<EditableText>(find.descendant(
        of: search, matching: find.byType(EditableText))).focusNode.hasFocus, isTrue);
      await tester.enterText(search, 'l');
      await tester.pumpAndSettle();
      expect(find.text('1–1 / 1'), findsOneWidget, reason:'Literal order ID case folds');
      await tester.tap(find.byKey(const ValueKey('strategy-ledger-search-clear')));
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('strategy-ledger-kind-1')));
    await tester.pumpAndSettle();
    expect(find.text('1–2 / 2'), findsOneWidget);
    final fillDetail = find.byKey(
      const ValueKey(('strategy-ledger-detail', false, 2)),
    );
    await tester.ensureVisible(fillDetail);
    await tester.pumpAndSettle();
    expect(fillDetail.hitTestable(), findsOneWidget);
    await tester.tap(fillDetail);
    await tester.pumpAndSettle();
    expect(find.textContaining('Recorded fill phase:'), findsOneWidget);
    if (!baseline) {
      final oldest = find.byKey(const ValueKey('strategy-ledger-order-1'));
      await tester.ensureVisible(oldest);
      await tester.pumpAndSettle();
      expect(oldest.hitTestable(), findsOneWidget);
      await tester.tap(oldest);
      await tester.pumpAndSettle();
      expect(find.textContaining('Recorded fill phase:'), findsNothing);
      final early = find.byKey(
        const ValueKey(('strategy-ledger-detail', false, 1)),
      );
      expect(
        tester.getTopLeft(early).dy,
        lessThan(tester.getTopLeft(fillDetail).dy),
      );
    }
    final buyOnly = find.byKey(const ValueKey('strategy-ledger-filter-1'));
    await tester.ensureVisible(buyOnly);
    await tester.pumpAndSettle();
    expect(buyOnly.hitTestable(), findsOneWidget);
    await tester.tap(buyOnly);
    await tester.pumpAndSettle();
    expect(find.text('1–1 / 1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey(('strategy-ledger-detail', false, 1))),
      findsOneWidget,
    );
    expect(fillDetail, findsNothing);
    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final copy = find.byKey(const ValueKey('strategy-ledger-copy-page'));
    expect(clipboard, isNull);
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    if (env['TRADELAB_LEDGER_COPY_EVIDENCE'] case final path?) {
      final render = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_renderKey),
      );
      await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: 1);
        try {
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File(path).writeAsBytesSync(bytes.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(clipboard, startsWith('fill_no,order_id,side,action,fill_candle_open_utc,'));
    final copied = clipboard!.trimRight().split('\r\n');
    expect(copied, hasLength(2));
    expect(copied.last, startsWith('1,"L","buy","entry",'));
    expect(copied.last, contains('2023-11-14T22:13:20.000Z'));
    expect(copied.last, isNot(contains('"sell"')));
    expect(find.text('This page was copied to the clipboard.'), findsOneWidget);

    final rewound = await run(prefix: 2);
    expect(rewound.single.error, isNull);
    final rewindRun = rewound.single.run!;
    final rewoundMetrics = PineStrategyReport.fromResult(rewindRun.result)!
        .closeMetrics;
    expect(rewoundMetrics.winRatePercent, isNull);
    expect(rewoundMetrics.netProfitFactor, isNull);
    final rewindFills = preview34ConfirmedFills(rewound, rewindRun.revealed);
    expect(rewindFills.every((fill) => fill.bar < 2), isTrue);
    expect(
      rewindFills.any((fill) => fill.kind == PineConfirmedFillKind.exit),
      isFalse,
    );
    await tester.pumpWidget(_subject(rewound));
    await tester.pumpAndSettle();
    expect(find.text('No closed trades in this range.'), findsOneWidget);
    expect(find.text('1–2 / 2'), findsNothing);
    expect(find.textContaining('Recorded fill phase:'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('strategy-view-1')));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed closes: 2'), findsOneWidget);
    expect(marker, findsOneWidget); // Empty, retained compositor layer.
    expect(sample, findsNothing);
    await tester.tap(find.byKey(const ValueKey('strategy-equity-next')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sample, matching: find.text(utc(latest.timeUtcMs))),
      findsNothing,
    );
    expect(find.byKey(pinKey), findsNothing);
    expect(find.byKey(paneKey), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !hasNative);

  testWidgets(
    'owner-only scope and typed input binding fence same-source stale receipts',
    (tester) async {
      final service = (await tester.runAsync(
        () => PineRuntimeService.start(
          directJsonWire: true,
          bridgePath: env['TRADELAB_PINE_BRIDGE']!,
          pythonHome: env['TRADELAB_PY_HOME']!,
          modulesPath: env['TRADELAB_PINE_MODULES']!,
        ),
      ))!;
      final manager = PineWorkspaceManager(service);
      addTearDown(service.close);
      addTearDown(manager.close);

      const minute = 60000;
      PineBar peer(int first) => PineBar(
        openUtcMs: first * minute,
        closeUtcMs: (first + 2) * minute,
        open: 111,
        high: 112,
        low: 110,
        close: 111,
        volume: 1,
      );
      final bars = List<PineChartCandle>.unmodifiable([
        for (var i = 0; i < 300; i++)
          PineChartCandle(
            TradeCandle(
              100 + i.toDouble(),
              102 + i.toDouble(),
              99 + i.toDouble(),
              101 + i.toDouble(),
              sourceVolume: 2,
            ),
            i * minute,
            (i + 1) * minute,
          ),
      ]);
      final script = PineWorkspaceScript(
        id: 'ahv10',
        title: 'Synthetic owner-input strategy',
        kind: PineLaneKind.strategy,
        inputs: const {'Quantity': 2},
        source: """
//@version=6
strategy("Synthetic typed inputs", process_orders_on_close=true)
amount = input.int(1, "Quantity")
sealed = request.security("TEST:PEER", "2", close)
if bar_index == 2 and sealed == 111
    strategy.entry("L", strategy.long, qty=amount)
if bar_index == 4
    strategy.close("L")
plot(sealed)
""",
      );
      final feeds = [
        PineFeed(
          symbol: 'TEST:PEER',
          timeframe: '2',
          bars: [peer(0), peer(260)],
        ),
        PineFeed(symbol: 'TEST:LATE', timeframe: '2', bars: [peer(280)]),
      ];
      PreviewFixture fixture(PineWorkspaceScript source) => PreviewFixture(
        'Public synthetic',
        'TEST:OWNER',
        '1',
        bars,
        feeds,
        source,
      );
      final local = fixture(script);
      expect(local.previewFeeds.single.bars, hasLength(1));
      final lanes = (await tester.runAsync(
        () => manager.evaluate(
          workspace: PineWorkspaceSnapshot([script]),
          symbol: local.symbol,
          timeframe: local.timeframe,
          candles: local.previewCandles,
          feeds: local.previewFeeds,
          ownerCoverage: local.ownerCoverage,
        ),
      ))!;
      final run = lanes.single.run!;
      expect(isCompletedPrivatePreview(local, lanes), true);
      expect(
        isCompletedPrivatePreview(fixture(script), lanes),
        false,
        reason: 'Equal source and candles do not authorize a replaced companion envelope',
      );
      expect(run.matchesInputs(const {'Quantity': 2}), true);
      expect(run.matchesInputs(const {'Quantity': 2.0}), false);
      final report = PineStrategyReport.fromResult(run.result)!;
      expect(report.fills.first['quantity'], '2');

      await tester.pumpWidget(_subject(lanes));
      await tester.pumpAndSettle();
      expect(
        find.text('Local preview · 256 of 300 confirmed closes'),
        findsOneWidget,
      );
      expect(find.text('Companion candles admitted: 1 of 3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('strategy-view-2')));
      await tester.pumpAndSettle();
      expect(find.text('1–1 / 1'), findsOneWidget);

      final stale = PineWorkspaceScript(
        id: script.id,
        title: script.title,
        kind: script.kind,
        source: script.source,
        inputs: const {'Quantity': 3},
      );
      final wrongLane = PineWorkspaceLane(stale, run: run);
      expect(
        preview34ConfirmedFills([wrongLane], local.previewCandles),
        isEmpty,
      );
      await tester.pumpWidget(_subject([wrongLane]));
      await tester.pumpAndSettle();
      expect(
        find.text('No confirmed simulation results to show.'),
        findsOneWidget,
      );
      expect(find.text('1–1 / 1'), findsNothing);
      expect(
        find.text('Local preview · 256 of 300 confirmed closes'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
    skip: !hasNative,
  );
}
