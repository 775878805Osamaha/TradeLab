import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import 'paper_ledger.dart';

enum DeskPaperState { reviewed, rejected, opened, closed }

enum DeskPaperReason {
  admitted,
  halted,
  scope,
  stale,
  portfolioChanged,
  marketChanged,
  unavailable,
  invalidPlan,
  spread,
  liquidity,
  capital,
  exposure,
  concentration,
  dailyLoss,
  drawdown,
  tradeRisk,
  stop,
  target,
  manualClose,
}

final class DeskPaperPlan {
  const DeskPaperPlan({
    required this.side,
    required this.units,
    required this.stop,
    required this.target,
  });
  final PaperSide side;
  final double units, stop, target;
}

final class DeskPaperDecision {
  const DeskPaperDecision({
    required this.id,
    required this.symbol,
    required this.state,
    required this.reason,
    required this.createdAtMs,
    this.entryPrice,
    this.exitPrice,
    this.positionId,
    this.stopPrice,
    this.trailingFraction,
    this.reviewBookSha256,
    this.executionBookSha256,
  });
  final String id, symbol;
  final DeskPaperState state;
  final DeskPaperReason reason;
  final int createdAtMs;
  final double? entryPrice, exitPrice, stopPrice, trailingFraction;
  final int? positionId;
  final String? reviewBookSha256, executionBookSha256;
}

typedef DeskPaperAuditEvent = ({
  int sequence,
  String? ticketId,
  String event,
  String reason,
  int atMs,
  int revision,
  int policyVersion,
});

/// Read-only observation carried by the local application quote adapter.
/// Values from strategy reports, models and research Trade Tickets are not
/// accepted by the execution service.
typedef DeskPaperObservation = ({
  TradeSymbol symbol,
  DeskPaperPlan plan,
  MarketQuote quote,
});

typedef DeskPaperReview = ({DeskPaperDecision decision, int revision});

const deskPaperPolicyVersion = 2;
const deskPaperFeeRate = .001;
const deskPaperAccount = 'local:guest';
const deskPaperSymbols = {'BTCUSDT', 'ETHUSDT'};
const deskPaperMaxQuoteAgeMs = 30000;
const deskPaperMaxRevisionAgeMs = 30000;
const deskPaperMaxLedgerRows = 1000;

bool deskPaperQuoteIsFresh(MarketQuote quote, TradeSymbol symbol, int now) =>
    quote.source == TradeSource.binance &&
    symbol.source == TradeSource.binance &&
    deskPaperSymbols.contains(symbol.code) &&
    quote.symbol == symbol.code &&
    quote.timestampMs > 0 &&
    quote.timestampMs <= now &&
    now - quote.timestampMs <= deskPaperMaxQuoteAgeMs &&
    quote.ask.isFinite &&
    quote.bid.isFinite &&
    quote.bid > 0 &&
    quote.ask >= quote.bid;

/// Evidence fingerprint only. A digest does not prove the feed was trusted
/// or give a strategy/model permission to create a position.
String? deskPaperBookHash(MarketQuote? quote) {
  if (quote == null ||
      quote.source != TradeSource.binance ||
      !deskPaperSymbols.contains(quote.symbol) ||
      quote.timestampMs <= 0 ||
      !quote.bid.isFinite ||
      !quote.ask.isFinite ||
      quote.bidUnits?.isFinite != true ||
      quote.askUnits?.isFinite != true) {
    return null;
  }
  return sha256
      .convert(utf8.encode(jsonEncode([
        'tradelab-desk-book.v1',
        quote.source.name,
        quote.symbol,
        quote.timestampMs,
        quote.bid,
        quote.ask,
        quote.bidUnits,
        quote.askUnits,
      ])))
      .toString();
}

