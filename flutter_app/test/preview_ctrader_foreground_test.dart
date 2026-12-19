import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview_ctrader_foreground.dart';

void main() {
  test('renews five seconds before expiry but never loops on short leases', () {
    final now = DateTime.utc(2030);
    expect(
      previewQuoteRenewalDelay(now.add(const Duration(seconds: 45)), now),
      const Duration(seconds: 40),
    );
    expect(
      previewQuoteRenewalDelay(now.add(const Duration(seconds: 19)), now),
      isNull,
    );
    expect(previewQuoteRenewalDelay(now, now), isNull);
  });

  test('pins secure upgrade to quote route without a credential in URL', () {
    final ticket = 'a' * 43;
    final grant = PreviewQuoteCapability(
      symbol: 7,
      ticket: ticket,
      expires: DateTime.utc(2030),
    );
    expect(
      grant.endpoint.toString(),
      'wss://tradelab-ctrader-preview-ro.vercel.app/v1/owner-read/quotes?symbol=7',
    );
    expect(grant.endpoint.toString(), isNot(contains(ticket)));
    expect(
      () => PreviewQuoteCapability(
        symbol: 7,
        ticket: 'a.b.c',
        expires: DateTime.utc(2030),
      ),
      throwsFormatException,
    );
  });

  test('rejects malformed, stale, mismatched and inverted quote frames', () {
    final frame = <String, Object>{
      'type': 'quote',
      'symbol': 7,
      'timestamp': 100000,
      'bid': 100,
      'ask': 101,
      'spread': 1,
      'gapUnverified': true,
    };
    expect(
      PreviewBidAsk.decode(jsonEncode(frame), 7, 100001)?.gapUnverified,
      true,
    );
    expect(PreviewBidAsk.decode(jsonEncode(frame), 8, 100001), isNull);
    expect(PreviewBidAsk.decode(jsonEncode(frame), 7, 106000), isNull);
    expect(
      PreviewBidAsk.decode(jsonEncode({...frame, 'ask': 99}), 7, 100001),
      isNull,
    );
    expect(
      PreviewBidAsk.decode(jsonEncode({...frame, 'spread': 0}), 7, 100001),
      isNull,
    );
    expect(PreviewBidAsk.decode('x' * 2048, 7, 100001), isNull);
  });
  testWidgets('a late quote cannot outlive the source timestamp budget',
      (tester) async {
    final socket = _FixtureSocket();
    final grant = PreviewQuoteCapability(
      symbol: 7,
      ticket: 'a' * 43,
      expires: DateTime.now().add(const Duration(seconds: 45)),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(PreviewCTraderForeground(
      capability: grant,
      dial: (_) async => socket,
      builder: (_, quote) => Text(
        quote == null ? 'no-quote' : 'has-quote',
        textDirection: TextDirection.ltr,
      ),
    ));
    await tester.pump();
    expect(socket.messages.hasListener, isTrue);
    socket.messages.add(jsonEncode({
      'type': 'quote',
      'symbol': 7,
      'timestamp': DateTime.now().millisecondsSinceEpoch - 4500,
      'bid': 100,
      'ask': 101,
      'spread': 1,
      'gapUnverified': false,
    }));
    await tester.pump();
    expect(find.text('has-quote'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('no-quote'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'a retired in-flight quote upgrade is closed once without listening',
      (tester) async {
    final pending = Completer<WebSocket>();
    final socket = _FixtureSocket();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(PreviewCTraderForeground(
      capability: PreviewQuoteCapability(
        symbol: 7,
        ticket: 'b' * 43,
        expires: DateTime.now().add(const Duration(seconds: 45)),
      ),
      dial: (_) => pending.future,
      builder: (_, __) => const SizedBox(),
    ));
    await tester.pumpWidget(const SizedBox());
    pending.complete(socket);
    await tester.pump();
    expect(socket.messages.hasListener, isFalse);
    expect(socket.closeCalls, 1);
  });
}

class _FixtureSocket implements WebSocket {
  final messages = StreamController<dynamic>(sync: true);
  var closeCalls = 0;
  @override
  StreamSubscription<dynamic> listen(void Function(dynamic)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      messages.stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  Future<void> close([int? code, String? reason]) async {
    closeCalls++;
    unawaited(messages.close());
  }

  @override
  int? get closeCode => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
