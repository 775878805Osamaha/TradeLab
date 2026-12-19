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
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

import 'support/quant_report_compare_cases.dart';

const _capture = Key('quant-saved-witness');
const _root = 1764547200000;
const _step = 300000;
Finder _key(String value) => find.byKey(Key(value));

void main() {
  registerQuantReportComparisonCases();
  final folder = Platform.environment['TRADELAB_QUANT_REPORT_EVIDENCE'];
  final path = Platform.environment['TRADELAB_QUANT_REPORT_PUBLIC_RECEIPT'];
  final receipt =
      path == null ? null : jsonDecode(File(path).readAsStringSync()) as Map;
  if (receipt != null &&
      (receipt['provider'] != 'Binance Spot' || receipt['interval'] != '5m')) {
    throw const FormatException('Unexpected public record');
  }
  if (folder != null) {
    setUpAll(() async {
      final iconFont = Platform.environment['TRADELAB_QUANT_REPORT_ICON_FONT'];
      if (iconFont != null) {
        final bytes = File(iconFont).readAsBytesSync();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
      for (final (family, filename) in [
        ('ReportLatin', 'NotoSans-Regular.ttf'),
        ('ReportArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        final bytes =
            File('/usr/share/fonts/truetype/noto/$filename').readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale 240dp/1.25: pin qualified report, restart app, inspect and delete',
        (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.physicalSize = const Size(240, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final opened = <String>[];
      Future<void> start() => t.pumpWidget(RepaintBoundary(
            key: _capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              supportedLocales: const [Locale('ar'), Locale('en')],
              locale: Locale(locale),
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: preview34Theme(
                  locale == 'ar' ? Brightness.dark : Brightness.light,
                  fontFamily: folder == null
                      ? null
                      : locale == 'ar'
                          ? 'ReportArabic'
                          : 'ReportLatin',
                  fontFamilyFallback: folder == null
                      ? null
                      : const ['ReportLatin', 'ReportArabic']),
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.25)),
                  child: child!),
              home: Preview34Shell(
                dark: locale == 'ar',
                locale: Locale(locale),
                onDark: (_) {},
                onLocale: (_) {},
                statsLoader: (_) =>
                    fail('Report navigation cannot request quotes'),
                marketLoader: (s, interval) async {
                  opened.add('${s.code}:$interval');
                  expect(s.source, TradeSource.binance);
                  expect(interval, '5m');
                  final candles = receipt?['series'][s.code] as List?;
                  double value(List row, int i) =>
                      double.parse(row[i] as String);
                  return PreviewFixture(
                      '',
                      'BINANCE:${s.code}',
                      '5',
                      [
                        if (candles != null)
                          for (final row in candles)
                            PineChartCandle(
                                TradeCandle(value(row, 2), value(row, 3),
                                    value(row, 4), value(row, 5),
                                    sourceVolume: value(row, 6)),
                                row[0],
                                row[1])
                        else
                          for (var i = 0; i < 24; i++)
                            PineChartCandle(
                                TradeCandle(
                                    60 + i.toDouble(),
                                    65 + i.toDouble(),
                                    55 + i.toDouble(),
                                    60 +
                                        i.toDouble() +
                                        (i.isEven == (s.code == 'BTCUSDT')
                                            ? 1
                                            : -1),
                                    sourceVolume: 1),
                                _root + i * _step,
                                _root + (i + 1) * _step),
                      ],
                      const [],
                      null);
                },
              ),
            ),
          ));
      Future<void> reveal(String name, String scrollKey) async {
        final target = _key(name);
        if (target.hitTestable().evaluate().isEmpty) {
          final area = _key(scrollKey);
          final scrollable =
              find.descendant(of: area, matching: find.byType(Scrollable));
          // The previous action can leave this lazy list below the next
          // target (pin is below Saved reports). Look from the leading edge
          // so downward discovery can also reach controls above the offset.
          if (target.evaluate().isEmpty) {
            final position = t.state<ScrollableState>(scrollable).position;
            position.jumpTo(position.minScrollExtent);
            await t.pumpAndSettle();
            await t.scrollUntilVisible(target, 140, scrollable: scrollable);
          } else {
            await t.ensureVisible(target);
          }
          await t.pumpAndSettle();
          if (target.hitTestable().evaluate().isEmpty) {
            await t.drag(area, const Offset(0, -130));
            await t.pumpAndSettle();
          }
        }
        expect(target.hitTestable(), findsOneWidget, reason: name);
      }

      Future<void> tap(String name, [String? scrollKey]) async {
        if (scrollKey != null) await reveal(name, scrollKey);
        final target = _key(name);
        expect(target.hitTestable(), findsOneWidget, reason: name);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      Future<void> lab() async {
        await tap('preview34-tab-2');
        final settings = find.descendant(
            of: _key('preview34-quant-research-settings'),
            matching: find.byType(PreviewTapRegion));
        expect(settings.hitTestable(), findsOneWidget);
        await t.tap(settings);
        await t.pumpAndSettle();
      }

      Future<void> restart() async {
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await start();
        await t.pumpAndSettle();
      }

      await start();
      await t.pumpAndSettle();
      await tap('preview34-chart-more');
      await tap('preview34-compare-option');
      await tap('preview-compare-confirm', 'preview-compare-setup');
      await tap('preview-compare-research');
      await tap(
          'preview-compare-save-research', 'preview-compare-research-panel');
      await tap('preview-compare-research-back');
      await tap('preview-compare-back');
      await lab();
      final first = (receipt?['startUtcMs'] as int? ?? _root) + _step;
      final last = receipt?['endUtcMs'] as int? ?? _root + 24 * _step;
      const suffixFrame = '5m';
      final suffix = '$suffixFrame-$first-$last';
      final entered = List.of(opened);
      await tap('preview-quant-pin-$suffix', 'preview-quant-scroll');
      expect(opened, entered);
      await tap('preview-quant-open-saved', 'preview-quant-scroll');
      expect(_key('preview-quant-report-$suffix'), findsOneWidget);
      await restart();

      await lab();
      await reveal('preview-quant-empty', 'preview-quant-scroll');
      expect(_key('preview-quant-empty').hitTestable(), findsOneWidget,
          reason: 'A report pin does not persist the session shelf.');
      await tap('preview-quant-open-saved', 'preview-quant-scroll');
      await tap('preview-quant-report-$suffix', 'preview-quant-saved-list');
      final scope = t.widget<Text>(_key('preview-quant-report-scope')).data!;
      if (receipt != null) {
        expect(scope, '2025-12-01 10:05 UTC\n2025-12-01 16:40 UTC');
        expect(t.widget<Text>(_key('preview-quant-report-correlation')).data,
            '0.8930');
      }
      expect(t.widget<Text>(_key('preview-quant-report-pinned')).data,
          endsWith('UTC'));

      if (folder != null) {
        t.view.physicalSize = const Size(320, 900);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final image = await t
              .renderObject<RenderRepaintBoundary>(find.byKey(_capture))
              .toImage();
          try {
            final record =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/TradeLab-Quant-Saved-$locale-Linux.png')
                .writeAsBytesSync(record.buffer
                    .asUint8List(record.offsetInBytes, record.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
        t.view.physicalSize = const Size(240, 720);
        await t.pumpAndSettle();
      }
      final readOnly = List.of(opened);
      await tap('preview-quant-report-delete', 'preview-quant-report-scroll');
      expect(_key('preview-quant-saved-empty'), findsOneWidget);
      expect(opened, readOnly);
      await restart();
      await lab();
      await tap('preview-quant-open-saved', 'preview-quant-scroll');
      expect(_key('preview-quant-saved-empty'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
