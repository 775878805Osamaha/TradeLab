import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const _captureKey = Key('quant-capture');
Finder _key(String name) => find.byKey(Key(name));
const _t0 = 1764547200000;

PreviewFixture _load(TradeSymbol symbol, String interval, Map? market) {
  final minutes = interval == '15m' ? 15 : 5;
  final step = minutes * 60000;
  final rows = market?['series'][symbol.code] as List?;
  double value(List row, int i) => double.parse(row[i] as String);
  return PreviewFixture(
      '',
      'BINANCE:${symbol.code}',
      '$minutes',
      [
        if (rows != null)
          for (final row in rows)
            PineChartCandle(
                TradeCandle(
                    value(row, 2), value(row, 3), value(row, 4), value(row, 5),
                    sourceVolume: value(row, 6)),
                row[0],
                row[1])
        else
          for (var i = 0; i < 24; i++)
            PineChartCandle(
                TradeCandle(
                    60 + i.toDouble(),
                    70 + i.toDouble(),
                    50 + i.toDouble(),
                    60 +
                        i.toDouble() +
                        (i.isEven == (symbol.code == 'BTCUSDT') ? 1 : -1),
                    sourceVolume: 1),
                _t0 + i * step,
                _t0 + (i + 1) * step),
      ],
      const [],
      null);
}

