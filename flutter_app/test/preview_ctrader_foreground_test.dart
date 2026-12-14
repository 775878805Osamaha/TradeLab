import 'dart:convert';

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
}
