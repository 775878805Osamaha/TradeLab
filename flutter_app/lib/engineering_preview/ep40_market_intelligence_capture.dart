import 'dart:convert';

/// Local projection of quant_lab/public_intelligence.py. The reported hash
/// describes provider bytes that are absent from this file. Never authenticate
/// a provider, infer live freshness or grant execution from this projection.
final class Ep40MarketCapture {
  const Ep40MarketCapture._(this.query, this.received, this.sourceHash, this.rows, this.checkedAtMs);
  final String query;
  final DateTime received;
  final int checkedAtMs;

  // Mirrors public_intelligence.depth_is_fresh at the import instant only.
  // The viewer never promotes a snapshot to a live feed.
  bool? get withinDepthWindowAtImport {
    final first = rows.first;
    if (first is! Ep40Depth) return null;
    return checkedAtMs - first.eventTime.millisecondsSinceEpoch <= 5000;
  }

  final String sourceHash;
  final List<Ep40MarketObservation> rows;
  static const maxBytes = 2000000;
  static const _events =
      'https://gamma-api.polymarket.com/markets?active=true&closed=false&limit=5';
  static const _book = 'https://clob.polymarket.com/book?token_id=';
  static const _info = 'https://api.hyperliquid.xyz/info';

  bool get prediction => query == 'events' || query == 'outcome_depth';

  static Ep40MarketCapture parse(String input, {required int nowMs}) {
    final doc = _map(_decode(input), const {
      'product', 'query', 'source', 'received_ms', 'sha256', 'rows',
      'use', 'live_qualified',
    });
    final query = _text(doc['query'], 16);
    final prediction = query == 'events' || query == 'outcome_depth';
    final expected = prediction ? 'prediction_contract' : 'perpetual';
    final received = _stamp(doc['received_ms'], nowMs);
    final hash = _text(doc['sha256'], 64);
    if (doc['use'] != 'offline_research_only' || doc['live_qualified'] != false) {
      _reject(Ep40CaptureFault.scope);
    }
    if (doc['product'] != expected) _reject(Ep40CaptureFault.source);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) _reject();
    final seen = <String>{};
    final rows = <Ep40MarketObservation>[];
    switch (query) {
      case 'events':
        if (doc['source'] != _events) _reject(Ep40CaptureFault.source);
        final tokens = <String>{};
        for (final raw in _list(doc['rows'], 5)) {
          final item = _map(raw, const {
            'market_id', 'question', 'updated', 'resolution_source', 'rules',
            'closed', 'volume', 'liquidity', 'outcomes',
          });
          final id = _id(item['market_id'], 25);
          if (!seen.add(id) || item['closed'] != false) _reject(Ep40CaptureFault.identity);
          final updated = _text(item['updated'], 48);
          final parsed = _updated(updated, received);
          final outcomes = <({String label, String price, String token})>[];
          for (final value in _list(item['outcomes'], 64, min: 2)) {
            final row = _map(value, const {'token', 'label', 'contract_price'});
            final token = _id(row['token'], 80);
            if (!tokens.add(token)) _reject(Ep40CaptureFault.identity);
            outcomes.add((
              label: _text(row['label'], 256),
              price: _amount(row['contract_price'], capped: true).raw,
              token: token,
            ));
          }
          rows.add(Ep40Event._(
            _text(item['question'], 1024), id, parsed,
            _optional(item['rules'], 32768), _optional(item['resolution_source'], 2048),
            _amount(item['volume']).raw, _amount(item['liquidity']).raw,
            List.unmodifiable(outcomes),
          ));
        }
      case 'perpetuals':
        if (doc['source'] != _info) _reject(Ep40CaptureFault.source);
        for (final raw in _list(doc['rows'], 4096)) {
          final row = _map(raw, const {
            'asset', 'mark', 'funding', 'open_interest', 'day_notional',
          });
          final symbol = _text(row['asset'], 40);
          if (!seen.add(symbol)) _reject(Ep40CaptureFault.identity);
          rows.add(Ep40Perpetual._(
            symbol, _amount(row['mark'], positive: true).raw,
            _amount(row['funding'], signed: true).raw,
            _amount(row['open_interest']).raw, _amount(row['day_notional']).raw,
          ));
        }
      case 'btc_depth':
      case 'outcome_depth':
        final row = _map(_list(doc['rows'], 1).single, const {
          'event_ms', 'instrument', 'spread', 'bids', 'asks',
        });
        final instrument = prediction ? _id(row['instrument'], 80) : 'BTC';
        if (row['instrument'] != instrument ||
            doc['source'] != (prediction ? '$_book$instrument' : _info)) {
          _reject(Ep40CaptureFault.source);
        }
        final spread = _amount(row['spread'], positive: true);
        final bids = _side(row['bids'], bid: true, prediction: prediction);
        final asks = _side(row['asks'], bid: false, prediction: prediction);
        if (asks.first.units - bids.first.units != spread.units) {
          _reject(Ep40CaptureFault.book);
        }
        rows.add(Ep40Depth._(
          instrument, _utc(_stamp(row['event_ms'], received)),
          spread.raw, bids, asks,
        ));
      default:
        _reject();
    }
    return Ep40MarketCapture._(query, _utc(received), hash, List.unmodifiable(rows), nowMs);
  }
}

