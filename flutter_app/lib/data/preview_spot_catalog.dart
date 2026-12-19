import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'tradelab_data.dart';

enum PreviewSpotCatalogFailureKind {
  network,
  timeout,
  access,
  rateLimit,
  invalid
}

final class PreviewSpotCatalogFailure implements Exception {
  const PreviewSpotCatalogFailure(this.kind);
  final PreviewSpotCatalogFailureKind kind;

  bool get requiresManualRetry =>
      kind == PreviewSpotCatalogFailureKind.access ||
      kind == PreviewSpotCatalogFailureKind.rateLimit;

  @override
  String toString() => 'Binance Spot catalog: ${kind.name}';
}

/// Display and public-feed admission for active, ASCII USDT spot pairs.
/// Never enables paper execution, owner APIs, or private archive access.
final class PreviewSpotCatalog {
  PreviewSpotCatalog({
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;
  Completer<void>? _active;
  bool _closed = false;

  static const maxBodyBytes = 8 * 1024 * 1024;
  static const maxProviderRows = 8000;
  static const maxSpotRows = 1200;
  static final _asset = RegExp(r'^[A-Z0-9]{1,16}$');

  static List<TradeSymbol> decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBodyBytes) {
      throw const FormatException('Catalog payload exceeds its bound');
    }
    final raw = jsonDecode(utf8.decode(bytes));
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Catalog response is not an object');
    }
    final rows = raw['symbols'];
    if (rows is! List || rows.isEmpty || rows.length > maxProviderRows) {
      throw const FormatException('Invalid catalog row count');
    }
    final output = <String, TradeSymbol>{};
    for (final row in rows) {
      final admitted = _admit(row);
      if (admitted == null) continue;
      if (output.containsKey(admitted.code) || output.length >= maxSpotRows) {
        throw const FormatException(
            'Duplicate pair or catalog capacity exceeded');
      }
      output[admitted.code] = admitted;
    }
    if (output.isEmpty)
      throw const FormatException('No qualified USDT spot markets');
    final sorted = output.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    return List.unmodifiable(sorted);
  }

  static final _decimal = RegExp(r'^[0-9]{1,16}(?:\.[0-9]{1,16})?$');

  // PRICE_FILTER and LOT_SIZE describe increments, not binary doubles
  // or the provider's often padded asset-precision counters.
  static int? _incrementDigits(Object? raw, String type, String step) {
    if (raw is! List || raw.length > 64) return null;
    final matches = raw.whereType<Map<String, dynamic>>()
        .where((row) => row['filterType'] == type);
    if (matches.length != 1) return null;
    final token = matches.single[step];
    if (token is! String || !_decimal.hasMatch(token) ||
        token.codeUnits.every((c) => c == 46 || c == 48)) return null;
    final point = token.indexOf('.');
    if (point < 0) return 0;
    var last = token.length - 1;
    while (last > point && token.codeUnitAt(last) == 48) {
      last--;
    }
    final digits = last - point;
    return digits <= 12 ? digits : null;
  }

  static TradeSymbol? _admit(Object? row) {
    if (row is! Map<String, dynamic> ||
        row['status'] != 'TRADING' ||
        row['isSpotTradingAllowed'] != true ||
        row['quoteAsset'] != 'USDT') return null;
    final base = row['baseAsset'];
    final code = row['symbol'];
    if (base is! String ||
        !_asset.hasMatch(base) ||
        code != '${base}USDT' ||
        base == 'USDT') return null;
    final canonical = code as String;
    // Saved watchlists cannot safely admit a conflicting broker code.
    if (tradeSymbols
        .any((s) => s.source != TradeSource.binance && s.code == canonical))
      return null;
    final known = tradeSymbols
        .where((s) => s.source == TradeSource.binance && s.code == canonical);
    return TradeSymbol(
      canonical,
      known.isEmpty ? '$base / USDT' : known.single.title,
      InstrumentKind.crypto,
      TradeSource.binance,
      spotCatalogAdmitted: true,
      spotPriceDigits: _incrementDigits(row['filters'], 'PRICE_FILTER', 'tickSize'),
      spotQuantityDigits: _incrementDigits(row['filters'], 'LOT_SIZE', 'stepSize'),
    );
  }

  Future<List<TradeSymbol>> load() => _load(
        Uri.https('data-api.binance.vision', '/api/v3/exchangeInfo', {
          'permissions': 'SPOT',
          'showPermissionSets': 'false',
          'symbolStatus': 'TRADING',
        }),
        (response) async {
          if (response.statusCode != 200) {
            throw const PreviewSpotCatalogFailure(
                PreviewSpotCatalogFailureKind.invalid);
          }
          final bytes = await _bytes(response, maxBodyBytes);
          return List<TradeSymbol>.unmodifiable(await compute(decode, bytes));
        },
      );

  /// Fast path for an explicit, canonical USDT Spot pair. This does not
  /// download the entire universe or treat an unverified local name as active.
  Future<TradeSymbol?> loadExact(String canonicalCode) async {
    if (!canonicalCode.endsWith('USDT') ||
        canonicalCode.length <= 4 ||
        !_asset
            .hasMatch(canonicalCode.substring(0, canonicalCode.length - 4)) ||
        canonicalCode == 'USDTUSDT') {
      throw const FormatException('Expected a canonical public USDT pair');
    }
    return _load<TradeSymbol?>(
      Uri.https('data-api.binance.vision', '/api/v3/exchangeInfo', {
        'symbol': canonicalCode,
        'showPermissionSets': 'false',
      }),
      (response) async {
        if (response.statusCode != 200 && response.statusCode != 400) {
          throw const PreviewSpotCatalogFailure(
              PreviewSpotCatalogFailureKind.invalid);
        }
        final bytes = await _bytes(response, 96 * 1024);
        final wire = jsonDecode(utf8.decode(bytes));
        if (wire is! Map<String, dynamic>) {
          throw const FormatException('Invalid exact catalog envelope');
        }
        if (response.statusCode == 400 && wire['code'] == -1121) return null;
        final rows = wire['symbols'];
        if (response.statusCode != 200 ||
            rows is! List ||
            rows.length != 1 ||
            rows.single is! Map<String, dynamic> ||
            (rows.single as Map<String, dynamic>)['symbol'] != canonicalCode) {
          throw const FormatException('Exact catalog identity mismatch');
        }
        final row = rows.single as Map<String, dynamic>;
        if (row['baseAsset'] is! String ||
            row['quoteAsset'] is! String ||
            '${row['baseAsset']}${row['quoteAsset']}' != canonicalCode ||
            row['status'] is! String ||
            row['isSpotTradingAllowed'] is! bool) {
          throw const FormatException(
              'Exact catalog admission fields are malformed');
        }
        return _admit(row);
      },
    );
  }

  Future<T> _load<T>(
      Uri uri, Future<T> Function(http.StreamedResponse) decodeResponse) async {
    if (_closed || _active != null)
      throw StateError('Catalog request unavailable');
    final lease = _active = Completer<void>();
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: lease.future)
          ..followRedirects = false
          ..headers['accept'] = 'application/json'
          ..headers['cache-control'] = 'no-cache';
    Future<T> read() async {
      final response = await _client.send(request);
      switch (response.statusCode) {
        case 403 || 451:
          throw const PreviewSpotCatalogFailure(
              PreviewSpotCatalogFailureKind.access);
        case 418 || 429:
          throw const PreviewSpotCatalogFailure(
              PreviewSpotCatalogFailureKind.rateLimit);
      }
      return decodeResponse(response);
    }

    try {
      final result = await read().timeout(timeout);
      if (_closed || !identical(lease, _active)) {
        throw StateError('Catalog request retired');
      }
      return result;
    } on TimeoutException {
      throw const PreviewSpotCatalogFailure(
          PreviewSpotCatalogFailureKind.timeout);
    } on http.ClientException {
      throw const PreviewSpotCatalogFailure(
          PreviewSpotCatalogFailureKind.network);
    } on FormatException {
      throw const PreviewSpotCatalogFailure(
          PreviewSpotCatalogFailureKind.invalid);
    } finally {
      if (identical(_active, lease)) _active = null;
      if (!lease.isCompleted) lease.complete();
    }
  }

  Future<Uint8List> _bytes(http.StreamedResponse response, int limit) async {
    if ((response.contentLength ?? 0) > limit) {
      throw const FormatException('Catalog response exceeds its bound');
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (data.length + chunk.length > limit) {
        throw const FormatException('Catalog stream exceeds its bound');
      }
      data.add(chunk);
    }
    return data.takeBytes();
  }

  void close() {
    _closed = true;
    final lease = _active;
    if (lease != null && !lease.isCompleted) lease.complete();
    _client.close();
  }
}
