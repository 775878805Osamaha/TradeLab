import 'dart:convert';

import 'paper_ledger.dart';

/// Read-only reconciliation of persisted closes, not a broker/risk receipt.
typedef PaperSideAudit = ({int open, int closed, double gross, double fees, double net});

typedef PaperJournalAudit = ({
  int open,
  int closed,
  double gross,
  double recordedClosedFees,
  double net,
  int profitable,
  int losing,
  int breakEven,
  PaperSideAudit long,
  PaperSideAudit short,
});

PaperJournalAudit reconcilePaperJournal(
  Iterable<LedgerEntry> entries, {
  required String accountKey,
  required String symbol,
}) {
  var open = 0, closed = 0;
  var profitable = 0, losing = 0, breakEven = 0;
  var gross = 0.0, fees = 0.0, net = 0.0;
  final identities = <int>{};
  const none = (open: 0, closed: 0, gross: 0.0, fees: 0.0, net: 0.0);
  var long = none, short = none;
  for (final entry in entries) {
    if (entry.accountKey != accountKey || entry.symbol != symbol) continue;
    if (entry.kind != LedgerKind.openTrade && entry.kind != LedgerKind.closedTrade) {
      continue;
    }
    entry.validate();
    if (entry.id < 1 || !identities.add(entry.id)) {
      throw const FormatException('Invalid or duplicate scoped paper trade id');
    }
    final isLong = entry.side == PaperSide.buy;
    final side = isLong ? long : short;
    final isClose = entry.kind == LedgerKind.closedTrade;
    final tradeGross = isClose
        ? (entry.exitPrice! - entry.entryPrice!) * entry.quantity! * (isLong ? 1 : -1)
        : 0.0;
    final next = (
      open: side.open + (isClose ? 0 : 1),
      closed: side.closed + (isClose ? 1 : 0),
      gross: side.gross + tradeGross,
      fees: side.fees + (isClose ? entry.fee : 0),
      net: side.net + (isClose ? entry.realizedPnl : 0),
    );
    if (!next.gross.isFinite || !next.fees.isFinite || !next.net.isFinite) {
      throw const FormatException('Paper side reconciliation exceeds numeric range');
    }
    if (isLong) {
      long = next;
    } else {
      short = next;
    }
    if (!isClose) {
      open++;
    } else {
      closed++;
      gross += tradeGross;
      fees += entry.fee;
      final realized = entry.realizedPnl;
      net += realized;
      if (realized > 0) {
        profitable++;
      } else if (realized < 0) {
        losing++;
      } else {
        breakEven++;
      }
      if (!gross.isFinite || !fees.isFinite || !net.isFinite) {
        throw const FormatException(
          'Paper reconciliation exceeds numeric range',
        );
      }
    }
  }
  return (
    open: open,
    closed: closed,
    gross: gross,
    recordedClosedFees: fees,
    net: net,
    profitable: profitable,
    losing: losing,
    breakEven: breakEven,
    long: long,
    short: short,
  );
}

/// Minimal, versioned snapshot of the current journal scope for manual copying.
/// No account ID, order payload, cash balance or source credentials are included.
String encodePaperJournalAudit(
  Iterable<LedgerEntry> entries, {
  required String accountKey,
  required String symbol,
}) {
  final audit = reconcilePaperJournal(
    entries,
    accountKey: accountKey,
    symbol: symbol,
  );
  return const JsonEncoder.withIndent('  ').convert({
    'schema': 'tradelab.paper_journal_summary.v3',
    'source': 'device_local_simulation',
    'symbol': symbol,
    'open_count': audit.open,
    'closed_count': audit.closed,
    'gross_realized': audit.gross,
    'recorded_closed_fees': audit.recordedClosedFees,
    'net_realized': audit.net,
    'closed_outcomes': {
      'profitable': audit.profitable,
      'losing': audit.losing,
      'break_even': audit.breakEven,
      'profitable_fraction': audit.closed == 0
          ? null
          : audit.profitable / audit.closed,
    },
    'sides': {
      for (final (name, side) in [('long', audit.long), ('short', audit.short)])
        name: {
          'open_count': side.open,
          'closed_count': side.closed,
          'gross_realized': side.gross,
          'recorded_closed_fees': side.fees,
          'net_realized': side.net,
        },
    },
    'unavailable': ['open_valuation', 'stop_orders', 'risk_approval'],
  });
}
