import '../data/market_api.dart';
import '../data/market_controller.dart';
import '../data/tradelab_data.dart';
import 'paper_journal_controller.dart';
import 'paper_ledger.dart';

abstract interface class PaperQuoteProvider {
  Future<MarketQuote> fetch(TradeSymbol symbol);
}

class LivePaperQuoteProvider implements PaperQuoteProvider {
  const LivePaperQuoteProvider(this.market);
  final MarketController market;

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) => market.paperQuote(symbol);
}

/// Public Binance prices only; this adapter cannot use account credentials.
class BinancePaperQuoteProvider implements PaperQuoteProvider {
  const BinancePaperQuoteProvider();

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    if (symbol.source != TradeSource.binance) {
      throw StateError('Paper simulation requires a Binance market.');
    }
    final api = MarketApi();
    try {
      return await api.binanceQuote(symbol.code);
    } finally {
      api.close();
    }
  }
}

class PreparedPaperQuote {
  PreparedPaperQuote._(
    this.quote,
    this.accountKey,
    this.receivedAtMs,
    this._generation,
    this._issuer,
  );
  final MarketQuote quote;
  final String accountKey;
  final int receivedAtMs;
  final int _generation;
  final PaperTradeService _issuer;
  bool _used = false;
}

/// Executes locally only, at verified current bid/ask (not a broker fill).
/// There is no leverage, margin simulation, slippage or broker commission.
class PaperTradeService {
  PaperTradeService({
    required this.quotes,
    required this.journal,
    int Function()? nowMs,
    this.contextCurrent,
  }) : _nowMs = nowMs ?? _clock;

  final PaperQuoteProvider quotes;
  final PaperJournalController journal;
  final int Function() _nowMs;
  final bool Function()? contextCurrent;

  void _assertCurrent() {
    if (contextCurrent?.call() == false) {
      throw StateError('The chart changed. Reopen the local paper simulator.');
    }
  }

  static int _clock() => DateTime.now().toUtc().millisecondsSinceEpoch;

  Future<PreparedPaperQuote> prepare(TradeSymbol symbol) async {
    _assertCurrent();
    if (!LedgerEntry.usdQuotedSymbols.contains(symbol.code)) {
      throw const FormatException(
        'التداول التجريبي الحالي يدعم الرموز المسعّرة بالدولار فقط.',
      );
    }
    final scope = journal.accountKey;
    final generation = journal.accountGeneration;
    final quote = await quotes.fetch(symbol);
    _assertCurrent();
    final now = _nowMs();
    if (!journal.hasAccountScope(scope, generation) ||
        quote.symbol != symbol.code ||
        quote.source != symbol.source) {
      throw const MarketDataException(
        'تغيّر الحساب أو اختلف مصدر السعر أثناء الطلب.',
      );
    }
    quote.assertFresh(nowMs: now);
    return PreparedPaperQuote._(quote, scope, now, generation, this);
  }

  void _verify(PreparedPaperQuote prepared, TradeSymbol symbol) {
    _assertCurrent();
    final now = _nowMs();
    if (prepared._used ||
        !identical(prepared._issuer, this) ||
        !journal.hasAccountScope(prepared.accountKey, prepared._generation) ||
        prepared.quote.symbol != symbol.code ||
        prepared.quote.source != symbol.source ||
        now < prepared.receivedAtMs ||
        now - prepared.receivedAtMs > 60000) {
      throw StateError('انتهى عرض السعر أو تغيّر الحساب. اطلب سعرًا جديدًا.');
    }
    prepared.quote.assertFresh(nowMs: now);
  }

  Future<void> open({
    required TradeSymbol symbol,
    required PaperSide side,
    required double units,
    required PreparedPaperQuote prepared,
  }) async {
    _verify(prepared, symbol);
    final buy = side == PaperSide.buy;
    final timestamp = _nowMs();
    final record = LedgerEntry(
      id: 0,
      accountKey: prepared.accountKey,
      kind: LedgerKind.openTrade,
      timestampMs: timestamp,
      openedAtMs: timestamp,
      symbol: symbol.code,
      side: side,
      quantity: units,
      entryPrice: prepared.quote.executionPrice(buy: buy),
      fee: 0,
    );
    record.validate();
    // Consume before crossing the storage await; retries require a new quote.
    prepared._used = true;
    await journal.add(record);
  }

  Future<void> close({
    required LedgerEntry position,
    required PreparedPaperQuote prepared,
  }) async {
    final symbol = tradeSymbols.firstWhere(
      (item) => item.code == position.symbol,
      orElse: () => throw const FormatException('رمز الصفقة غير معتمد.'),
    );
    _verify(prepared, symbol);
    if (position.kind != LedgerKind.openTrade ||
        position.accountKey != prepared.accountKey) {
      throw StateError('تم إغلاق الصفقة بالفعل.');
    }
    // To close a BUY, SELL at bid; to close a SELL, BUY at ask.
    final exit = prepared.quote.executionPrice(
      buy: position.side == PaperSide.sell,
    );
    prepared._used = true;
    await journal.closeTrade(position, exitPrice: exit, timestampMs: _nowMs());
  }
}
