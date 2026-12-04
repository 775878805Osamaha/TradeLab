import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/theme/tradelab_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/screens/chart_screen.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/drawing_tools_sheet.dart';

Future<void> loadEvidenceFont(String family, String variable) async {
  final path=Platform.environment[variable];
  if(path==null || !File(path).existsSync()){
    throw StateError('Missing evidence font $variable; do not render placeholder glyphs');
  }
  final bytes=File(path).readAsBytesSync();
  await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadEvidenceFont('Roboto','EVIDENCE_ROBOTO');
    await loadEvidenceFont('Noto Sans Arabic','EVIDENCE_ARABIC');
    await loadEvidenceFont('MaterialIcons','EVIDENCE_ICONS');
  });
  // 345.5 logical px corresponds to the documented 691px reference at 2x.
  for (final width in [320.0, 345.5, 390.0]) {
    for (final dark in [false, true]) {
      testWidgets('capture actual chart render and touch states $width dark=$dark',
          (tester) async {
        // Reference height excludes estimated Android status/navigation areas.
        // This crop is for layout diagnostics, not pixel-perfect acceptance.
        final height=width==345.5?700.5:844.0;
        await tester.binding.setSurfaceSize(Size(width, height));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = MockClient((request) async {
          if (request.url.path == '/api/v3/klines') {
            return http.Response(jsonEncode(List.generate(120, (i) {
              final ms = 1700000000000 + i * 900000;
              final open = 35000 + 60 * math.sin(i * .2) + i;
              final close = open + (i.isEven ? 15 : -12);
              return [ms, open.toStringAsFixed(2),
                (math.max(open,close)+8).toStringAsFixed(2),
                (math.min(open,close)-8).toStringAsFixed(2),
                close.toStringAsFixed(2), '1', ms+899999];
            })), 200);
          }
          return http.Response('{"error":"offline test fixture"}',503);
        });
        final market = MarketController(api: MarketApi(client:client));
        addTearDown(market.dispose);
        const key=Key('visual-evidence-root');
        await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner:false,
          locale:const Locale('ar'),
          supportedLocales:const [Locale('ar'),Locale('en')],
          localizationsDelegates:const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme:(dark?TradeTheme.dark():TradeTheme.light()).copyWith(
            textTheme:(dark?TradeTheme.dark():TradeTheme.light()).textTheme.apply(
              fontFamily:'Roboto',fontFamilyFallback:['Noto Sans Arabic'])),
          builder:(context,child)=>Directionality(textDirection:TextDirection.rtl,
            child:child??const SizedBox.shrink()),
          home:RepaintBoundary(key:key,child:Scaffold(body:ChartScreen(
            controller:market,requestedSymbolCode:'BTCUSDT')))));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('chart-source-empty')),findsNothing);
        final chart=find.byKey(const Key('chart-gesture-area'));
        ChartViewport viewport(){
          final dynamic painter=tester.widget<CustomPaint>(find.descendant(
              of:chart,matching:find.byType(CustomPaint)).first).painter;
          return painter.viewport as ChartViewport;
        }
        final dir=Directory('build/chart_visual_evidence')..createSync(recursive:true);
        final prefix='${width==345.5?"reference-crop":width.toInt()}-${dark?"dark":"light"}';
        final evidence=<Map<String,Object>>[];
        Future<void> capture(String phase) async {
          final v=viewport();
          final boundary=tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
          final bytes=await tester.runAsync(() async {
            final image=await boundary.toImage(pixelRatio:2);
            try {
              final data=await image.toByteData(format:ui.ImageByteFormat.png);
              return data!.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes);
            } finally {image.dispose();}
          });
          expect(bytes,isNotNull);
          final name='$prefix-$phase.png';
          File('${dir.path}/$name').writeAsBytesSync(bytes!);
          evidence.add({'file':name,'phase':phase,'barWidth':v.barWidth,
            'scrollBars':v.scrollBars,'logicalWidth':width,'logicalHeight':height,
            'pixelRatio':2,'theme':dark?'dark':'light'});
        }
        final railGlyphs=tester.widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget)=>widget.painter).whereType<DrawingToolGlyphPainter>().toList();
        expect(railGlyphs,isNotEmpty,reason:'Actual chart drawing shortcuts must render');
        double contrast(Color a,Color b){
          final x=a.computeLuminance(),y=b.computeLuminance();
          return (math.max(x,y)+.05)/(math.min(x,y)+.05);
        }
        for(final glyph in railGlyphs){
          expect(contrast(glyph.ink,glyph.surface),greaterThanOrEqualTo(3.0),
            reason:'Drawing icon must remain distinguishable in either theme');
        }
        final provenance=tester.widget<Text>(find.byKey(const Key('chart-provenance-header')));
        expect(contrast(provenance.style!.color!,
          (dark?TradeTheme.dark():TradeTheme.light()).colorScheme.surface),
          greaterThanOrEqualTo(4.5),reason:'Verified-source label must remain readable');
        final headerRect=tester.getRect(find.byKey(const Key('chart-reference-header')));
        for(final key in ['chart-candle-settings-action','chart-move-mode',
          'chart-zoom-in','chart-zoom-out','chart-back-to-live','chart-quick-actions']){
          final rect=tester.getRect(find.byKey(Key(key)));
          expect(rect.top,greaterThanOrEqualTo(headerRect.top));
          expect(rect.bottom,lessThanOrEqualTo(headerRect.bottom+0.001),
              reason:'$key must not clip at the chart header boundary');
        }
        final statusRect=tester.getRect(find.byKey(const Key('chart-header-source-status')));
        final waveRect=tester.getRect(find.byKey(const Key('chart-header-wave-badge')));
        expect(statusRect.right,lessThanOrEqualTo(waveRect.left),
            reason:'Reference status badge remains left of wave badge in RTL');
        await capture('initial');
        final rect=tester.getRect(chart);
        final center=Offset(rect.left+(rect.width-61)*.55,rect.center.dy);
        final first=viewport();
        await tester.timedDragFrom(center,const Offset(85,0),
          const Duration(milliseconds:700));
        await tester.pumpAndSettle();
        expect(viewport().scrollBars,isNot(first.scrollBars));
        await capture('pan');
        final beforeZoom=viewport().barWidth;
        final left=await tester.startGesture(center-const Offset(30,0),pointer:1);
        final right=await tester.startGesture(center+const Offset(30,0),pointer:2);
        await tester.pump();
        for(var i=0;i<8;i++){
          await left.moveBy(const Offset(-5,0));
          await right.moveBy(const Offset(5,0));
          await tester.pump(const Duration(milliseconds:16));
        }
        await left.up();await right.up();
        await tester.pumpAndSettle();
        expect(viewport().barWidth,greaterThan(beforeZoom));
        await capture('pinch');
        expect(tester.takeException(),isNull);
        File('${dir.path}/$prefix.json').writeAsStringSync(jsonEncode({
          'source':'actual TradeLab ChartScreen rendered by Flutter widget test',
          'market_data':'synthetic offline Binance-shaped fixture, not external quotes',
          'visual_parity_verified':false,'device_fps_verified':false,
          'font_scope':'CI Roboto, Noto Sans Arabic and Flutter MaterialIcons; not native Android font verification',
          'captures':evidence,'git_sha':Platform.environment['GITHUB_SHA'],
        }));
      });
    }
  }
}
