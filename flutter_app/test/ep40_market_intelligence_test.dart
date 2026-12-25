import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_market_intelligence.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_market_intelligence_capture.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const _now = 1704067200000;
const _source = 'https://api.hyperliquid.xyz/info';
const _eventSource = 'https://gamma-api.polymarket.com/markets?active=true&closed=false&limit=5';
const _book = 'https://clob.polymarket.com/book?token_id=';
const _perp = {'asset':'BTC', 'mark':'100.2500', 'funding':'-1.25E-7',
  'open_interest':'20', 'day_notional':'3000'};

Map<String, Object?> _sample({String query = 'perpetuals', String source = _source,
    List<Object?> rows = const [_perp]}) => {
  'product': query == 'events' || query == 'outcome_depth' ? 'prediction_contract' : 'perpetual',
  'query': query, 'source': source, 'rows': rows, 'received_ms': _now,
  'sha256': 'a' * 64, 'live_qualified': false, 'use': 'offline_research_only',
};

Map<String, Object?> _depth([String instrument = 'BTC']) => {
  'instrument': instrument, 'event_ms': _now - 50, 'spread': '1E-24',
  'bids': [['0.499999999999999999999999', '3'], ['0.1', '1']],
  'asks': [['0.5','5'], ['0.7', '6']],
};

Map<String, Object?> _event() => {
  'market_id':'7', 'question':'Synthetic: "yes" or no?', 'updated':'2023-12-31T16:00:00Z',
  'rules':'Line 1\nLine 2', 'resolution_source':null, 'closed':false,
  'volume':'20.1', 'liquidity':'1', 'outcomes':[
    {'label':'A','contract_price':'0.4','token':'77'},
    {'label':'B','contract_price':'0.6','token':'78'},
  ],
};

Ep40MarketCapture _parse(Object data) =>
    Ep40MarketCapture.parse(data is String ? data : jsonEncode(data), nowMs: _now);