/// Deterministic and intentionally small. A cash-only pilot, no margin,
/// short, live order, market depth assumption or execution guarantee.
DeskPaperReason deskPaperRisk(
  DeskPaperObservation order, {
  required List<LedgerEntry> entries,
  required int now,
  required bool halted,
}) {
  if (halted) return DeskPaperReason.halted;
  if (!deskPaperQuoteIsFresh(order.quote, order.symbol, now)) {
    return DeskPaperReason.stale;
  }
  final plan = order.plan;
  final ask = order.quote.ask;
  final spread = (ask - order.quote.bid) / ask;
  if (plan.side != PaperSide.buy ||
      !plan.units.isFinite ||
      plan.units <= 0 ||
      !plan.stop.isFinite ||
      plan.stop <= 0 ||
      plan.stop >= order.quote.bid ||
      !plan.target.isFinite ||
      plan.target <= ask) return DeskPaperReason.invalidPlan;
  if (spread > .0025) return DeskPaperReason.spread;
  final bidUnits = order.quote.bidUnits, askUnits = order.quote.askUnits;
  if (bidUnits == null ||
      askUnits == null ||
      !bidUnits.isFinite ||
      !askUnits.isFinite ||
      bidUnits <= 0 ||
      askUnits <= 0 ||
      plan.units > bidUnits * .1 ||
      plan.units > askUnits * .1) {
    return DeskPaperReason.liquidity;
  }
  if (entries.length > deskPaperMaxLedgerRows)
    return DeskPaperReason.unavailable;
  for (final entry in entries) {
    try {
      entry.validate();
      if (entry.accountKey != deskPaperAccount || entry.timestampMs > now) {
        return DeskPaperReason.unavailable;
      }
    } on FormatException {
      return DeskPaperReason.unavailable;
    }
  }
  final book = calculateLedgerReport(entries);
  final balance = book.closingBalance;
  if (!balance.isFinite || balance <= 0) return DeskPaperReason.capital;
  final utc = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
  final today = DateTime.utc(utc.year, utc.month, utc.day);
  final dayPnl = book.dailyPnl[today] ?? 0;
  if (!dayPnl.isFinite || !book.maxDrawdown.isFinite) {
    return DeskPaperReason.unavailable;
  }
  if (-dayPnl >= balance * .02) return DeskPaperReason.dailyLoss;
  if (book.maxDrawdown >= balance * .08) return DeskPaperReason.drawdown;
  var exposure = 0.0;
  for (final row in entries) {
    if (row.kind != LedgerKind.openTrade) continue;
    if (row.symbol == order.symbol.code) return DeskPaperReason.concentration;
    exposure += row.quantity! * row.entryPrice!;
  }
  final notional = plan.units * ask;
  if (!exposure.isFinite ||
      !notional.isFinite ||
      notional > .15 * balance ||
      exposure + notional > .25 * balance) {
    return DeskPaperReason.exposure;
  }
  final atRisk =
      plan.units * (ask - plan.stop + (ask + plan.stop) * deskPaperFeeRate);
  if (!atRisk.isFinite || atRisk > .01 * balance)
    return DeskPaperReason.tradeRisk;
  return DeskPaperReason.admitted;
}

final class DeskHistoryCursor {
  const DeskHistoryCursor(this.createdAtMs, this.id);
  final int createdAtMs;
  final String id;
}

final class PaperMarkedPosition {
  const PaperMarkedPosition({
    required this.id, required this.symbol, required this.side,
    required this.quantity, required this.entry,
    required this.mark, required this.unrealized,
    this.remainingEntryFee, this.stop, this.target, this.trailingFraction,
  });
  final int id;
  final String symbol;
  final PaperSide side;
  final double quantity, entry;
  final double? mark, unrealized;
  final double? remainingEntryFee, stop, target, trailingFraction;
}

/// Cash is the ledger's realized balance, not free collateral. Equity,
/// exposure and drawdown are unavailable if any held symbol lacks a fresh mark.
final class PaperPortfolioSnapshot {
  const PaperPortfolioSnapshot({
    required this.cash, required this.realized, required this.dailyRealized,
    required this.unrealized, required this.equity, required this.grossExposure,
    required this.drawdown, required this.positions, required this.missingSymbols,
    required this.asOfMs,
  });
  final double cash, realized, dailyRealized;
  final double? unrealized, equity, grossExposure, drawdown;
  final List<PaperMarkedPosition> positions;
  final List<String> missingSymbols;
  final int asOfMs;
}
