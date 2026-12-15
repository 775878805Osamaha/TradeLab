import 'package:flutter/foundation.dart' show compute;

import 'fixed_tick_renko.dart';
import 'causal_market_event_tape.dart';
import 'market_api.dart';

/// Bricks are synthetic; [ticks] are the original verified BID observations.
final class CTraderBidRenkoSnapshot {
  const CTraderBidRenkoSnapshot._(this.accountId, this.symbol, this.fromMs,
      this.toMs, this.digits, this.tape);

  final String accountId, symbol;
  final int fromMs, toMs, digits;
  final CausalMarketEventTape<MarketTick, RenkoBrick> tape;
  List<MarketTick> get ticks => tape.source;
  List<RenkoBrick> get bricks => tape.events;
}

abstract final class CTraderBidRenko {
  static const maxSourceEvents = 100000;
  // cTrader sends quotes in units of 10^-5; the existing gateway exposes
  // rawE5 / 100000 as a JSON number. A stricter bound than int53 ensures
  // adjacent raw prices have different Float64 values and recover exactly.
  static const _maxRawE5 = 1 << 46;

  static int _priceTicks(double price, int digits) {
    final scaled = price * 100000;
    if (!scaled.isFinite || scaled <= 0 || scaled > _maxRawE5 + .5) {
      throw const MarketDataException('سعر BID خارج نطاق التحويل الدقيق.');
    }
    final rawE5 = scaled.round();
    // Never snap a real price to the instrument precision or absorb a
    // different representable Float64 behind an epsilon.
    if (rawE5 <= 0 || rawE5 > _maxRawE5 || rawE5 / 100000 != price) {
      throw const MarketDataException('لا يمكن استعادة وحدة BID بدقة.');
    }
    if (digits < 5) {
      var divisor = 1;
      for (var i = digits; i < 5; i++) {
        divisor *= 10;
      }
      if (rawE5 % divisor != 0) {
        throw const MarketDataException('سعر BID خارج شبكة دقة الرمز.');
      }
      return rawE5 ~/ divisor;
    }
    var multiplier = 1;
    for (var i = 5; i < digits; i++) {
      multiplier *= 10;
    }
    if (rawE5 > FixedTickRenko.maxExactTickValue ~/ multiplier) {
      throw const MarketDataException('سعر BID خارج نطاق التحويل الدقيق.');
    }
    return rawE5 * multiplier;
  }

  static List<RenkoBrick> _project(
    (FixedTickRenko, List<MarketTick>, int) input,
  ) {
    final (projector, ticks, digits) = input;
    return [
      for (final tick in ticks)
        ...projector.ingest(
          utcMs: tick.timestamp,
          priceTicks: _priceTicks(tick.bid, digits),
        ),
    ];
  }

  static Future<CTraderBidRenkoSnapshot> load(
    MarketApi api, {
    required String token,
    required String accountId,
    required String symbol,
    required int fromMs,
    required int toMs,
    required int boxTicks,
    required int maxBricks,
    required void Function() assertCurrent,
  }) async {
    final projector = FixedTickRenko(boxTicks: boxTicks, maxBricks: maxBricks);
    if (fromMs < 0 ||
        toMs < fromMs ||
        toMs > FixedTickRenko.maxUtcMs ||
        toMs - fromMs > const Duration(days: 6).inMilliseconds) {
      throw ArgumentError('Invalid cTrader BID Renko window');
    }
    assertCurrent();
    final digits = await api.ctraderPriceDigits(
        token: token,
        accountId: accountId,
        symbol: symbol,
        assertCurrent: assertCurrent);
    assertCurrent();
    final ticks = await api.ctraderBidTicksRange(
      token: token,
      accountId: accountId,
      symbol: symbol,
      fromMs: fromMs,
      toMs: toMs,
      requireAccountEcho: true,
      tickLimit: maxSourceEvents,
      assertCurrent: assertCurrent,
    );
    assertCurrent();
    final bricks = await compute(_project, (projector, ticks, digits),
        debugLabel: 'ctrader-bid-renko');
    assertCurrent();
    return CTraderBidRenkoSnapshot._(
        accountId,
        symbol,
        fromMs,
        toMs,
        digits,
        CausalMarketEventTape<MarketTick, RenkoBrick>(
            source: ticks,
            events: bricks,
            timestampOfSource: (tick) => tick.timestamp,
            sourceOrdinalOf: (brick) => brick.sourceOrdinal,
            sourceUtcOf: (brick) => brick.sourceUtcMs));
  }
}
