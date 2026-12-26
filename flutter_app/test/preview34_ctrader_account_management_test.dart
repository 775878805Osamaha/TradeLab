import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ctrader.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_ctrader_pending_return.dart';

class _PendingFixture implements PreviewCTraderPendingReturnStore {
  String? _value;
  Future<void> Function()? onClear;
  bool get hasPending => _value != null;
  @override
  Future<String?> read() async => _value;
  @override
  Future<void> write(String value) async { _value=value; }
  @override
  Future<void> clear() async { await onClear?.call(); _value=null; }
}

const _root = 'https://tradelab-ctrader-preview-ro.vercel.app';
const _prefix = '/auth/ctrader/preview34';
const _token = 'fixture.app.readOnly';
final _now = DateTime.utc(2026, 1, 12, 12);
http.Response _json(Map<String, Object?> value) => http.Response(
    jsonEncode(value), 200, headers:{'Content-Type':'application/json'});

Future<void> _capture(WidgetTester t, String name) async {
  final output = Platform.environment['TRADELAB_ACCOUNT_EVIDENCE'];
  if (output == null) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('account-evidence')));
  final bytes = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio:1);
    try {
      final png = (await image.toByteData(format:ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes);
    } finally { image.dispose(); }
  });
  Directory(output).createSync(recursive:true);
  File('$output/$name.png').writeAsBytesSync(bytes!);
}