void main() {
  test('all four public capture shapes retain identities, UTC and exact decimal strings', () {
    final portfolio = _parse(_sample());
    expect(portfolio.received.isUtc, isTrue);
    expect((portfolio.rows.single as Ep40Perpetual).funding, '-1.25E-7');
    final event = _parse(_sample(query:'events', source:_eventSource, rows:[_event()]));
    expect((event.rows.single as Ep40Event).outcomes.last.token, '78');
    for (final prediction in [true, false]) {
      final data = _parse(_sample(
        query: prediction ? 'outcome_depth' : 'btc_depth',
        source: prediction ? '${_book}77' : _source,
        rows: [_depth(prediction ? '77' : 'BTC')],
      ));
      final depth = data.rows.single as Ep40Depth;
      expect(depth.asks.first.units - depth.bids.first.units, BigInt.one);
      expect(data.prediction, prediction);
      expect(() => depth.asks.clear(), throwsUnsupportedError);
    }
  });

  test('reject duplicate keys, changed provider, unexpected capability or future observation', () {
    final encoded = jsonEncode(_sample());
    for (final sample in <Object>[
      encoded.replaceFirst('{', '{"query":"events",'),
      encoded.replaceFirst('"mark":', '"mark":"1","mark":'),
      _sample(source:'$_source?redirect=1'),
      _sample(query:'orders'),
      {..._sample(), 'product':'prediction_contract'},
      {..._sample(), 'live_qualified':true},
      {..._sample(), 'use':'trade'},
      {..._sample(), 'received_ms':_now+1},
      {..._sample(), 'sha256':'X'*64},
      {..._sample(), 'account':1},
      _sample(rows:[_perp,_perp]),
      _sample(rows:[{..._perp,'asset':'B\u202eTC'}]),
      _sample(rows:[{..._perp,'mark':'NaN'}]),
      _sample(rows:[{..._perp,'funding':'1E-500'}]),
      _sample(rows:[{..._perp,'open_interest':'-2'}]),
      _sample(query:'events', source:_eventSource, rows:[{..._event(),'closed':true}]),
      _sample(query:'events', source:_eventSource, rows:[{..._event(),'outcomes':[
        {'label':'A','contract_price':'1.000000000000000000000001','token':'77'},
        {'label':'B','contract_price':'0.5','token':'78'},
      ]}]),
    ]) {
      expect(() => _parse(sample), throwsFormatException);
    }
  });

  test('five-second depth window is inclusive at import and never inferred for events', () {
    final doc = jsonEncode(_sample(query:'btc_depth', rows:[_depth()]));
    // The book event is already 50 ms old at receipt.
    expect(Ep40MarketCapture.parse(doc, nowMs:_now+4950).withinDepthWindowAtImport, isTrue);
    expect(Ep40MarketCapture.parse(doc, nowMs:_now+4951).withinDepthWindowAtImport, isFalse);
    expect(_parse(_sample(query:'events', source:_eventSource,
        rows:[_event()])).withinDepthWindowAtImport, isNull);
  });

  test('source, identity, timestamp and ledger conflicts remain distinguishable', () {
    void check(Map<String,Object?> data, Ep40CaptureFault reason) {
      expect(() => _parse(data),
          throwsA(isA<Ep40CaptureError>().having((e) => e.fault, 'fault', reason)));
    }
    check(_sample(source:'$_source?other=1'),Ep40CaptureFault.source);
    check(_sample(rows:[_perp,_perp]),Ep40CaptureFault.identity);
    check({..._sample(),'live_qualified':true},Ep40CaptureFault.scope);
    check(_sample(query:'btc_depth',rows:[{..._depth(),'spread':'2E-24'}]),Ep40CaptureFault.book);
    check(_sample(query:'btc_depth',rows:[{..._depth(),'event_ms':_now+1}]),Ep40CaptureFault.timing);
    check(_sample(query:'events',source:_eventSource,
        rows:[{..._event(),'updated':'2023-02-30T00:00:00Z'}]),Ep40CaptureFault.timing);
  });

  test('depth rejects crossed, unordered, future, changed instrument and altered spread', () {
    for (final row in [
      {..._depth(), 'bids':[['0.5', '3']]},
      {..._depth(), 'bids':[['0.1','3'],['0.2','1']]},
      {..._depth(), 'asks':[['0.5','3'],['0.50','1']]},
      {..._depth(), 'asks':[['0.5','0']]},
      {..._depth(), 'spread':'2E-24'},
      {..._depth(), 'event_ms':_now+1},
      _depth('ETH'),
    ]) {
      expect(() => _parse(_sample(query:'btc_depth', rows:[row])), throwsFormatException);
    }
    expect(() => _parse(_sample(query:'outcome_depth', source:'${_book}78',
        rows:[_depth('77')])), throwsFormatException);
  });

  for (final language in ['ar', 'en']) {
    testWidgets('$language Quant Lab reads only on tap, filters snapshots and clears stale results',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 840);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({});
      final lab = PreviewQuantWorkspace();
      addTearDown(lab.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      var reads = 0;
      var input = jsonEncode(_sample(rows:[_perp,{..._perp,'asset':'ETH'}]));
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return {'text':input};
        }
        if (call.method == 'Clipboard.hasStrings') return {'value':true};
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform,null));
      await tester.pumpWidget(MaterialApp(
        locale: Locale(language),
        supportedLocales: const [Locale('ar'),Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(language=='ar'?Brightness.dark:Brightness.light),
        home: Preview34QuantWorkspaceScreen(workspace:lab, embedded:true),
      ));
      await tester.pumpAndSettle();
      Finder byKey(String key) => find.byKey(Key(key));
      Future<void> press(String key) async {
        await tester.ensureVisible(byKey(key));
        await tester.pumpAndSettle();
        await tester.tap(byKey(key));
        await tester.pumpAndSettle();
      }
      await press('quant-market-intelligence');
      expect(find.byType(Ep40MarketIntelligence),findsOneWidget);
      expect(Directionality.of(tester.element(byKey('ep40-market-intelligence'))),
          language=='ar'?TextDirection.rtl:TextDirection.ltr);
      expect(reads,0);
      await press('intelligence-paste');
      expect(reads,1);
      expect(find.text('BTC'),findsOneWidget);
      await tester.enterText(byKey('intelligence-filter'),'eth');
      await tester.pumpAndSettle();
      expect(find.text('BTC'),findsNothing);
      expect(find.text('ETH'),findsOneWidget);
      input=jsonEncode(_sample(source:'$_source?other=1'));
      await press('intelligence-paste');
      expect(byKey('intelligence-invalid'),findsOneWidget);
      expect(find.text(language=='ar'?'المصدر أو الأداة لا يطابقان نوع اللقطة.':
          'Source or instrument conflicts with the snapshot type.'),findsOneWidget);
      expect(find.text('ETH'),findsNothing);
      input=jsonEncode(_sample(query:'btc_depth',rows:[_depth()]));
      await press('intelligence-paste');
      expect(byKey('intelligence-stale'),findsOneWidget);
      expect(byKey('intelligence-in-window'),findsNothing);
      await press('intelligence-asks');
      expect(find.text('0.7'),findsOneWidget);
      await press('intelligence-clear');
      expect(byKey('intelligence-asks'),findsNothing);
      expect(reads,3);
      expect(lab.windows,isEmpty);
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
