import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'tradelab_data.dart';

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
      if (row is! Map<String, dynamic> ||
          row['status'] != 'TRADING' ||
          row['isSpotTradingAllowed'] != true ||
          row['quoteAsset'] != 'USDT') continue;
      final base = row['baseAsset'];
      final code = row['symbol'];
      if (base is! String ||
          !_asset.hasMatch(base) ||
          code is! String ||
          code != '${base}USDT' ||
          base == 'USDT') {
        continue;
      }
      // The watchlist v1 stores bare codes; never admit an ambiguous broker code.
      if (tradeSymbols
          .any((s) => s.source != TradeSource.binance && s.code == code)) {
        continue;
      }
      if (output.containsKey(code) || output.length >= maxSpotRows) {
        throw const FormatException(
            'Duplicate pair or catalog capacity exceeded');
      }
      final known = tradeSymbols
          .where((s) => s.source == TradeSource.binance && s.code == code);
      output[code] = TradeSymbol(
        code,
        known.isEmpty ? '$base / USDT' : known.single.title,
        InstrumentKind.crypto,
        TradeSource.binance,
        spotCatalogAdmitted: true,
      );
    }
    if (output.isEmpty)
      throw const FormatException('No qualified USDT spot markets');
    final sorted = output.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    return List.unmodifiable(sorted);
  }

  Future<List<TradeSymbol>> load() async {
    if (_closed || _active != null)
      throw StateError('Catalog request unavailable');
    final lease = _active = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      Uri.https('data-api.binance.vision', '/api/v3/exchangeInfo', {
        'permissions': 'SPOT',
        'showPermissionSets': 'false',
        'symbolStatus': 'TRADING'
      }),
      abortTrigger: lease.future,
    )
      ..followRedirects = false
      ..headers['accept'] = 'application/json';
    try {
      final result = await _read(request).timeout(timeout);
      if (_closed || !identical(lease, _active)) {
        throw StateError('Catalog request retired');
      }
      return result;
    } finally {
      if (identical(_active, lease)) _active = null;
      if (!lease.isCompleted) lease.complete();
    }
  }

  Future<List<TradeSymbol>> _read(http.AbortableRequest request) async {
    final response = await _client.send(request);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > maxBodyBytes) {
      throw FormatException(
          'Spot catalog unavailable (HTTP ${response.statusCode})');
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (data.length + chunk.length > maxBodyBytes) {
        throw const FormatException('Catalog stream exceeds its bound');
      }
      data.add(chunk);
    }
    return List.unmodifiable(await compute(decode, data.takeBytes()));
  }

  void close() {
    _closed = true;
    final lease = _active;
    if (lease != null && !lease.isCompleted) lease.complete();
    _client.close();
  }
}
