part of 'paper_journal_store.dart';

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

class DeskBinancePaperQuoteProvider implements PaperQuoteProvider {
  const DeskBinancePaperQuoteProvider();

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    if (symbol.source != TradeSource.binance ||
        !deskPaperSymbols.contains(symbol.code)) {
      throw StateError('The local Desk accepts only Binance Spot books');
    }
    final api = MarketApi();
    try {
      return await api.binanceDeskQuote(symbol.code);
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
    this._deskRevision,
  );
  final MarketQuote quote;
  final String accountKey;
  final int receivedAtMs;
  final int _generation;
  final PaperTradeService _issuer;
  final int? _deskRevision;
  bool _used = false;
}

/// An app-issued entry review, never deserialized from a model, report or
/// fingerprint. The ledger transaction independently re-evaluates risk.
final class DeskPreparedTrade {
  DeskPreparedTrade._(this.decision, this._issuer, this._observation,
      this._revision, this._current);
  final DeskPaperDecision decision;
  final PaperTradeService _issuer;
  final DeskPaperObservation? _observation;
  final int _revision;
  final bool Function() _current;
}

/// Executes locally only, at verified current bid/ask (not a broker fill).
/// There is no leverage, margin simulation, slippage or broker commission.
class PaperTradeService {
  PaperTradeService({
    required this.quotes,
    required this.journal,
    int Function()? nowMs,
    this.contextCurrent,
    this.contextGeneration,
  }) : _nowMs = nowMs ?? _clock;

  final PaperQuoteProvider quotes;
  final PaperJournalController journal;
  final int Function() _nowMs;
  final bool Function()? contextCurrent;