void main() {
  final folder = Platform.environment['TRADELAB_QUANT_EVIDENCE'];
  final receipts = <String, Map>{};
  for (final frame in ['5m', '15m']) {
    final path = Platform.environment['TRADELAB_QUANT_RECEIPT_$frame'];
    if (path == null) continue;
    final market = jsonDecode(File(path).readAsStringSync()) as Map;
    if (market['provider'] != 'Binance Spot' || market['interval'] != frame) {
      throw const FormatException('Unexpected public archive witness');
    }
    receipts[frame] = market;
  }
  if (folder != null) {
    setUpAll(() async {
      for (final (name, filename) in [
        ('QuantLatin', 'NotoSans-Regular.ttf'),
        ('QuantArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        final source = File('/usr/share/fonts/truetype/noto/$filename');
        await (FontLoader(name)
              ..addFont(
                  Future.value(ByteData.sublistView(source.readAsBytesSync()))))
            .load();
      }
    });
  }
  test(
      'session summaries reject malformed/unqualified records, duplicates and overflow',
      () {
    final lab = PreviewQuantWorkspace();
    addTearDown(lab.dispose);
    PreviewQuantWindow window(String interval, int offset,
            {double? correlation = 0}) =>
        PreviewQuantWindow(
            interval: interval,
            firstClose: _t0 + offset * 300000,
            lastClose: _t0 + (offset + 7) * 300000,
            samples: 7,
            btc: 0.01,
            eth: -0.02,
            correlation: correlation);
    expect(lab.add(window('1m', 0)), PreviewQuantAdd.invalid);
    expect(lab.add(window('5m', 0, correlation: 2)), PreviewQuantAdd.invalid);
    final a = window('5m', 0);
    expect(lab.add(a), PreviewQuantAdd.added);
    expect(lab.add(a), PreviewQuantAdd.existing);
    expect(lab.add(window('5m', 1)), PreviewQuantAdd.added);
    expect(lab.add(window('5m', 2)), PreviewQuantAdd.full);
    lab.remove(a.id);
    expect(lab.add(window('5m', 2)), PreviewQuantAdd.added);
    expect(lab.windows, hasLength(2));
  });

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale overview reports actual counts; diagnostics are opt-in',
        (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final lab = PreviewQuantWorkspace();
      addTearDown(lab.dispose);
      await t.pumpWidget(MaterialApp(
        locale: Locale(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Preview34QuantWorkspaceScreen(workspace: lab),
      ));
      await t.pumpAndSettle();
      final count = _key('preview-quant-session-count');
      final saved = _key('preview-quant-saved-count');
      expect(t.widget<Text>(count).data, '0');
      expect(t.widget<Text>(saved).data, '0');
      final dashboard = _key('preview-quant-open-dashboard');
      await t.ensureVisible(dashboard);
      await t.tap(dashboard);
      await t.pumpAndSettle();
      expect(_key('quant-timeline-heading'), findsOneWidget);
      expect(_key('quant-intent-paste'), findsNothing);
      final dashboardBar = find.byType(AppBar).hitTestable();
      expect(dashboardBar, findsOneWidget);
      final localizations =
          MaterialLocalizations.of(t.element(dashboardBar));
      final back = find.byTooltip(localizations.backButtonTooltip).hitTestable();
      expect(back, findsOneWidget);
      await t.tap(back);
      await t.pumpAndSettle();
      expect(dashboard.hitTestable(), findsOneWidget);
      final diagnostics = _key('preview-quant-diagnostics');
      final receipt = _key('preview-quant-open-intent-receipt');
      expect(receipt, findsNothing);
      expect(lab.add(const PreviewQuantWindow(
        interval: '5m', firstClose: _t0, lastClose: _t0 + 7 * 300000,
        samples: 7, btc: .01, eth: -.02, correlation: .5,
      )), PreviewQuantAdd.added);
      await t.pumpAndSettle();
      expect(t.widget<Text>(count).data, '1');
      expect(t.widget<Text>(saved).data, '0');
      await t.ensureVisible(diagnostics);
      await t.tap(diagnostics);
      await t.pumpAndSettle();
      await t.ensureVisible(receipt);
      expect(receipt, findsOneWidget);
      await t.tap(receipt);
      await t.pumpAndSettle();
      expect(receipt, findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets(
        '$locale 240dp 1.25 scale: save two actual Compare windows then inspect and remove',
        (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(240, 780);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final calls = <String>[];
      await t.pumpWidget(RepaintBoundary(
          key: _captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
                locale == 'ar' ? Brightness.dark : Brightness.light,
                fontFamily: folder == null
                    ? null
                    : (locale == 'ar' ? 'QuantArabic' : 'QuantLatin'),
                fontFamilyFallback: folder == null
                    ? null
                    : const ['QuantLatin', 'QuantArabic']),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.25)),
                child: child!),
            home: Preview34Shell(
              dark: locale == 'ar',
              onDark: (_) {},
              locale: Locale(locale),
              onLocale: (_) {},
              statsLoader: (_) async => throw StateError('No live quotes'),
              marketLoader: (symbol, interval) async {
                calls.add('${symbol.code}:$interval');
                return _load(symbol, interval, receipts[interval]);
              },
            ),
          )));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final control = _key(label);
        final scrollParent = switch (label) {
          'preview-compare-confirm' => 'preview-compare-setup',
          'preview-compare-save-research' => 'preview-compare-research-panel',
          _ when label.startsWith('preview-quant-remove-') ||
              label.startsWith('preview-quant-select-') ||
              label == 'preview-quant-compare' =>
            'preview-quant-scroll',
          _ => null,
        };
        if (scrollParent != null && control.hitTestable().evaluate().isEmpty) {
          final area = _key(scrollParent);
          final scrollable =
              find.descendant(of: area, matching: find.byType(Scrollable));
          if (control.evaluate().isNotEmpty) {
            await t.ensureVisible(control);
          } else {
            await t.scrollUntilVisible(control, 140, scrollable: scrollable);
          }
          await t.pumpAndSettle();
          if (control.hitTestable().evaluate().isEmpty) {
            await t.drag(area, const Offset(0, -150));
            await t.pumpAndSettle();
          }
        }
        expect(control.hitTestable(), findsOneWidget, reason: label);
        await t.tap(control);
        await t.pumpAndSettle();
      }

      Future<void> settings() async {
        await tap('preview34-tab-2');
        final entry = _key('preview34-quant-research-settings');
        expect(entry, findsOneWidget);
        final control =
            find.descendant(of: entry, matching: find.byType(PreviewTapRegion));
        expect(control.hitTestable(), findsOneWidget);
        await t.tap(control);
        await t.pumpAndSettle();
      }

      await settings();
      final empty = _key('preview-quant-empty');
      await t.scrollUntilVisible(empty, 140,
          scrollable: find.descendant(
            of: _key('preview-quant-scroll'),
            matching: find.byType(Scrollable),
          ));
      expect(empty.hitTestable(), findsOneWidget);
      await tap('preview-quant-back');
      await tap('preview34-tab-1');

      Future<void> addWindow() async {
        await tap('preview34-chart-more');
        await tap('preview34-compare-option');
        await tap('preview-compare-confirm');
        expect(t.widget<Row>(_key('preview-compare-time-ruler')).children,
            hasLength(2));
        await tap('preview-compare-research');
        await tap('preview-compare-save-research');
        expect(
            find.text(locale == 'ar'
                ? 'أُضيفت لهذه الجلسة.'
                : 'Added for this session.'),
            findsOneWidget);
        await tap('preview-compare-save-research');
        expect(
            find.text(locale == 'ar'
                ? 'هذه النافذة موجودة.'
                : 'This window is already added.'),
            findsOneWidget);
        await tap('preview-compare-research-back');
        await tap('preview-compare-back');
      }

      await addWindow();
      await tap('preview34-interval');
      await tap('preview34-interval-option-15m');
      await addWindow();

      final before = List.of(calls);
      await settings();
      await tap('preview-quant-compare');
      expect(find.text('Binance Spot · 5m'), findsOneWidget);
      expect(find.text('Binance Spot · 15m'), findsOneWidget);
      if (receipts['5m'] != null) expect(find.text('0.8930'), findsOneWidget);
      if (folder != null) {
        t.view.physicalSize = const Size(320, 1120);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final boundary =
              t.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
          final image = await boundary.toImage();
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/TradeLab-Quant-Workspace-$locale-Linux.png')
                .writeAsBytesSync(png.buffer
                    .asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      final sessionScroll = find.descendant(
        of: _key('preview-quant-scroll'),
        matching: find.byType(Scrollable),
      );
      final position = t.state<ScrollableState>(sessionScroll).position;
      position.jumpTo(position.minScrollExtent);
      await t.pumpAndSettle();
      await tap('preview-quant-select-1');
      expect(find.text('Binance Spot · 5m'), findsNothing);
      expect(find.text('Binance Spot · 15m'), findsOneWidget);
      final receipt = receipts['15m'];
      if (receipt != null) expect(find.text('0.9073'), findsOneWidget);
      final first = (receipt?['startUtcMs'] as int? ?? _t0) + 900000;
      final last = receipt?['endUtcMs'] as int? ?? _t0 + 24 * 900000;
      await tap('preview-quant-remove-15m-$first-$last');
      expect(find.text('Binance Spot · 5m'), findsOneWidget);
      expect(find.text('Binance Spot · 15m'), findsNothing);
      expect(calls, before,
          reason:
              'Opening, comparing and removing saved records uses no market call.');
      expect(t.takeException(), isNull);
    });
  }
}
