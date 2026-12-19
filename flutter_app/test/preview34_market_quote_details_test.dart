import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_quote_details.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';

const _now = 1764583200000;
const _symbol = TradeSymbol(
  'SOLUSDT',
  'Solana',
  InstrumentKind.crypto,
  TradeSource.binance,
  spotCatalogAdmitted: true,
);
const _unapproved = TradeSymbol(
  'SOLUSDT',
  'Solana',
  InstrumentKind.crypto,
  TradeSource.binance,
);
const _broker = TradeSymbol(
  'SOLUSDT',
  'Solana',
  InstrumentKind.crypto,
  TradeSource.ctrader,
  spotCatalogAdmitted: true,
);

PreviewMarketStat _ticker({String? bid, String? ask}) =>
    PreviewMarketStat.decode(
        _symbol.code,
        <String, dynamic>{
          'symbol': _symbol.code,
          'closeTime': _now,
          'openTime': _now - 86400000,
          'lastPrice': '123.45678900',
          'priceChangePercent': '-2.75',
          'openPrice': '126.94682600',
          'highPrice': '130.05000000',
          'lowPrice': '121.45000000',
          'volume': '10000.12345678',
          'quoteVolume': '1500027.69382910',
          'count': 532,
          if (bid != null) 'bidPrice': bid,
          if (ask != null) 'askPrice': ask,
        },
        _now,
        admission: _symbol);

Finder _key(String name) => find.byKey(ValueKey('preview34-quote-$name'));

void main() {
  final publicReceipt = Platform.environment['TRADELAB_QUOTE_PUBLIC_RECEIPT'];
  final render = Platform.environment['TRADELAB_QUOTE_PUBLIC_RENDER'];
  const root = Key('provider-quote-evidence');
  if (render != null) {
    setUpAll(() async {
      for (final (family, env) in [
        ('MarketEvidenceLatin', 'TRADELAB_QUOTE_LATIN_FONT'),
        ('MarketEvidenceArabic', 'TRADELAB_QUOTE_ARABIC_FONT'),
        ('MaterialIcons', 'TRADELAB_QUOTE_ICON_FONT'),
      ]) {
        final bytes = File(Platform.environment[env]!).readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale admitted public SOL snapshot renders book without time rebasing',
        (t) async {
      t.view.physicalSize = const Size(390, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final receipt = jsonDecode(File(publicReceipt!).readAsStringSync())
          as Map<String, dynamic>;
      final raw = receipt['response'] as Map<String, dynamic>;
      final symbol = PreviewSpotCatalog.decode(Uint8List.fromList(
        utf8.encode(jsonEncode(receipt['exchange'])),
      )).single;
      final sampledAt =
          (receipt['exchange'] as Map<String, dynamic>)['serverTime'] as int;
      final quote = PreviewMarketStat.decode(symbol.code, raw, sampledAt,
          admission: symbol);
      expect(symbol.code, 'SOLUSDT');
      expect(quote.book, isNotNull);
      await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(
            brightness: locale == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: render == null ? null : 'MarketEvidenceLatin',
            fontFamilyFallback:
                render == null ? null : const ['MarketEvidenceArabic'],
          ),
          home: Scaffold(
              body: SafeArea(
            child: SingleChildScrollView(
                child: Preview34QuoteDetails(
              symbol: symbol,
              admitted: quote,
              requestChart: () {},
            )),
          )),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.widget<SelectableText>(_key('bid')).data, raw['bidPrice']);
      expect(t.widget<SelectableText>(_key('ask')).data, raw['askPrice']);
      expect(t.widget<SelectableText>(_key('last')).data, raw['lastPrice']);
      expect(t.widget<SelectableText>(_key('base-volume')).data, raw['volume']);
      expect(t.widget<SelectableText>(_key('quote-volume')).data,
          raw['quoteVolume']);
      expect(t.takeException(), isNull);
      if (render != null) {
        final boundary =
            t.renderObject<RenderRepaintBoundary>(find.byKey(root));
        await t.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/TradeLab-SOLUSDT-provider-detail-$locale-Linux.png')
                .writeAsBytesSync(bytes.buffer
                    .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
    }, skip: publicReceipt == null);
  }

  test('quote details admit matching catalog Spot symbols only', () {
    expect(preview34CanInspectPublicQuote(_symbol), isTrue);
    expect(preview34CanInspectPublicQuote(_unapproved), isFalse);
    expect(preview34CanInspectPublicQuote(_broker), isFalse);
  });

  for (final locale in ['en', 'ar']) {
    testWidgets('compact $locale quote carries exact book and 24h values',
        (t) async {
      t.view.physicalSize = const Size(240, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var chartRequests = 0;
      final quote = _ticker(bid: '123.45000000', ask: '123.46000000');
      await t.pumpWidget(MaterialApp(
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.55)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Preview34QuoteDetails(
              symbol: _symbol,
              admitted: quote,
              requestChart: () => chartRequests++,
            ),
          ),
        ),
      ));
      expect(find.text('Binance Spot · SOLUSDT'), findsOneWidget);
      final chart = _key('open-chart');
      expect(chart.hitTestable(), findsOneWidget);
      await t.tap(chart);
      expect(chartRequests, 1);

      String? value(String key) {
        final w = t.widget<SelectableText>(_key(key));
        expect(w.textDirection, TextDirection.ltr);
        return w.data;
      }

      await t.ensureVisible(_key('spread'));
      await t.pumpAndSettle();
      expect(_key('spread').hitTestable(), findsOneWidget);
      expect(value('last'), '123.45678900');
      expect(value('change'), '-2.75%');
      expect(value('bid'), '123.45000000');
      expect(value('ask'), '123.46000000');
      expect(double.parse(value('spread')!), .01);
      expect(value('base-volume'), '10000.12345678');
      expect(value('quote-volume'), '1500027.69382910');
      expect(
          find.text(locale == 'ar' ? 'حجم الأصل · SOL' : 'Base volume · SOL'),
          findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('missing depth and provider error do not fabricate a book',
      (t) async {
    for (final entry in [
      (_ticker(bid: '123.45'), true),
      (_ticker(bid: '123.46', ask: '123.45'), true),
      (null, false),
    ]) {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Preview34QuoteDetails(
              symbol: _symbol,
              admitted: entry.$1,
              failure: const PreviewSpotFailure(PreviewSpotFailureKind.timeout),
            ),
          ),
        ),
      ));
      expect(_key('provider-error'), findsOneWidget);
      expect(_key('bid'), findsNothing);
      expect(_key('ask'), findsNothing);
      expect(_key('spread'), findsNothing);
      expect(
          _key(entry.$2 ? 'book-unavailable' : 'unavailable'), findsOneWidget);
    }
  });

  testWidgets('stale catalog price stays unavailable on a new detail route',
      (t) async {
    final quote = _ticker(bid: '123.45000000', ask: '123.46000000');
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPreview34PublicQuoteDetails(
              context,
              symbol: _symbol,
              quotes: {_symbol.code: quote},
              sampledAt: _now + 91000,
              offerChart: true,
            ),
            child: const Text('Inspect'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('Inspect'));
    await t.pumpAndSettle();
    expect(_key('unavailable'), findsOneWidget);
    expect(_key('open-chart'), findsOneWidget);
    expect(_key('last'), findsNothing);
    expect(_key('bid'), findsNothing);
  });
}
