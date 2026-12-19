import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart' show PreviewMarketSort;
import 'preview34_ui.dart';

export '../data/watchlist_controller.dart' show PreviewMarketSort;

/// Display-only Binance Spot rolling statistics, not execution quotes.
final class PreviewMarketStat {
  const PreviewMarketStat(
    this.symbol,
    this.last,
    this.changePercent,
    this.closeTime,
  ) : rollingWindow = null, book = null, streamEventTime = null;

  const PreviewMarketStat._provider(
    this.symbol, this.last, this.changePercent, this.closeTime,
    this.rollingWindow, this.book, this.streamEventTime,
  );

  final PreviewSpot24hWindow? rollingWindow;
  final PreviewSpotBook? book;
  final String symbol;
  final double last, changePercent;
  final int closeTime;
  final int? streamEventTime;
  static const streamMaxAgeMs = 5000, streamFutureSkewMs = 1000;

  static PreviewMarketStat decode(String expected, Object? data, int now,
      {TradeSymbol? admission, int? streamEventTime}) {
    final eligible = const {'BTCUSDT', 'ETHUSDT'}.contains(expected) ||
        (admission?.code == expected && admission!.admittedPublicSpotFeed);
    if (!eligible ||
        data is! Map<String, dynamic> ||
        data['symbol'] != expected) {
      throw const FormatException('Ticker source or identity mismatch');
    }
    final last = double.tryParse('${data['lastPrice']}');
    final pct = double.tryParse('${data['priceChangePercent']}');
    final end = data['closeTime'];
    if (end is! int ||
        end <= 0 ||
        (streamEventTime != null &&
            (streamEventTime < end || streamEventTime > now + streamFutureSkewMs ||
                now - end >= streamMaxAgeMs)) ||
        now - end > 90000 ||
        end - now > 5000 ||
        last == null ||
        !last.isFinite ||
        last <= 0 ||
        pct == null ||
        !pct.isFinite ||
        pct < -100) {
      throw const FormatException('Ticker stale or malformed');
    }
    return PreviewMarketStat._provider(expected, last, pct, end,
        PreviewSpot24hWindow._decode(data, end), PreviewSpotBook._decode(data),
        streamEventTime);
  }

  /// Keep the compact watchlist readable without displaying an actual
  /// positive small-cap price as a false 0.00.
  String get compactLast {
    if (last >= 0.01) return last.toStringAsFixed(2);
    final qualified = rollingWindow?.last;
    if (qualified == null) return last.toString();
    return qualified.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  bool freshAt(int now) => now < freshnessDeadline &&
      (streamEventTime != null
          ? streamEventTime! - now <= streamFutureSkewMs
          : closeTime - now <= 5000);

  /// The socket's connection status is page-wide, but expiry belongs to
  /// each symbol. Another symbol's events cannot extend this quote.
  int get freshnessDeadline =>
      closeTime + (streamEventTime == null ? 90001 : streamMaxAgeMs);

  int previewExpiryAt(int acceptedAt) =>
      math.min(freshnessDeadline, acceptedAt + 10000);
}

/// Best prices reported by the same Binance Spot ticker event or snapshot.
/// A missing, zero or crossed side does not produce a displayed book.
final class PreviewSpotBook {
  const PreviewSpotBook._(this.bid, this.ask, this.spread);

  final String bid, ask, spread;

  static PreviewSpotBook? _decode(Map<String, dynamic> data) {
    final bid = PreviewSpot24hWindow._parse(data['bidPrice']);
    final ask = PreviewSpot24hWindow._parse(data['askPrice']);
    if (bid == null || ask == null || bid.units.sign <= 0 ||
        ask.units < bid.units) return null;
    final units = (ask.units - bid.units).toString().padLeft(19, '0');
    final integer = units.substring(0, units.length - 18);
    final fraction = units.substring(units.length - 18)
        .replaceFirst(RegExp(r'0+$'), '');
    return PreviewSpotBook._(bid.text, ask.text,
        fraction.isEmpty ? integer : '$integer.$fraction');
  }
}

/// Optional bounded FULL ticker fields. Strings keep the provider's exact
/// decimal digits. This is not a candle, nor is it an executable quote.
final class PreviewSpot24hWindow {
  const PreviewSpot24hWindow._({
    required this.startTime,
    required this.open,
    required this.high,
    required this.low,
    required this.last,
    required this.baseVolume,
    required this.quoteVolume,
    required this.tradeCount,
    required this.weightedAverage,
    required this.printRange,
  });

  final int startTime;
  final String open, high, low, last, baseVolume, quoteVolume;
  final int tradeCount;

  /// Exact comparison of two qualified provider turnover values in USDT.
  int compareQuoteTurnover(PreviewSpot24hWindow other) =>
      _parse(quoteVolume)!.units.compareTo(_parse(other.quoteVolume)!.units);