void main() {
  for (final (lang, brightness) in const [
    ('en', Brightness.light), ('ar', Brightness.dark),
  ]) {
    for (final (verified, status) in [(false, 503), (true, 503), (true, 404), (true, 410)]) {
      testWidgets('visible owner readiness failure has no launch ($lang, verified=$verified, status=$status)', (t) async {
        var requests = 0;
        var launches = 0;
        final store = _PendingFixture();
        final locale = Locale(lang);
        final broker = Preview34CTrader(
          ownerData: true, ownerSelfService: true, pendingReturnStore: store,
          dedicatedOrigin: _root, verifiedAppLink: (_) async => verified,
          clock: () => _now, launch: (_) async { launches++; return true; },
          client: MockClient((request) async {
            requests++;
            expect(request.method, 'GET');
            expect(request.url, Uri.parse('$_root$_prefix/owner-connect/readiness'));
            expect(request.followRedirects, isFalse);
            return http.Response('unavailable', status);
          }),
        );
        addTearDown(broker.dispose);
        for (final (family, key) in const [
          ('AccountLatin','TRADELAB_ACCOUNT_FONT_EN'),
          ('AccountArabic','TRADELAB_ACCOUNT_FONT_AR'),
        ]) {
          final path = Platform.environment[key];
          if (path != null) {
            final bytes = File(path).readAsBytesSync();
            await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
          }
        }
        t.view.physicalSize = const Size(360, 720);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.pumpWidget(RepaintBoundary(
          key: const Key('account-evidence'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale, supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              fontFamily: Platform.environment['TRADELAB_ACCOUNT_FONT_EN'] == null
                  ? null : 'AccountLatin',
              fontFamilyFallback: const ['AccountArabic'],
            ),
            home: Scaffold(body: Preview34Settings(dark: false, locale: locale,
              onDark: (_) {}, onLocale: (_) {}, cTrader: broker)),
          ),
        ));
        for (final id in ['preview34-ctrader-settings', 'preview34-ctrader-connect']) {
          final action = find.byKey(ValueKey(id));
          await t.ensureVisible(action);
          await t.tap(action);
          await t.pumpAndSettle();
        }
        final message = switch ((lang, verified, status)) {
          ('ar', false, _) => 'لم يتحقق Android من رابط العودة إلى التطبيق. لم يُفتح المتصفح.',
          ('ar', true, 404 || 410) => 'تعذر العثور على صفحة التحقق من المالك. لم يبدأ التفويض.',
          ('ar', true, _) => 'بوابة ربط المالك غير متاحة حاليًا. لم يبدأ التفويض.',
          (_, false, _) => 'Android has not verified the app return link. The browser was not opened.',
          (_, true, 404 || 410) => 'The owner verification page was not found. Authorization did not start.',
          (_, true, _) => 'The owner connection gate is unavailable. Authorization did not start.',
        };
        expect(find.text(message), findsOneWidget);
        expect(find.byKey(const Key('preview34-ctrader-connect')), findsOneWidget);
        expect(requests, verified ? 1 : 0);
        expect(launches, 0);
        expect(store.hasPending, isFalse);
        expect(t.takeException(), isNull);
        final state = !verified ? 'app-link' : status == 503 ? 'gate' : 'missing-$status';
        await _capture(t, 'TradeLab-OwnerReadiness-$lang-$state-Linux');
      });
    }

    testWidgets('pending connection cancellation is honest and retryable ($lang)', (t) async {
      t.view.physicalSize = const Size(360, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      for (final (family, env) in const [
        ('AccountArabic', 'TRADELAB_ACCOUNT_FONT_AR'),
        ('AccountLatin', 'TRADELAB_ACCOUNT_FONT_EN'),
      ]) {
        final path = Platform.environment[env];
        if (path != null) {
          final font = FontLoader(family)..addFont(Future.value(
            ByteData.sublistView(File(path).readAsBytesSync()),
          ));
          await font.load();
        }
      }
      final requests = <String>[];
      var launches = 0;
      final store = _PendingFixture();
      final broker = Preview34CTrader(
        ownerData: true, ownerSelfService: true, pendingReturnStore: store,
        dedicatedOrigin: _root, verifiedAppLink: (_) async => true,
        clock: () => _now, launch: (_) async { launches++; return true; },
        client: MockClient((request) async {
          requests.add(request.url.path);
          expect(request.url.path, '$_prefix/owner-connect/readiness');
          return _json({
            'enabled': true, 'protocol': 'tradelab.ctrader.owner-connect.v1',
            'scope': 'accounts', 'ownerVerification': 'passkey_uv_required',
            'demoOnly': true,
          });
        }),
      );
      addTearDown(broker.dispose);
      final locale = Locale(lang);
      await t.pumpWidget(RepaintBoundary(
        key: const Key('account-evidence'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false, locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(brightness: brightness,
            fontFamily: Platform.environment['TRADELAB_ACCOUNT_FONT_AR'] == null
                ? null : lang == 'ar' ? 'AccountArabic' : 'AccountLatin',
            fontFamilyFallback: const ['AccountArabic', 'AccountLatin']),
          home: Scaffold(body: Preview34Settings(dark: brightness == Brightness.dark,
            locale: locale, onDark: (_) {}, onLocale: (_) {}, cTrader: broker)),
        ),
      ));
      Finder key(String value) => find.byKey(ValueKey(value));
      Future<void> tap(String id, {bool settle=true}) async {
        final wanted=key(id);
        await t.ensureVisible(wanted);
        await t.tap(wanted);
        if (settle) {
          await t.pumpAndSettle();
        } else {
          await t.pump();
        }
      }
      await tap('preview34-ctrader-settings');
      await tap('preview34-ctrader-connect');
      expect(launches, 1);
      expect(store.hasPending, isTrue);
      expect(broker.phase, Preview34CTraderPhase.authorizing);
      expect(key('preview34-ctrader-disconnect'), findsNothing);
      final clearing = Completer<void>();
      store.onClear = () => clearing.future;
      await tap('preview34-ctrader-cancel-pending', settle: false);
      expect(broker.phase, Preview34CTraderPhase.disconnected);
      expect(broker.pendingCancellation, PreviewCTraderPendingCancellation.clearing);
      expect(key('preview34-ctrader-connect'), findsNothing);
      expect(find.text(lang == 'ar' ? 'جارٍ إلغاء محاولة الربط' : 'Canceling the link attempt'),
          findsOneWidget);
      final oldReturn = Uri.parse('$_root/tradelab-preview34/ctrader-return')
          .replace(fragment: 'data_ticket=${'R' * 43}');
      await broker.acceptReturn(oldReturn);
      expect(requests, ['$_prefix/owner-connect/readiness']);
      clearing.completeError(StateError('synthetic storage failure'));
      await t.pumpAndSettle();
      expect(broker.pendingCancellation, PreviewCTraderPendingCancellation.failed);
      expect(store.hasPending, isTrue);
      expect(key('preview34-ctrader-connect'), findsNothing);
      expect(find.text(lang == 'ar' ? 'تعذّر مسح محاولة الربط من هذا الجهاز' :
          'Could not clear the pending link on this device'), findsOneWidget);
      await _capture(t, '$lang-pending-cancel-retry');
      await broker.connect();
      expect(launches, 1);
      store.onClear = null;
      await tap('preview34-ctrader-cancel-pending');
      expect(store.hasPending, isFalse);
      expect(broker.pendingCancellation, PreviewCTraderPendingCancellation.idle);
      expect(key('preview34-ctrader-connect'), findsOneWidget);
      await broker.acceptReturn(oldReturn);
      expect(requests, ['$_prefix/owner-connect/readiness']);
      expect(t.takeException(), isNull);
    });
  }

  for (final (lang, brightness, selfService, retireBeforeSelection) in const [
    ('en',Brightness.light,false,false),('ar',Brightness.dark,false,false),
    ('en',Brightness.light,true,false),('ar',Brightness.dark,true,false),
    ('en',Brightness.light,true,true),('ar',Brightness.dark,true,true),
  ]) {
    testWidgets('account center $lang self-service=$selfService early retirement=$retireBeforeSelection', (t) async {
      t.view.physicalSize=const Size(360,720);
      t.view.devicePixelRatio=1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      Future<void> font(String key, String env) async {
        final path=Platform.environment[env];
        if (path == null) return;
        await (FontLoader(key)..addFont(Future.value(
          ByteData.sublistView(File(path).readAsBytesSync())))).load();
      }
      await font('AccountArabic','TRADELAB_ACCOUNT_FONT_AR');
      await font('AccountLatin','TRADELAB_ACCOUNT_FONT_EN');
      final launched=<Uri>[];
      final paths=<String>[];
      var brokerClock = _now;
      final now=_now.millisecondsSinceEpoch;
      final expires=now+600000;
      final lease={'accountId':'12345678','expiresUtcMs':expires,'permission':'read_only'};
      bool allowRetire=false;
      bool hasClosedHistory=true;
      bool matchingSession=true;
      Completer<http.Response>? pendingRetirement;
      Completer<http.Response>? pendingHistory;
      Completer<http.Response>? pendingQuote;
      final historyStarted = Completer<void>();
      final broker=Preview34CTrader(ownerData:true,ownerSelfService:selfService,
        pendingReturnStore:selfService ? _PendingFixture() : null,autoSync:true,dedicatedOrigin:_root,
        verifiedAppLink:(host) async=>host=='tradelab-ctrader-preview-ro.vercel.app',
        launch:(url) async { launched.add(url); return true; },
        clock:()=>brokerClock,
        client:MockClient((req) async {
          final path=req.url.path;
          paths.add(path);
          expect(req.url.origin,_root);
          expect(req.followRedirects,isFalse);
          if (path=='$_prefix/owner-connect/readiness' && selfService) {
            expect(req.headers['authorization'],isNull);
            return _json({'enabled':true,'protocol':'tradelab.ctrader.owner-connect.v1',
              'scope':'accounts','ownerVerification':'passkey_uv_required','demoOnly':true});
          }
          if (path=='$_prefix/data-redeem') {
            expect(req.headers['authorization'],isNull);
            return _json({...lease,'sessionToken':_token});
          }
          if (path == '/v1/owner-read/symbols') {
            expect(req.url.queryParameters, {'taxonomy': '1'},
                reason: 'each refresh must resolve one exact provider identity');
          }
          if (path == '/v1/owner-read/ticket') {
            expect(jsonDecode(req.body), {'account': 12345678, 'symbol': 12});
          }
          if (path == '/v1/owner-read/snapshot') {
            expect(req.url.queryParameters, {'symbol': '12'});
            expect(req.headers['authorization'], 'Bearer $_token');
            final waiting = pendingQuote;
            if (waiting != null) return waiting.future;
          }
          if (path=='/v1/owner-read/history') {
            expect(req.headers['authorization'],'Bearer ${'R' * 43}');
            expect(req.url.queryParameters['symbol'], '12');
            final waiting = pendingHistory;
            if (waiting != null) {
              historyStarted.complete();
              return waiting.future;
            }
          } else {
            expect(req.headers['authorization'],'Bearer $_token');
          }
          if (path == '/v1/owner-read/session/revoke' && pendingRetirement != null) {
            expect(req.method, 'POST');
            expect(req.body, '{}');
            return pendingRetirement.future;
          }
          return switch(path) {
            '/v1/owner-read/session' => _json({...lease,
              if (!matchingSession) 'accountId':'12345679', 'demo':true}),
            '/v1/owner-read/symbols' => _json({'symbols':[{'id':12,'name':'GOLD.TEST'}]}),
            '/v1/owner-read/ticket' => _json({'symbol':12,'ticket':'R' * 43,'expiresUtcMs':now+45000}),
            '/v1/owner-read/snapshot' => _json({'symbol':12,'type':'quote',
              'timestamp':now-200,'bid':2301,'ask':2302,'spread':1,'gapUnverified':true,
              'expiresUtcMs':now+1500}),
            '/v1/owner-read/history' => _json({'status':'range_lower_edge_reached',
              'nextTo':null,'uncertainGaps':[],'candles':[
                if (hasClosedHistory) {'timestamp':now-300000,'open':2300,'high':2305,'low':2295,'close':2302,'volume':8},
              ]}),
            '/v1/owner-read/session/revoke' => () {
              expect(req.method,'POST');expect(req.body,'{}');
              return http.Response('',allowRetire ? 204 : 404);
            }(),
            _ => throw StateError('Unexpected account-management route: $path'),
          };
        }),
      );
      addTearDown(broker.dispose);
      final opened=<TradeSymbol>[];
      final locale=Locale(lang);
      await t.pumpWidget(RepaintBoundary(key:const Key('account-evidence'),child:MaterialApp(
        debugShowCheckedModeBanner:false,
        locale:locale,supportedLocales:const [Locale('ar'),Locale('en')],
        localizationsDelegates:GlobalMaterialLocalizations.delegates,
        theme:ThemeData(brightness:brightness,
          fontFamily:Platform.environment['TRADELAB_ACCOUNT_FONT_AR']==null?null:
            lang=='ar'?'AccountArabic':'AccountLatin',
          fontFamilyFallback:const ['AccountArabic','AccountLatin']),
        home:Scaffold(body:Preview34Settings(dark:brightness==Brightness.dark,
          locale:locale,onDark:(_){},onLocale:(_){},cTrader:broker,
          onOpenBrokerChart:opened.add)),
      )));
      Future<void> hit(String id) async {
        final target=find.byKey(ValueKey(id));
        expect(target,findsOneWidget);
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      await hit('preview34-ctrader-settings');
      if (!selfService) await _capture(t,'$lang-unlinked');
      await hit('preview34-ctrader-connect');
      expect(broker.phase,Preview34CTraderPhase.authorizing);
      if (selfService) {
        expect(launched.single.path,'$_prefix/owner-connect');
        expect(launched.single.fragment,startsWith('challenge='));
        expect(broker.ownerChallenge,isNull);
        expect(find.text(lang=='ar'?'أكمل التحقق من هويتك في المتصفح':
          'Verify your identity in the browser'),findsOneWidget);
        await _capture(t,'$lang-self-service');
      } else {
        expect(launched,isEmpty,reason:'App Links/installation alone cannot start owner OAuth.');
        final proof=broker.ownerChallenge!;
        final next='$_root$_prefix/data-start#invite=${'A'*43}&challenge=$proof';
        expect(await broker.openOwnerInvitation(next),isTrue);
      }
      await broker.acceptReturn(Uri.parse(
        '$_root/tradelab-preview34/ctrader-return#data_ticket=${'B'*43}'));
      await t.pumpAndSettle();
      expect(broker.phase,Preview34CTraderPhase.selecting);
      expect(broker.hasPinnedDemoAccount, isTrue);
      expect(find.text(lang == 'ar' ? 'حساب تجريبي واحد مؤهل' : 'One eligible demo account'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('preview34-ctrader-account-eligibility')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview34-ctrader-account-1')), findsNothing);
      broker.selectAccount(1);
      expect(broker.selectedIndex, isNull);
      expect(paths,[if(selfService) '$_prefix/owner-connect/readiness','$_prefix/data-redeem']);
      if (retireBeforeSelection) {
        final revoke = find.byKey(const ValueKey('preview34-ctrader-revoke'));
        pendingRetirement = Completer<http.Response>();
        await t.ensureVisible(revoke);
        await t.tap(revoke);
        await t.pump();
        expect(broker.revoking, isTrue);
        expect(broker.canSelectAccount, isFalse);
        expect(find.text(lang == 'ar' ? 'جارٍ إلغاء الجلسة' : 'Retiring session'), findsOneWidget);
        broker.disconnect();
        broker.selectAccount(0);
        expect(broker.selectedIndex, isNull);
        expect(broker.phase, Preview34CTraderPhase.selecting);
        pendingRetirement.complete(http.Response('', 404));
        pendingRetirement = null;
        await t.pumpAndSettle();
        expect(broker.revokeFailed, isTrue);
        expect(broker.canSelectAccount, isFalse);
        final account = find.byKey(const ValueKey('preview34-ctrader-account-0'));
        await t.ensureVisible(account);
        await t.tap(account);
        await t.pumpAndSettle();
        expect(broker.selectedIndex, isNull);
        expect(broker.canRead, isFalse);
        allowRetire = true;
        await hit('preview34-ctrader-revoke');
        expect(broker.phase, Preview34CTraderPhase.disconnected);
        expect(broker.accountOptions, isEmpty);
        expect(paths, ['$_prefix/owner-connect/readiness','$_prefix/data-redeem',
          '/v1/owner-read/session/revoke','/v1/owner-read/session/revoke']);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        return;
      }
      if (selfService && Platform.environment.containsKey("TRADELAB_ACCOUNT_EVIDENCE")) {
        final eligible =
            find.byKey(const ValueKey('preview34-ctrader-account-eligibility'));
        await t.ensureVisible(eligible);
        await t.pumpAndSettle();
        expect(eligible.hitTestable(), findsOneWidget);
        expect(find.textContaining(_token), findsNothing);
        expect(t.takeException(), isNull);
        await _capture(t, '$lang-eligible-demo');
      }
      await hit('preview34-ctrader-account-0');
      expect(broker.sync,PreviewCTraderSync.historyReady);
      expect(broker.catalogCount,1);
      expect(broker.sampleCandles,1);
      expect(broker.snapshot?.bid,2301);
      for (final (label, value) in [
        ('BID', broker.snapshot!.bid),
        ('ASK', broker.snapshot!.ask),
        ('SPREAD', broker.snapshot!.spread),
      ]) {
        final cell = t.widget<Text>(find.byKey(
          ValueKey('preview34-ctrader-price-$label'),
        ));
        expect(cell.data, '$value');
        expect(cell.textDirection, TextDirection.ltr);
      }
      expect(find.text(lang == 'ar' ? 'للقراءة فقط · ليست بثًا مباشرًا'
          : 'Read-only · not a live stream'), findsOneWidget);
      expect(find.byKey(const ValueKey('preview34-ctrader-snapshot')),findsOneWidget);
      expect(paths.where((p)=>p=='/v1/owner-read/history'),hasLength(1));
      expect(paths.where((p)=>p=='/v1/owner-read/symbols'),hasLength(1));
      expect(paths.where((p)=>p=='/v1/owner-read/ticket'),hasLength(1));
      expect(paths.where((p)=>p=='/v1/owner-read/snapshot'),hasLength(1));
      expect(find.textContaining('GOLD.TEST'), findsWidgets);
      expect(find.textContaining(DateTime.fromMillisecondsSinceEpoch(now - 200,
          isUtc: true).toIso8601String()), findsOneWidget);
      if (selfService && Platform.environment.containsKey("TRADELAB_ACCOUNT_EVIDENCE")) {
        final snapshot = find.byKey(const ValueKey('preview34-ctrader-snapshot'));
        await t.ensureVisible(snapshot);
        await t.pumpAndSettle();
        expect(t.getRect(snapshot).overlaps(Offset.zero & t.view.physicalSize), isTrue);
        expect(find.textContaining(_token), findsNothing);
        expect(t.takeException(), isNull);
        await _capture(t, '$lang-synced-demo');
      }
      final oldOpenChart = t.widget<PreviewRow>(
          find.byKey(const ValueKey('preview34-ctrader-open-chart'))).onTap!;
      final oldRefreshQuote = t.widget<PreviewRow>(
          find.byKey(const ValueKey('preview34-ctrader-refresh-snapshot'))).onTap!;
      final beforeQuoteOnlyRefresh = paths.length;
      final heldQuote = Completer<http.Response>();
      pendingQuote = heldQuote;
      await hit('preview34-ctrader-refresh-snapshot');
      final quoteRefresh =
          find.byKey(const ValueKey('preview34-ctrader-refresh-snapshot'));
      expect(quoteRefresh, findsOneWidget,
          reason: 'an in-flight quote does not move adjacent actions');
      expect(broker.hasSnapshotRefresh, isTrue);
      expect(broker.canRefreshSnapshot, isFalse);
      expect(find.text(lang == 'ar'
          ? 'جارٍ طلب لقطة واحدة…' : 'Requesting one snapshot…'), findsOneWidget);
      await broker.refreshSnapshot(); // Repeat input cannot issue another call.
      expect(paths.skip(beforeQuoteOnlyRefresh), ['/v1/owner-read/snapshot']);
      expect(broker.snapshot?.bid,2301);
      heldQuote.complete(_json({'symbol':12,'type':'quote',
        'timestamp':now,'bid':2303,'ask':2305,'spread':2,'gapUnverified':true,
        'expiresUtcMs':now+1500}));
      pendingQuote = null;
      await t.pumpAndSettle();
      expect(broker.canRefreshSnapshot, isTrue);
      expect(broker.snapshot?.bid,2303);
      final beforeCachedRefresh = paths.length;
      await hit('preview34-ctrader-refresh-snapshot');
      expect(paths.skip(beforeCachedRefresh), ['/v1/owner-read/snapshot']);
      expect(broker.snapshot?.bid,2303, reason: 'a cached older price cannot replace a newer snapshot');
      expect(broker.snapshot?.utcMs,now);
      expect(broker.snapshotResult, PreviewCTraderSnapshotResult.stale);
      expect(find.text(lang == 'ar'
          ? 'لم تصل لقطة أحدث. لم يتغيّر السعر المعروض.'
          : 'No newer snapshot. The displayed quote was not updated.'), findsOneWidget);
      expect(broker.sync,PreviewCTraderSync.historyReady);
      if (!selfService) await _capture(t,'$lang-linked');
      final beforeExpiry = paths.length;
      brokerClock = _now.add(const Duration(milliseconds: 1500));
      await t.pump(const Duration(milliseconds: 1500));
      expect(broker.snapshot, isNull);
      expect(broker.snapshotResult, PreviewCTraderSnapshotResult.expired);
      expect(find.byKey(const ValueKey('preview34-ctrader-snapshot')), findsNothing);
      expect(find.text(lang == 'ar'
          ? 'انتهت صلاحية اللقطة. حدّث لعرض سعر حديث.'
          : 'Snapshot expired. Refresh to display a fresh quote.'), findsOneWidget);
      expect(paths.length, beforeExpiry, reason: 'expiry never polls the network');
      expect(broker.sync, PreviewCTraderSync.historyReady);
      expect(broker.canRefreshSnapshot, isTrue);
      if (selfService && Platform.environment.containsKey("TRADELAB_ACCOUNT_EVIDENCE")) {
        final expired = find.text(lang == 'ar'
            ? 'انتهت صلاحية اللقطة. حدّث لعرض سعر حديث.'
            : 'Snapshot expired. Refresh to display a fresh quote.');
        await t.ensureVisible(expired);
        await t.pumpAndSettle();
        expect(expired.hitTestable(), findsOneWidget);
        expect(find.textContaining(_token), findsNothing);
        expect(t.takeException(), isNull);
        await _capture(t, '$lang-expired-quote');
      }
      brokerClock = _now;
      await hit('preview34-ctrader-open-chart');
      expect(opened.single.code,'GOLD.TEST');
      await hit('preview34-ctrader-settings');
      matchingSession=false;
      final beforeFailedSync=paths.length;
      await hit('preview34-ctrader-update');
      expect(paths.skip(beforeFailedSync), ['/v1/owner-read/session']);
      expect(broker.sync, PreviewCTraderSync.sessionUnverified);
      expect(broker.snapshotResult, PreviewCTraderSnapshotResult.idle);
      expect(broker.syncedSymbol, isNull);
      expect(broker.snapshot, isNull);
      expect(find.text(lang == 'ar' ? 'تعذّر تأكيد جلسة القراءة. لم تُجلب بيانات السوق.' :
        'Read-only session could not be verified. Market data was not fetched.'), findsOneWidget);
      matchingSession=true;
      await hit('preview34-ctrader-update');
      expect(paths.where((p)=>p=='/v1/owner-read/history'),hasLength(2));
      expect(paths.where((p)=>p=='/v1/owner-read/symbols'),hasLength(2),
          reason: 'refresh resolves once again, not from a stale cache');
      final chart = find.byKey(const ValueKey('preview34-ctrader-open-chart'));
      expect(chart, findsOneWidget);
      final afterResync = paths.length;
      oldRefreshQuote();
      oldOpenChart();
      await t.pumpAndSettle();
      expect(paths.length, afterResync,
          reason: 'a retired quote action cannot read into the new sync');
      expect(opened, hasLength(1),
          reason: 'a retired chart action cannot open against the new sync');
      hasClosedHistory=false;
      await hit('preview34-ctrader-update');
      expect(broker.sync,PreviewCTraderSync.catalogReady);
      expect(broker.catalogCount, 1);
      expect(broker.sampleCandles, 0);
      expect(chart, findsNothing, reason: 'catalog alone does not qualify a chart sample');
      hasClosedHistory=true;
      await hit('preview34-ctrader-update');
      expect(broker.sync,PreviewCTraderSync.historyReady);
      expect(chart, findsOneWidget);
      final heldHistory = Completer<http.Response>();
      pendingHistory = heldHistory;
      final refresh = find.byKey(const ValueKey('preview34-ctrader-update'));
      final beforeHeldSync = paths.length;
      await t.ensureVisible(refresh);
      await t.tap(refresh);
      for (int frame = 0; frame < 20 && !historyStarted.isCompleted; frame++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(historyStarted.isCompleted, isTrue,
          reason: 'request reached history after: ${paths.skip(beforeHeldSync).toList()}');
      expect(broker.sync, PreviewCTraderSync.checking);
      expect(chart, findsNothing);
      await hit('preview34-ctrader-revoke');
      expect(broker.revokeFailed,isTrue);
      expect(broker.canRead,isFalse);
      expect(broker.snapshot,isNull);
      expect(find.byKey(const ValueKey('preview34-ctrader-update')),findsNothing);
      allowRetire=true;
      await hit('preview34-ctrader-revoke');
      expect(broker.phase,Preview34CTraderPhase.disconnected);
      expect(broker.accountOptions,isEmpty);
      heldHistory.complete(_json({'status':'range_lower_edge_reached',
        'nextTo':null,'uncertainGaps':[],'candles':[
          {'timestamp':now-300000,'open':2300,'high':2305,'low':2295,'close':2302,'volume':8},
        ]}));
      await t.pump();
      await t.pumpAndSettle();
      expect(broker.sampleCandles, 0);
      expect(broker.syncedSymbol, isNull);
      expect(broker.snapshot, isNull);
      expect(chart, findsNothing, reason: 'an old history reply cannot restore a retired chart');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