sealed class Ep40MarketObservation {
  const Ep40MarketObservation(this.name);
  final String name;
}

final class Ep40Perpetual extends Ep40MarketObservation {
  const Ep40Perpetual._(super.name, this.mark, this.funding, this.openInterest, this.dayNotional);
  final String mark, funding, openInterest, dayNotional;
}

final class Ep40Event extends Ep40MarketObservation {
  const Ep40Event._(super.name, this.marketId, this.updated, this.rules, this.resolutionSource,
      this.volume, this.liquidity, this.outcomes);
  final String marketId, volume, liquidity;
  final DateTime updated;
  final String? rules, resolutionSource;
  final List<({String label, String price, String token})> outcomes;
}

typedef Ep40DepthLevel = ({String price, String size, BigInt units});

final class Ep40Depth extends Ep40MarketObservation {
  const Ep40Depth._(super.name, this.eventTime, this.spread, this.bids, this.asks);
  final DateTime eventTime;
  final String spread;
  final List<Ep40DepthLevel> bids, asks;
}

enum Ep40CaptureFault { malformed, timing, source, scope, identity, book, limit }

final class Ep40CaptureError extends FormatException {
  const Ep40CaptureError(this.fault) : super('Invalid public snapshot');
  final Ep40CaptureFault fault;
}

Never _reject([Ep40CaptureFault fault = Ep40CaptureFault.malformed]) =>
    throw Ep40CaptureError(fault);

DateTime _updated(String value, int ceiling) {
  // DateTime.tryParse otherwise normalizes overflowing days and hours.
  final parts = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[T ](?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d'
      r'(?:\.\d{1,9})?(?:Z|[-+](?:[01]\d|2[0-3]):[0-5]\d)$').firstMatch(value);
  final parsed = DateTime.tryParse(value);
  if (parts == null || parsed == null || !parsed.isUtc ||
      parsed.millisecondsSinceEpoch <= 0 || parsed.millisecondsSinceEpoch > ceiling) {
    _reject(Ep40CaptureFault.timing);
  }
  final month = int.parse(parts[2]!);
  final day = int.parse(parts[3]!);
  final date = DateTime.utc(int.parse(parts[1]!), month, day);
  if (date.month != month || date.day != day) _reject(Ep40CaptureFault.timing);
  return parsed;
}

DateTime _utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

int _stamp(Object? raw, int ceiling) {
  if (raw is! int || raw <= 0 || raw > ceiling || raw > 253402300799999) {
    _reject(Ep40CaptureFault.timing);
  }
  return raw;
}

