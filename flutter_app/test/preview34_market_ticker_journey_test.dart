import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

import 'preview34_spot_ticker_feed_test.dart' show tick;

class _TestSocket implements PreviewTickerSocket {
  final input = StreamController<Object?>.broadcast(sync: true);
  bool retired = false;
  @override
  Stream<Object?> get messages => input.stream;
  @override
  Future<void> close() async {
    retired = true;
    await input.close();
  }
}

Finder by(String value) => find.byKey(ValueKey(value));

void main() {
  for (final lang in ['ar', 'en']) {
    testWidgets(
        '$lang Markets live quote replaces REST snapshot and obeys provider pause',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const catalog = [
        TradeSymbol('BTCUSDT', 'Bitcoin / USDT', InstrumentKind.crypto,
            TradeSource.binance,
            spotCatalogAdmitted: true),
        TradeSymbol('ETHUSDT', 'Ether / USDT', InstrumentKind.crypto,
            TradeSource.binance,
            spotCatalogAdmitted: true),
        TradeSymbol('SOLUSDT', 'Solana / USDT', InstrumentKind.crypto,
            TradeSource.binance,
            spotCatalogAdmitted: true),
      ];
      final opened = <Set<String>>[];
      final sockets = <_TestSocket>[];
      final snapshots = <String>[];
      final initialUtc = DateTime.now().millisecondsSinceEpoch - 3000;
      var deny = false;
      final render = Platform.environment['TRADELAB_SPOT_STREAM_RENDER'];
      final boundary = GlobalKey();
      if (render != null) {
        await tester.runAsync(() async {
          for (final (alias, path) in [
            (
              'TickerArabic',
              '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf'
            ),
            ('TickerLatin', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
          ]) {
            await (FontLoader(alias)
                  ..addFont(Future.value(
                    ByteData.sublistView(File(path).readAsBytesSync()),
                  )))
                .load();
          }
        });
      }
      Future<void> capture(String name) async {
        if (render == null) return;
        await tester.runAsync(() async {
          final target = boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await target.toImage();
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/$lang-$name.png').writeAsBytesSync(data.buffer
                .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      final ar = lang == 'ar';
      await tester.pumpWidget(RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: render == null
                  ? null
                  : ar
                      ? 'TickerArabic'
                      : 'TickerLatin',
              fontFamilyFallback:
                  render == null ? null : ['TickerLatin', 'TickerArabic']),
          home: Preview34Shell(
            dark: ar,
            onDark: (_) {},
            locale: Locale(lang),
            onLocale: (_) {},
            marketRefreshEnabled: true,
            marketTickerEnabled: true,
            spotCatalogLoader: () async => catalog,
            statsLoader: (code) async {
              snapshots.add(code);
              return PreviewMarketStat(
                  code,
                  switch (code) { 'BTCUSDT' => 90, 'ETHUSDT' => 88, _ => 89 },
                  code == 'ETHUSDT' ? -1.25 : 1.25,
                  initialUtc);
            },
            tickerOpener: (plan, _) async {
              opened.add(plan.symbols.keys.toSet());
              if (deny) {
                throw const PreviewSpotFailure(
                    PreviewSpotFailureKind.rateLimit);
              }
              final socket = _TestSocket();
              sockets.add(socket);
              return socket;
            },
            marketLoader: (symbol, frame) async => PreviewFixture(
                '',
                'BINANCE:${symbol.code}',
                '5',
                [
                  for (var i = 0; i < 20; i++)
                    PineChartCandle(
                        const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                        1764547200000 + i * 300000,
                        1764547200000 + (i + 1) * 300000)
                ],
                const [],
                null),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      await tester.tap(by('preview34-tab-3'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pumpAndSettle();
      expect(opened.single, {'BTCUSDT', 'ETHUSDT', 'SOLUSDT'});
      final price = by('preview34-markets-price-SOLUSDT');
      expect(tester.widget<Text>(price).data, '89.0');
      final health = by('preview34-spot-health');
      final first = sockets.single;
      final n = DateTime.now().millisecondsSinceEpoch + 20;
      first.input.add(tick('BTCUSDT', n, close: '94.125'));
      first.input.add(tick('ETHUSDT', n, close: '89.65'));
      first.input.add(tick('SOLUSDT', n, close: '93.75'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(price).data, '93.75');
      expect(tester.widget<Text>(by('preview34-markets-turnover-SOLUSDT')).data,
          '937.50000000');
      expect(tester.widget<Text>(health).data,
          contains(ar ? 'متصل' : 'price stream connected'));
      await capture('stream');

      deny = true;
      await tester.enterText(find.byType(TextField).first, 'BINANCE:SOLUSDT');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pumpAndSettle();
      expect(first.retired, isTrue);
      expect(opened.last, {'SOLUSDT'});
      expect(opened, hasLength(2));
      expect(tester.widget<Text>(health).data,
          contains(ar ? 'يحدّ الطلبات' : 'is limiting requests'));
      expect(tester.widget<Text>(price).data, '93.75',
          reason: 'Provider block cannot overwrite a newer verified quote');
      await capture('provider-pause');
      final shouldNotRequest = snapshots.length;
      await tester.pump(const Duration(seconds: 31));
      expect(snapshots.length, shouldNotRequest);
      await tester.tap(by('preview34-tab-0'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 360));
      expect(opened, hasLength(2));
      expect(snapshots.length, shouldNotRequest);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  for (final scenario in ['restore', 'navigation', 'new provider refusal']) {
    testWidgets('manual retry waits for retired REST: $scenario', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const codes = ['BTCUSDT', 'ETHUSDT'];
      final pending = {
        for (final code in codes) code: Completer<PreviewMarketStat>(),
      };
      final retiredHandshake = Completer<PreviewTickerSocket>();
      final freshSocket = _TestSocket();
      final requests = <String>[];
      final admissions = <Set<String>>[];
      final utc = DateTime.now().millisecondsSinceEpoch - 3000;
      final boundary = GlobalKey();
      final render = scenario == 'restore'
          ? Platform.environment['TRADELAB_MARKETS_RETRY_RENDER']
          : null;
      if (render != null) {
        await tester.runAsync(() async {
          await (FontLoader('MarketRetryEvidence')..addFont(
                Future.value(
                  ByteData.sublistView(
                    File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
                        .readAsBytesSync(),
                  ),
                ),
              ))
              .load();
        });
      }
      Future<void> capture(String state) async {
        if (render == null) return;
        await tester.runAsync(() async {
          final target =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await target.toImage();
          try {
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            File('$render/markets-retry-$state.png').writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: preview34Theme(
              Brightness.light,
              fontFamily: render == null ? null : 'MarketRetryEvidence',
            ),
            home: Preview34Shell(
              dark: false,
              onDark: (_) {},
              locale: const Locale('en'),
              onLocale: (_) {},
              marketRefreshEnabled: true,
              marketTickerEnabled: true,
              statsLoader: (code) async {
                requests.add(code);
                return requests.length > 2 && requests.length <= 4
                    ? pending[code]!.future
                    : PreviewMarketStat(
                        code,
                        requests.length <= 2 ? 90 : 95,
                        1,
                        utc,
                      );
              },
              spotCatalogLoader: () async => [
                for (final code in codes)
                  TradeSymbol(
                    code,
                    code,
                    InstrumentKind.crypto,
                    TradeSource.binance,
                    spotCatalogAdmitted: true,
                  ),
              ],
              tickerOpener: (plan, _) async {
                admissions.add(plan.symbols.keys.toSet());
                return admissions.length == 1
                    ? retiredHandshake.future
                    : freshSocket;
              },
              marketLoader: (symbol, frame) async => PreviewFixture(
                '',
                'BINANCE:${symbol.code}',
                '5',
                const [],
                const [],
                null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(by('preview34-tab-3'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(admissions, hasLength(1));
      expect(requests, unorderedEquals(codes));

      // Hold the periodic REST snapshot while the already-owned WSS handshake
      // reports a provider pause. The click must not launch parallel requests.
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(requests, hasLength(4));
      retiredHandshake.completeError(
        const PreviewSpotFailure(PreviewSpotFailureKind.rateLimit),
      );
      await tester.pumpAndSettle();
      final health = by('preview34-spot-health');
      expect(
        tester.widget<Text>(health).data,
        contains('is limiting requests'),
      );
      await capture('paused');
      final refresh = by('preview34-markets-refresh');
      expect(refresh.hitTestable(), findsOneWidget);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(requests, hasLength(4));
      expect(admissions, hasLength(1));

      expect(tester.widget<Text>(health).data, contains('Refreshing'));
      if (scenario == 'navigation') {
        await tester.tap(by('preview34-tab-2'));
        await tester.pumpAndSettle();
      }

      // Old price would appear newer than the first snapshot, but its retired
      // request must not publish into the newly requested market cycle.
      for (final code in codes) {
        if (scenario == 'new provider refusal' && code == 'ETHUSDT') {
          pending[code]!.completeError(
            const PreviewSpotFailure(PreviewSpotFailureKind.access),
          );
        } else {
          pending[code]!.complete(PreviewMarketStat(code, 91, 1, utc + 1));
        }
      }
      await tester.pumpAndSettle();
      if (scenario != 'restore') {
        await tester.pump(const Duration(seconds: 31));
        expect(requests, hasLength(4));
        expect(admissions, hasLength(1));
        if (scenario == 'new provider refusal') {
          expect(
            tester.widget<Text>(health).data,
            contains('did not allow access'),
          );
          expect(
            tester.widget<Text>(health).data,
            isNot(contains('Refreshing')),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
        return;
      }
      expect(requests, hasLength(6));
      expect(admissions, hasLength(2));
      expect(admissions.last, unorderedEquals(codes));
      freshSocket.input.add(
        tick(
          'BTCUSDT',
          DateTime.now().millisecondsSinceEpoch + 20,
          close: '96.75',
        ),
      );
      await tester.pump(const Duration(milliseconds: 510));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(by('preview34-markets-price-BTCUSDT')).data,
        '96.75',
      );
      expect(
        tester.widget<Text>(health).data,
        contains('price stream connected'),
      );
      await capture('restored');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'Watchlist publishes the same qualified feed and retires it in background',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final sockets = <_TestSocket>[];
    var restCalls = 0;
    final requested = <Set<String>>[];
    var now = DateTime.utc(2025, 1, 1, 12).millisecondsSinceEpoch;
    final origin = now - 3000;
    await tester.pumpWidget(MaterialApp(
      home: Preview34Shell(
        dark: false,
        onDark: (_) {},
        locale: const Locale('en'),
        onLocale: (_) {},
        marketRefreshEnabled: true,
        marketTickerEnabled: true,
        marketClock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        statsLoader: (code) async {
          restCalls++;
          return PreviewMarketStat(code, 89, 1, origin);
        },
        tickerOpener: (plan, _) async {
          requested.add(plan.symbols.keys.toSet());
          final socket = _TestSocket();
          sockets.add(socket);
          return socket;
        },
        marketLoader: (symbol, frame) async => PreviewFixture(
            '',
            'BINANCE:${symbol.code}',
            '5',
            [
              for (var i = 0; i < 20; i++)
                PineChartCandle(
                    const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                    1764547200000 + i * 300000,
                    1764547200000 + (i + 1) * 300000)
            ],
            const [],
            null),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-tab-0'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    expect(sockets, hasLength(1));
    expect(requested.single, {'BTCUSDT', 'ETHUSDT'});
    final health = by('preview34-spot-health');
    final row = find.descendant(
        of: by('preview34-price-BTCUSDT'), matching: find.byType(Text));
    expect(tester.widget<Text>(row).data, '89.00');
    sockets.first.input.add(tick(
        'BTCUSDT', now + 20,
        close: '93.75'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(row).data, '93.75');
    expect(
        tester.widget<Text>(health).data, contains('price stream connected'));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    now += 31000;
    await tester.pump(const Duration(seconds: 31));
    expect(sockets.first.retired, isTrue);
    expect(sockets, hasLength(1));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    for (var wait = 0; wait < 6 && sockets.length < 2; wait++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(sockets, hasLength(2),
        reason:
            'REST calls: $restCalls; health: ${tester.widget<Text>(health).data}');
    expect(requested.last, {'BTCUSDT', 'ETHUSDT'});
    expect(tester.widget<Text>(row).data, '89.00',
        reason: 'Use an admitted REST snapshot, not the retired live quote');
    expect(tester.widget<Text>(health).data, isNot(contains('price stream connected')));
    sockets.last.input.add(tick('BTCUSDT', now, close: '95.00'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(row).data, '95.00');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
