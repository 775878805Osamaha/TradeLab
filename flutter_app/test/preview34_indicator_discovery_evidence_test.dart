import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
  File('$directory/$file.png').writeAsBytesSync(bytes!);
}

void main() {
  final baseline =
      Platform.environment['TRADELAB_STAGE46_EXPECT_BASELINE'] == '1';
  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
      'Indicator discovery stays usable above keyboard (${locale.languageCode})',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 440);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final inset = ValueNotifier<double>(0);
        final symbols = ValueNotifier<TradeSymbol?>(null);
        addTearDown(inset.dispose);
        addTearDown(symbols.dispose);
        final session = _RecordingSession();
        final prefix = 'indicators-${locale.languageCode}';
        final font = Platform.environment['TRADELAB_STAGE46_INDICATOR_FONT'];
        if (font != null) {
          for (final (family, path) in [
            ('sans-serif', font),
            ('IndicatorUI', font),
            ('MaterialIcons', Platform.environment['TRADELAB_STAGE46_ICONS']!),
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
              theme: font == null ? null : ThemeData(fontFamily: 'IndicatorUI'),
              debugShowCheckedModeBanner: false,
              locale: locale,
              supportedLocales: const [Locale('en'), Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => ValueListenableBuilder<double>(
                valueListenable: inset,
                builder: (context, height, _) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    viewInsets: EdgeInsets.only(bottom: height),
                    textScaler: const TextScaler.linear(1.4),
                  ),
                  child: child!,
                ),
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
        await tester.tap(keyed('preview34-indicator-library'));
        await tester.pumpAndSettle();
        inset.value = 160;
        await tester.pumpAndSettle();
        final search = find.byType(TextField);
        expect(search, findsOneWidget);
        final start = tester.getTopLeft(search).dy;
        // Scroll the catalog, rather than dragging the input or moving the sheet.
        await tester.dragFrom(const Offset(100, 251), const Offset(0, -230));
        await tester.pumpAndSettle();
        final finish = tester.getTopLeft(search).dy;
        debugPrint('stage46 $prefix: search top moved from $start to $finish');
        await _capture(tester, '$prefix-scrolled');
        if (baseline) {
          expect(finish, lessThan(start - 5));
          return;
        }
        expect(finish, closeTo(start, .01));
        expect(finish, inInclusiveRange(0, 150));
        expect(keyed('preview34-indicator-results-count'), findsOneWidget);
        final query = locale.languageCode == 'ar' ? 'المُتوسّط الأُسّي' : 'EMA';
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(keyed('preview34-indicator-ema'), findsOneWidget);
        expect(keyed('preview34-indicator-rsi'), findsNothing);
        inset.value = 0;
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final length = keyed('preview34-indicator-input-Length');
        expect(length, findsOneWidget);
        final apply = keyed('preview34-indicator-add');
        await tester.enterText(length, '251');
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(length).decoration?.errorText,
          isNotNull,
        );
        final reset = keyed('preview34-indicator-reset');
        await tester.ensureVisible(reset);
        await tester.tap(reset);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(length).controller?.text, '20');
        expect(tester.widget<TextField>(length).decoration?.errorText, isNull);
        final price = keyed('indicator-price-source');
        await tester.ensureVisible(price);
        await tester.pumpAndSettle();
        await tester.tap(price);
        await tester.pumpAndSettle();
        final typical = find.text(locale.languageCode == 'ar' ? 'السعر النموذجي' : 'HLC3');
        await tester.ensureVisible(typical);
        await tester.pumpAndSettle();
        await tester.tap(typical);
        await tester.pumpAndSettle();
        final formula = keyed('indicator-source-formula');
        await tester.ensureVisible(formula);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(formula).data, 'HLC3 = (H + L + C) / 3');
        final resetText = find.descendant(of: reset,
            matching: find.text(locale.languageCode == 'ar' ? 'إعادة ضبط' : 'Reset'));
        expect(tester.renderObject<RenderParagraph>(resetText).didExceedMaxLines, isFalse);
        final label = keyed('selected-indicator-price');
        final paragraph = tester.renderObject<RenderParagraph>(label);
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(tester.widget<Text>(label).data,
            locale.languageCode == 'ar' ? 'السعر النموذجي' : 'HLC3');
        expect(tester.getSize(price).height, greaterThanOrEqualTo(48));
        expect(tester.widget<TextField>(length).decoration!.helperText,
            '\u20661 – 250\u2069');
        await _capture(tester, '$prefix-settings');
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(session.saved.scripts.single.inputs, {'Length': 20});
        expect(session.saved.scripts.single.id, 'preview_builtin_ema');
        expect(session.saved.scripts.single.source, contains('ta.ema(hlc3, n)'));
        expect(keyed('preview34-canvas-area'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
