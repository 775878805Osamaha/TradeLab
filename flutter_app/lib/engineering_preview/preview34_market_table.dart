import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../data/tradelab_data.dart';
import 'preview34_ui.dart';

/// Display-only Binance Spot rolling statistics, not execution quotes.
final class PreviewMarketStat {
  const PreviewMarketStat(
      this.symbol, this.last, this.changePercent, this.closeTime);
  final String symbol;
  final double last, changePercent;
  final int closeTime;

  static PreviewMarketStat decode(String expected, Object? data, int now) {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(expected) ||
        data is! Map<String, dynamic> ||
        data['symbol'] != expected) {
      throw const FormatException('Ticker source or identity mismatch');
    }
    final last = double.tryParse('${data['lastPrice']}');
    final pct = double.tryParse('${data['priceChangePercent']}');
    final end = data['closeTime'];
    if (end is! int ||
        end <= 0 ||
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
    return PreviewMarketStat(expected, last, pct, end);
  }

  bool freshAt(int now) => now - closeTime <= 90000 && closeTime - now <= 5000;
}

final class PreviewSpotStats {
  PreviewSpotStats({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  Future<PreviewMarketStat> load(String symbol) async {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) {
      throw const FormatException('Ticker outside preview allowlist');
    }
    final response = await _client.get(
        Uri.https('api.binance.com', '/api/v3/ticker/24hr', {'symbol': symbol}),
        headers: const {'accept': 'application/json'});
    if (response.statusCode != 200 || response.bodyBytes.length > 16384) {
      throw const FormatException('Ticker unavailable');
    }
    return PreviewMarketStat.decode(symbol, jsonDecode(response.body),
        DateTime.now().millisecondsSinceEpoch);
  }

  void close() => _client.close();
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
    };

bool previewMatches(TradeSymbol symbol, String query) {
  final needle = query.toLowerCase().trim();
  return [
    symbol.code,
    symbol.title,
    _english[symbol.code] ?? '',
    previewVenue(symbol)
  ].any((x) => x.toLowerCase().contains(needle));
}

class PreviewMarketFilters extends StatelessWidget {
  const PreviewMarketFilters(
      {super.key, required this.selected, required this.onSelect});
  final InstrumentKind? selected;
  final ValueChanged<InstrumentKind?> onSelect;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final kind in <InstrumentKind?>[
            null,
            InstrumentKind.crypto,
            InstrumentKind.forex,
            InstrumentKind.gold
          ])
            PreviewAction(
                key: ValueKey('market-filter-${kind?.name ?? 'all'}'),
                label: previewKind(context, kind),
                showLabel: true,
                selected: selected == kind,
                onPressed: () => onSelect(kind)),
        ]),
      );
}
