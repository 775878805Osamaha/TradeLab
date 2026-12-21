import 'dart:convert';

import '../data/tradelab_data.dart';
import 'preview34_market_table.dart';

/// Canonical subscription to the public Binance Spot stream for one visible
/// market page. This is separate from closed-candle chart subscriptions.
final class Preview34TickerPlan {
  factory Preview34TickerPlan(Iterable<TradeSymbol> visible) {
    final byCode = <String, TradeSymbol>{};
    for (final symbol in visible) {
      if (byCode.length >= Preview34TickerPlan.limit ||
          !symbol.admittedPublicSpotFeed ||
          !_providerCode.hasMatch(symbol.code) ||
          byCode.containsKey(symbol.code)) {
        throw ArgumentError('Unsupported Spot ticker page');
      }
      byCode[symbol.code] = symbol;
    }
    if (byCode.isEmpty) throw ArgumentError('Empty Spot ticker subscription');
    return Preview34TickerPlan._(Map.unmodifiable(byCode));
  }

  factory Preview34TickerPlan.depth(TradeSymbol symbol) {
    final approved = Preview34TickerPlan([symbol]);
    return Preview34TickerPlan._(approved.symbols, depthOnly: true);
  }

  const Preview34TickerPlan._(this.symbols, {this.depthOnly = false});
  final bool depthOnly;

  static const limit = 20;
  static const maxEventBytes = 4096;
  static final _providerCode = RegExp(r'^[A-Z0-9]{1,24}USDT$');

  final Map<String, TradeSymbol> symbols;

  Uri get destination {
    final codes = symbols.keys.toList()..sort();
    final channel = depthOnly ? 'depth20' : 'ticker';
    final streams = codes.map((s) => '${s.toLowerCase()}@$channel').join('/');
    // Official public market-data-only origin; never fall back to an alternate.
    return Uri.parse(
        'wss://data-stream.binance.vision:443/stream?streams=$streams');
  }

  /// No host fallback, redirect, credentials or alternate stream query.
  bool permitsUpgrade(String method, Uri actual) {
    final expected = destination.replace(scheme: 'https', port: 443);
    return method == 'GET' &&
        actual.scheme == expected.scheme &&
        actual.host == expected.host &&
        actual.port == expected.port &&
        actual.path == expected.path &&
        actual.query == expected.query &&
        actual.userInfo.isEmpty &&
        actual.fragment.isEmpty;
  }
}

/// Independent clock guard per socket generation. Retired socket instances
/// must not pass events to a new page. No price/volume fields are synthesized.
final class Preview34TickerWire {
  Preview34TickerWire(this.plan);
  final Preview34TickerPlan plan;
  final _accepted = <String, ({int event, int window})>{};

  static const maxAgeMs = PreviewMarketStat.streamMaxAgeMs;
  static const futureSkewMs = PreviewMarketStat.streamFutureSkewMs;

  PreviewMarketStat? decode(Object? payload, int utcNowMs) {
    if (plan.depthOnly || payload is! String ||
        payload.length > Preview34TickerPlan.maxEventBytes ||
        utf8.encode(payload).length > Preview34TickerPlan.maxEventBytes) {
      throw const FormatException('Invalid Spot ticker envelope size');
    }
    final envelope = jsonDecode(payload);
    if (envelope is! Map<String, dynamic> ||
        envelope.length != 2 ||
        envelope['data'] is! Map<String, dynamic>) {
      throw const FormatException('Unexpected Spot ticker envelope');
    }
    final data = envelope['data'] as Map<String, dynamic>;
    final code = data['s'];
    final symbol = plan.symbols[code];
    final event = data['E'], close = data['C'];
    if (symbol == null ||
        envelope['stream'] != '${symbol.code.toLowerCase()}@ticker' ||
        data['e'] != '24hrTicker' ||
        event is! int ||
        close is! int ||
        event <= 0 ||
        close <= 0 ||
        event > utcNowMs + futureSkewMs ||
        close > event ||
        event - close > maxAgeMs) {
      throw const FormatException('Spot ticker identity or clock mismatch');
    }
    final prior = _accepted[symbol.code];
    if (event <= utcNowMs - maxAgeMs ||
        close <= utcNowMs - maxAgeMs ||
        (prior != null && (event <= prior.event || close < prior.window))) {
      return null;
    }
    final quote = PreviewMarketStat.decode(
      symbol.code,
      {
        'symbol': symbol.code,
        'closeTime': close,
        'openTime': data['O'],
        'lastPrice': data['c'],
        'bidPrice': data['b'],
        'askPrice': data['a'],
        'priceChangePercent': data['P'],
        'openPrice': data['o'],
        'highPrice': data['h'],
        'lowPrice': data['l'],
        'volume': data['v'],
        'quoteVolume': data['q'],
        'count': data['n'],
        'weightedAvgPrice': data['w'],
        'firstId': data['F'],
        'lastId': data['L'],
      },
      utcNowMs,
      admission: symbol,
      streamEventTime: event,
    );
    if (quote.rollingWindow == null) {
      throw const FormatException(
          'Spot ticker needs a qualified rolling window');
    }
    _accepted[symbol.code] = (event: event, window: close);
    return quote;
  }
}