Map<String, dynamic> _map(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> || value.length != keys.length ||
      !keys.every(value.containsKey)) {
    _reject();
  }
  return value;
}

List<dynamic> _list(Object? value, int max, {int min = 1}) {
  if (value is! List || value.length < min || value.length > max) _reject();
  return value;
}

final _unsafe = RegExp(r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]');

String _text(Object? raw, int length) {
  if (raw is! String || raw.isEmpty || raw.length > length ||
      raw != raw.trim() || _unsafe.hasMatch(raw)) {
    _reject();
  }
  return raw;
}

String? _optional(Object? raw, int length) {
  if (raw == null || raw == '') return null;
  if (raw is! String || raw.length > length) _reject();
  final clean = raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  return clean.isEmpty ? null : _text(clean, length);
}

String _id(Object? raw, int max) {
  final value = _text(raw, max);
  if (!RegExp(r'^[0-9]+$').hasMatch(value)) _reject();
  return value;
}

// Use 24 decimal places throughout. Python Decimal may emit an exponent
// for small values. Double conversion can hide a crossed or altered book.
final _decimal = RegExp(r'^(-?)(0|[1-9][0-9]{0,23})(?:\.([0-9]{1,24}))?(?:E-([0-9]{1,2}))?$');
final _scale = BigInt.from(10).pow(24);

({String raw, BigInt units}) _amount(Object? input,
    {bool positive = false, bool capped = false, bool signed = false}) {
  final raw = _text(input, 55);
  final match = _decimal.firstMatch(raw);
  if (match == null || (!signed && match[1] == '-')) _reject();
  final fraction = match[3] ?? '';
  final shift = 24 - fraction.length - int.parse(match[4] ?? '0');
  if (shift < 0) _reject();
  final units = BigInt.parse('${match[1]}${match[2]}$fraction', radix: 10) *
      BigInt.from(10).pow(shift);
  if ((positive && units <= BigInt.zero) || (capped && units > _scale)) _reject();
  return (raw: raw, units: units);
}

List<Ep40DepthLevel> _side(Object? raw, {required bool bid, required bool prediction}) {
  final out = <Ep40DepthLevel>[];
  for (final entry in _list(raw, 10000)) {
    final pair = _list(entry, 2, min: 2);
    final price = _amount(pair[0], positive: true, capped: prediction);
    final size = _amount(pair[1], positive: true);
    if (out.isNotEmpty &&
        (bid ? price.units >= out.last.units : price.units <= out.last.units)) {
      _reject(Ep40CaptureFault.book);
    }
    out.add((price: price.raw, size: size.raw, units: price.units));
  }
  return List.unmodifiable(out);
}

Object? _decode(String input) {
  if (input.isEmpty) _reject();
  if (input.length > Ep40MarketCapture.maxBytes ||
      utf8.encode(input).length > Ep40MarketCapture.maxBytes) {
    _reject(Ep40CaptureFault.limit);
  }
  // JSON decoders overwrite duplicate names. Count object members before
  // decoding, ignoring quoted separators and escapes, then compare totals.
  var depth = 0, members = 0;
  var quoted = false;
  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);
    if (quoted && c == 92) {
      i++;
    } else if (c == 34) {
      quoted = !quoted;
    } else if (!quoted) {
      if (c == 123 || c == 91) depth++;
      if (c == 125 || c == 93) depth--;
      if (depth < 0 || depth > 8) _reject();
      if (c == 58) members++;
    }
  }
  if (depth != 0 || quoted) _reject();
  final parsed = jsonDecode(input);
  void count(Object? item) {
    if (item is Map) {
      members -= item.length;
      item.values.forEach(count);
    } else if (item is List) {
      item.forEach(count);
    }
  }
  count(parsed);
  if (members != 0) _reject();
  return parsed;
}