  /// Reported aggregate turnover per unit, checked against the same window.
  /// This is not the chart's session/anchored VWAP.
  final String? weightedAverage;

  /// Provider IDs for this one Spot symbol, not downloadable trade coverage.
  final ({int first, int last})? printRange;

  static final _decimal = RegExp(r'^([0-9]{1,16})(?:\.([0-9]{1,18}))?$');

  static ({String text, BigInt units, int places})? _parse(Object? value) {
    if (value is! String || value.length > 35) return null;
    final parsed = _decimal.firstMatch(value);
    if (parsed == null || parsed.end != value.length) return null;
    final fraction = parsed[2] ?? '';
    return (text: value, places: fraction.length, units: BigInt.parse(
      '${parsed[1]}${fraction.padRight(18, '0')}',
    ));
  }

  static PreviewSpot24hWindow? _decode(Map<String, dynamic> data, int end) {
    final start = data['openTime'], count = data['count'];
    if (start is! int || start <= 0 ||
        end > 253402300799999 ||
        end - start != const Duration(days: 1).inMilliseconds ||
        count is! int || count < 0 || count > 9007199254740991) return null;
    final open = _parse(data['openPrice']), high = _parse(data['highPrice']),
        low = _parse(data['lowPrice']), last = _parse(data['lastPrice']),
        base = _parse(data['volume']), quote = _parse(data['quoteVolume']);
    if (open == null || high == null || low == null || last == null ||
        base == null || quote == null || low.units.sign <= 0 ||
        open.units < low.units || open.units > high.units ||
        last.units < low.units || last.units > high.units ||
        (count == 0 && (base.units.sign != 0 || quote.units.sign != 0)) ||
        (count > 0 && (base.units.sign <= 0 || quote.units.sign <= 0))) return null;
    final firstId = data['firstId'], lastId = data['lastId'];
    final printRange = count > 0 && firstId is int && lastId is int &&
        firstId >= 0 && lastId >= firstId && lastId <= 9007199254740991 &&
        lastId - firstId + 1 == count
        ? (first: firstId, last: lastId)
        : null;
    final average = _parse(data['weightedAvgPrice']);
    String? weightedAverage;
    if (count > 0 && average != null && average.units >= low.units &&
        average.units <= high.units) {
      // With both operands in 10^-18 units this compares exact products.
      // Allow less than one displayed price unit for provider rounding.
      final turnover = quote.units * BigInt.from(10).pow(18);
      final quantum = BigInt.from(10).pow(18 - average.places);
      if ((average.units * base.units - turnover).abs() < quantum * base.units) {
        weightedAverage = average.text;
      }
    }
    return PreviewSpot24hWindow._(
      startTime: start, open: open.text, high: high.text, low: low.text,
      last: last.text, baseVolume: base.text, quoteVolume: quote.text,
      tradeCount: count, weightedAverage: weightedAverage, printRange: printRange,
    );
  }
}

enum PreviewSpotFailureKind { network, timeout, access, rateLimit, invalid }

final class PreviewSpotFailure implements Exception {
  const PreviewSpotFailure(this.kind);
  final PreviewSpotFailureKind kind;

  bool get requiresManualRetry =>
      kind == PreviewSpotFailureKind.access ||
      kind == PreviewSpotFailureKind.rateLimit;

  String label(BuildContext context) => switch (kind) {
    PreviewSpotFailureKind.network => previewLabel(context,
        'تعذّر الاتصال بمصدر الأسعار.', 'Could not reach the price provider.'),
    PreviewSpotFailureKind.timeout => previewLabel(context,
        'لم يستجب مصدر الأسعار في الوقت المحدد.', 'The price provider timed out.'),
    PreviewSpotFailureKind.access => previewLabel(context,
        'مصدر الأسعار لا يسمح بالوصول من هذا الاتصال.',
        'The price provider did not allow access from this connection.'),
    PreviewSpotFailureKind.rateLimit => previewLabel(context,
        'مصدر الأسعار يحدّ الطلبات. أعد المحاولة لاحقًا.',
        'The price provider is limiting requests. Try again later.'),
    PreviewSpotFailureKind.invalid => previewLabel(context,
        'لم تصل أسعار حديثة قابلة للتحقق.',
        'The provider did not return verifiable recent prices.'),
  };
}

final class PreviewSpotHealth extends StatelessWidget {
  const PreviewSpotHealth({
    super.key, required this.refreshing, required this.quotes, this.failure, this.tickerCaption,
  });