  /// A resumable UI increments this epoch when leaving the foreground.
  /// A pending review/operation cannot regain authority when the route resumes.
  final int Function()? contextGeneration;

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
    final desk = journal.deskStore;
    final revision = desk == null
        ? null
        : await desk._deskRevision(() =>
            contextCurrent?.call() != false &&
            journal.hasAccountScope(scope, generation));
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
    return PreparedPaperQuote._(quote, scope, now, generation, this, revision);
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
    final store = journal.deskStore;
    if (store == null) {
      // Existing injected test stores never attach to a production account.
      await journal.add(record);
      return;
    }
    bool current() => contextCurrent?.call() != false &&
        journal.hasAccountScope(prepared.accountKey, prepared._generation);
    await store._openManualWithQuote(record, prepared._deskRevision!, current, () {
      final now = _nowMs();
      if (now < prepared.receivedAtMs || now - prepared.receivedAtMs > 60000) {
        throw StateError('The paper quote expired before the write');
      }
      prepared.quote.assertFresh(nowMs: now);
    });
    if (current()) await journal.refresh();
  }

  bool Function() _captureDeskScope() {
    final accountGeneration = journal.accountGeneration;
    final uiGeneration = contextGeneration?.call();
    final active = contextCurrent?.call() != false;
    return () => active &&
        contextCurrent?.call() != false &&
        contextGeneration?.call() == uiGeneration &&
        journal.hasAccountScope(deskPaperAccount, accountGeneration);
  }

  SqlitePaperJournalStore _requireDesk(bool Function() current) {
    _deskScope(current);
    return journal.deskStore ??
        (throw StateError('Local Desk SQLite unavailable'));
  }

  static String _newDeskId() {
    final random = Random.secure();
    return List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<Map<String, MarketQuote>> _deskMarks(SqlitePaperJournalStore store,
      bool Function() current, {MarketQuote? supplied}) async {
    final markets = await store._openDeskMarketSymbols(current);
    _deskScope(current);
    final results = await Future.wait(markets.map((symbol) async {
      if (supplied?.symbol == symbol.code) return supplied;
      try {
        final quote = await quotes.fetch(symbol);
        return quote.symbol == symbol.code ? quote : null;
      } on Object {
        return null; // No artificial or cached substitute when a source fails.
      }
    }));
    _deskScope(current);
    return Map.unmodifiable({
      for (final quote in results) if (quote != null) quote.symbol: quote,
    });
  }

  Future<PaperPortfolioSnapshot> paperPortfolio() async {
    final current = _captureDeskScope();
    final store = _requireDesk(current);
    final revision = await store._deskRevision(current);
    final marks = await _deskMarks(store, current);
    return store._readPaperPortfolio(marks, revision, _nowMs, current);
  }

  Future<DeskPreparedTrade> reviewDesk(
      TradeSymbol symbol, DeskPaperPlan plan) async {
    final current = _captureDeskScope();
    final store = _requireDesk(current);
    final revision = await store._deskRevision(current);
    DeskPaperObservation? observation;
    if (symbol.source == TradeSource.binance &&
        deskPaperSymbols.contains(symbol.code)) {
      try {
        observation =
            (symbol: symbol, plan: plan, quote: await quotes.fetch(symbol));
      } on Object {
        // The risk engine retains an unavailable decision; it cannot open
        // on a stale optional value or on last-price substitution.
      }
    }
    final result = await store._reviewDeskTicket(
        _newDeskId(), symbol, observation,
        await _deskMarks(store, current, supplied: observation?.quote),
        revision, _nowMs, current);
    return DeskPreparedTrade._(
        result.decision, this, observation, result.revision, current);
  }

  Future<DeskPaperDecision> commitDesk(DeskPreparedTrade reviewed) async {
    if (!identical(reviewed._issuer, this))
      throw StateError('Wrong Desk issuer');
    final current = reviewed._current;
    final store = _requireDesk(current);
    if (reviewed.decision.state != DeskPaperState.reviewed)
      return reviewed.decision;
    final first = reviewed._observation!;
    DeskPaperObservation? observation;
    try {
      observation = (
        symbol: first.symbol,
        plan: first.plan,
        quote: await quotes.fetch(first.symbol)
      );
    } on Object {
      // Persist a rejection when a new observation cannot be obtained.
    }
    final decision = await store._commitDeskTicket(
        reviewed.decision.id, observation,
        marks: await _deskMarks(store, current, supplied: observation?.quote),
        original: first,
        revision: reviewed._revision,
        clock: _nowMs,
        current: current);
    if (decision.state == DeskPaperState.opened && current()) {
      await journal.refresh();
    }
    return decision;
  }

  Future<List<DeskPaperDecision>> deskHistory({DeskHistoryCursor? before, int limit = 100}) {
    final current = _captureDeskScope();
    return _requireDesk(current)._deskHistory(current, before: before, limit: limit);
  }

  Future<List<DeskPaperAuditEvent>> deskAudit({int? beforeSequence, int limit = 200}) {
    final current = _captureDeskScope();
    return _requireDesk(current)._deskAudit(current,
      beforeSequence: beforeSequence, limit: limit);
  }

  Future<bool> deskHalted() {
    final current = _captureDeskScope();
    return _requireDesk(current)._deskHalted(current);
  }

  Future<void> setDeskHalted(bool value) {
    final current = _captureDeskScope();
    return _requireDesk(current)._setDeskHalted(value, _nowMs, current);
  }

  Future<DeskPaperDecision> checkDeskExit(String ticketId) async {
    final current = _captureDeskScope();
    final store = _requireDesk(current);
    final row = await _ticket(await store._database, ticketId);
    if (row == null) throw StateError('No matching local ticket');
    final prior = _deskDecision(row);
    _deskScope(current);
    if (prior.state != DeskPaperState.opened) return prior;
    final symbol = tradeSymbols.firstWhere((s) =>
        s.code == prior.symbol &&
        s.source == TradeSource.binance &&
        deskPaperSymbols.contains(s.code));
    _deskScope(current);
    final quote = await quotes.fetch(symbol);
    final decision = await store._checkDeskExitTicket(
        ticketId, quote, symbol, _nowMs, current);
    if (decision.state == DeskPaperState.closed && current()) {
      await journal.refresh();
    }
    return decision;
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
