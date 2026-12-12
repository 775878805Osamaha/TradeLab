import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_picker.dart';

List<String> codes(String text, {InstrumentKind? category}) =>
    previewFindSymbols(text, category: category).map((s) => s.code).toList();

void main() {
  test('exact and prefix queries preserve catalog identities', () {
    expect(codes('  xau / usd '), ['XAUUSD']);
    expect(codes('btc').first, 'BTCUSDT');
    expect(codes(' US Dollar Gold '), ['XAUUSD']);
    expect(codes('الذهب'), ['XAUUSD']);
    expect(codes(''), tradeSymbols.map((s) => s.code).toList());
    expect(codes('...'), isEmpty);
  });

  test('venue-qualified search never reassigns the instrument', () {
    expect(codes('cTrader:XAU/USD'), ['XAUUSD']);
    expect(codes('BINANCE:BTCUSDT'), ['BTCUSDT']);
    expect(codes('BINANCE:XAUUSD'), isEmpty);
    expect(codes('unknown:XAUUSD'), isEmpty);
    expect(codes(':XAUUSD'), isEmpty);
    expect(codes('cTrader:xau:usd'), isEmpty);
    expect(codes('xauusd', category: InstrumentKind.crypto), isEmpty);
  });
}