  final bool refreshing;
  final int quotes;
  final PreviewSpotFailure? failure;
  final String? tickerCaption;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final state = refreshing
        ? l('جارٍ تحديث بيانات Binance Spot…', 'Refreshing Binance Spot data…')
        : quotes > 0
            ? l('لقطات أسعار Binance Spot · $quotes', 'Binance Spot snapshots · $quotes')
            : l('لا توجد أسعار حديثة من Binance Spot.', 'No recent Binance Spot prices.');
    final palette = PreviewPalette.of(context);
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 4),
        child: Text(
          [state, if (tickerCaption case final label?) label,
            if (failure case final issue?) issue.label(context)].join('\n'),
          key: const Key('preview34-spot-health'),
          style: TextStyle(color: palette.muted, fontSize: 12),
        ),
      ),
    );
  }
}

final class PreviewSpotStats {
  PreviewSpotStats({
    http.Client? client,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;
  final http.Client _client;
  final DateTime Function() _clock;
  final Duration timeout;
  final _inFlight = <Completer<void>>{};
  bool _closed = false;
  static const _byteLimit = 16384;

  Future<PreviewMarketStat> load(String symbol) async {
    if (_closed) throw StateError('Preview ticker is closed');
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) {
      throw const FormatException('Ticker outside preview allowlist');
    }
    final abort = Completer<void>();
    _inFlight.add(abort);
    final request =
        http.AbortableRequest(
            'GET',
            Uri.https('data-api.binance.vision', '/api/v3/ticker/24hr', {
              'symbol': symbol,
            }),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers['accept'] = 'application/json'
          ..headers['cache-control'] = 'no-cache';
    try {
      return await _read(request, symbol).timeout(timeout);
    } on TimeoutException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.timeout);
    } on FormatException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
    } on http.ClientException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.network);
    } finally {
      _inFlight.remove(abort);
      if (!abort.isCompleted) abort.complete();
    }
  }

  /// Read at most twenty page-visible public spot tickers in one request.
  /// A missing row is unavailable; a cross-symbol or duplicate row invalidates
  /// the entire bounded response. No key, alternate host or implicit retries.
  Future<Map<String, PreviewMarketStat>> loadVisible(
    Iterable<TradeSymbol> symbols,
  ) async {
    if (_closed) throw StateError('Preview ticker is closed');
    final admitted = <String, TradeSymbol>{};
    for (final symbol in symbols) {
      if (!symbol.admittedPublicSpotFeed ||
          admitted.containsKey(symbol.code) || admitted.length >= 20) {
        throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
      }
      admitted[symbol.code] = symbol;
    }
    if (admitted.isEmpty) return const {};
    final abort = Completer<void>();
    _inFlight.add(abort);
    final request = http.AbortableRequest(
      'GET',
      Uri.https('data-api.binance.vision', '/api/v3/ticker/24hr',
          {'symbols': jsonEncode(admitted.keys.toList())}),
      abortTrigger: abort.future,
    )..followRedirects = false
      ..headers['accept'] = 'application/json'
      ..headers['cache-control'] = 'no-cache';
    try {
      final wire = await _fetch(request, 320 * 1024).timeout(timeout);
      if (wire is! List || wire.length > admitted.length) {
        throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
      }
      final result = <String, PreviewMarketStat>{};
      final seen = <String>{};
      final now = _clock().millisecondsSinceEpoch;
      for (final record in wire) {
        final code = record is Map<String, dynamic> ? record['symbol'] : null;
        if (code is! String || !admitted.containsKey(code) || !seen.add(code)) {
          throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
        }
        try {
          result[code] = PreviewMarketStat.decode(code, record, now,
              admission: admitted[code]);
        } on FormatException {
          // One stale or incorrectly shaped quote is not a price.
        }
      }
      if (result.isEmpty) throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
      return Map.unmodifiable(result);
    } on TimeoutException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.timeout);
    } on FormatException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
    } on http.ClientException {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.network);
    } finally {
      _inFlight.remove(abort);
      if (!abort.isCompleted) abort.complete();
    }
  }

  Future<PreviewMarketStat> _read(http.AbortableRequest request, String symbol) async {
    final wire = await _fetch(request, _byteLimit);
    return PreviewMarketStat.decode(symbol, wire, _clock().millisecondsSinceEpoch);
  }

  Future<Object?> _fetch(http.AbortableRequest request, int byteLimit) async {
    final response = await _client.send(request);
    // No alternate host, retry or redirect after any provider response.
    final status = response.statusCode;
    if (status == 403 || status == 451) {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.access);
    }
    if (status == 418 || status == 429) {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.rateLimit);
    }
    if (status != 200 || (response.contentLength ?? 0) > byteLimit) {
      throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > byteLimit) {
        throw const FormatException('Ticker unavailable');
      }
      bytes.addAll(chunk);
    }
    if (_closed) throw StateError('Preview ticker is closed');
    return jsonDecode(utf8.decode(bytes));
  }

  void close() {
    _closed = true;
    for (final abort in _inFlight) {
      if (!abort.isCompleted) abort.complete();
    }
    _client.close();
  }
}

