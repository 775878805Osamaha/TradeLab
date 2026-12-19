import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_role_receipt.dart';

/// Checks the stored timeline's linked evidence, not source authenticity.
final class QuantScoutReceipt {
  QuantScoutReceipt._(this.envelope, this.symbol, this.frame, this.open,
      this.close, this.metrics);
  final String envelope, symbol, frame, open, close;
  final Map<String, num?> metrics;

  static const maxBytes = 4096;
  static const metricKeys = {
    'mean_log_return_bps',
    'population_log_return_volatility_bps',
    'atr14_simple_price_units',
    'relative_volume_previous_20',
  };
  static const _minutes = {
    '1m': 1,
    '3m': 3,
    '5m': 5,
    '15m': 15,
    '30m': 30,
    '1h': 60,
    '2h': 120,
    '4h': 240,
    '6h': 360,
    '8h': 480,
    '12h': 720,
  };

  static Never _bad() =>
      throw const FormatException('Invalid Market Scout report');
  static String _hash(String s) => sha256.convert(utf8.encode(s)).toString();
  static Map<String, dynamic> _object(Object? v, Set<String> keys) {
    if (v is! Map<String, dynamic> ||
        v.length != keys.length ||
        !keys.every(v.containsKey)) _bad();
    return v;
  }

  static DateTime _time(Object? value) {
    if (value is! String ||
        !RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,6})?\+00:00$')
            .hasMatch(value)) {
      _bad();
    }
    final dt = DateTime.tryParse(value);
    if (dt == null ||
        dt.toIso8601String().substring(0, 19) != value.substring(0, 19)) _bad();
    return dt;
  }

  static QuantScoutReceipt parse(
      String input, QuantIntentReceipt intent, QuantRoleReceipt timeline) {
    if (input.length > maxBytes ||
        utf8.encode(input).length > maxBytes ||
        timeline.experiment != intent.experiment ||
        timeline.stages.length < 2) _bad();
    final wire = _object(jsonDecode(input), {'body', 'sha256', 'witness'});
    final body = wire['body'];
    final witness = wire['witness'];
    if (body is! String ||
        witness is! String ||
        _hash(body) != wire['sha256'] ||
        _hash(witness) != timeline.stages[1].digest) _bad();
    final stage = _object(jsonDecode(witness), {
      'intent',
      'previous',
      'phase',
      'status',
      'bars',
      'open',
      'close',
      'data_sha256',
      'market_profile_sha256',
    });
    final count = stage['bars'];
    if (stage['intent'] != intent.experiment ||
        stage['phase'] is! int ||
        stage['phase'] != 1 ||
        stage['previous'] != timeline.stages.first.digest ||
        stage['status'] != 'observed' ||
        count is! int ||
        count < 400 ||
        count > 100000 ||
        stage['data_sha256'] != intent.developmentData ||
        stage['market_profile_sha256'] != wire['sha256']) _bad();
    final doc = _object(jsonDecode(body), {
      'schema',
      'experiment_sha256',
      'data_sha256',
      'scope',
      'symbol',
      'timeframe',
      'closed_bars',
      'return_observations',
      'open',
      'close_exclusive',
      'metrics',
      'order_flow_available',
      'qualification',
      'paper_eligible',
    });
    final sym = doc['symbol'];
    final frame = doc['timeframe'];
    final minutes = _minutes[frame];
    if (doc['schema'] != 'tradelab.quant.market-scout.v1' ||
        doc['scope'] != 'local_binance_spot_development_only' ||
        doc['experiment_sha256'] != intent.experiment ||
        doc['data_sha256'] != intent.developmentData ||
        sym is! String ||
        !RegExp(r'^[A-Z0-9]{1,32}$').hasMatch(sym) ||
        frame is! String ||
        minutes == null ||
        doc['closed_bars'] is! int ||
        doc['closed_bars'] != 256 ||
        doc['return_observations'] is! int ||
        doc['return_observations'] != 255 ||
        doc['close_exclusive'] != stage['close'] ||
        doc['qualification'] != false ||
        doc['paper_eligible'] != false ||
        doc['order_flow_available'] != false) _bad();
    final open = _time(doc['open']);
    final close = _time(doc['close_exclusive']);
    if (close.difference(open) != Duration(minutes: 256 * minutes) ||
        close.difference(_time(stage['open'])) !=
            Duration(minutes: count * minutes)) _bad();
    final raw = _object(doc['metrics'], metricKeys);
    final metrics = <String, num?>{};
    for (final key in metricKeys) {
      final value = raw[key];
      if (value == null && key == 'relative_volume_previous_20') {
        metrics[key] = null;
        continue;
      }
      if (value is! num ||
          !value.isFinite ||
          (key != 'mean_log_return_bps' && value < 0)) _bad();
      metrics[key] = value;
    }
    return QuantScoutReceipt._(input, sym, frame, open.toIso8601String(),
        close.toIso8601String(), Map.unmodifiable(metrics));
  }
}