/// The clock and symbol identity are checked exactly once per rendered table.
/// Sort comparisons never depend on a live clock or retry a quote read.
List<({TradeSymbol symbol, PreviewMarketStat? stat})> previewMarketSnapshot(
  Iterable<TradeSymbol> symbols,
  Map<String, PreviewMarketStat> quotes,
  int sampledAt, {
  required PreviewMarketSort sort,
  required bool descending,
}) {
  final rows = symbols.map((symbol) {
    final quote = quotes[symbol.code];
    final stat =
        symbol.source == TradeSource.binance &&
            quote != null &&
            quote.symbol == symbol.code &&
            quote.closeTime > 0 &&
            quote.last.isFinite &&
            quote.last > 0 &&
            quote.changePercent.isFinite &&
            quote.changePercent >= -100 &&
            quote.freshAt(sampledAt)
        ? quote
        : null;
    return (symbol: symbol, stat: stat);
  }).toList();
  if (sort != PreviewMarketSort.listed) {
    rows.sort((a, b) {
      final ac = a.symbol.code, bc = b.symbol.code;
      final x = a.stat, y = b.stat;
      if (sort != PreviewMarketSort.symbol && (x == null || y == null)) {
        if (x == null && y == null) return ac.compareTo(bc);
        return x == null ? 1 : -1;
      }
      final order = switch (sort) {
        PreviewMarketSort.symbol => ac.compareTo(bc),
        PreviewMarketSort.price => x!.last.compareTo(y!.last),
        PreviewMarketSort.change => x!.changePercent.compareTo(
          y!.changePercent,
        ),
        PreviewMarketSort.listed => 0,
      };
      return order == 0
          ? ac.compareTo(bc)
          : descending
          ? -order
          : order;
    });
  }
  return List.unmodifiable(rows);
}

const _english = {
  'XAUUSD': 'Gold / US Dollar',
  'EURUSD': 'Euro / US Dollar',
  'GBPUSD': 'Pound / US Dollar',
  'USDJPY': 'US Dollar / Yen',
  'BTCUSDT': 'Bitcoin / Tether',
  'ETHUSDT': 'Ethereum / Tether',
};

String previewInstrumentTitle(BuildContext context, TradeSymbol symbol) =>
    previewLabel(context, symbol.title, _english[symbol.code] ?? symbol.code);

String previewVenue(TradeSymbol symbol) =>
    symbol.source == TradeSource.binance ? 'Binance Spot' : 'cTrader';

String previewKind(BuildContext context, InstrumentKind? category) =>
    switch (category) {
      null => previewLabel(context, 'الكل', 'All'),
      InstrumentKind.crypto => previewLabel(context, 'عملات رقمية', 'Crypto'),
      InstrumentKind.forex => previewLabel(context, 'عملات', 'Forex'),
      InstrumentKind.gold => previewLabel(context, 'معادن', 'Metals'),
      InstrumentKind.equityIndex => previewLabel(context, 'مؤشرات', 'Indices'),
      InstrumentKind.brokerMarket =>
        previewLabel(context, 'أسواق الوسيط', 'Broker markets'),
    };

bool previewMatches(TradeSymbol symbol, String query) {
  final needle = query.toLowerCase().trim();
  return [
    symbol.code,
    symbol.title,
    _english[symbol.code] ?? '',
    previewVenue(symbol),
    if (symbol.brokerCategory case final category?) category,
    if (symbol.brokerAssetClass case final assetClass?) assetClass,
  ].any((x) => x.toLowerCase().contains(needle));
}

class PreviewMarketFilters extends StatelessWidget {
  const PreviewMarketFilters({
    super.key,
    required this.selected,
    required this.onSelect,
    this.includeIndices = false,
    this.includeBrokerMarkets = false,
  });
  final bool includeIndices, includeBrokerMarkets;
  final InstrumentKind? selected;
  final ValueChanged<InstrumentKind?> onSelect;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final kind in <InstrumentKind?>[
          null,
          InstrumentKind.crypto,
          InstrumentKind.forex,
          InstrumentKind.gold,
          if (includeIndices) InstrumentKind.equityIndex,
          if (includeBrokerMarkets) InstrumentKind.brokerMarket,
        ])
          PreviewAction(
            key: ValueKey('market-filter-${kind?.name ?? 'all'}'),
            label: previewKind(context, kind),
            showLabel: true,
            selected: selected == kind,
            onPressed: () => onSelect(kind),
          ),
      ],
    ),
  );
}
