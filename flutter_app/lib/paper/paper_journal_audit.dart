import 'dart:convert';

import 'paper_ledger.dart';

/// Read-only reconciliation of persisted closes, not a broker/risk receipt.
typedef PaperJournalAudit = ({
  int open,
  int closed,
  double gross,
  double recordedClosedFees,
  double net,
});

PaperJournalAudit reconcilePaperJournal(
  Iterable<LedgerEntry> entries, {
  required String accountKey,
  required String symbol,
}) {
  var open = 0, closed = 0;
  var gross = 0.0, fees = 0.0, net = 0.0;
  for (final entry in entries) {
    if (entry.accountKey != accountKey || entry.symbol != symbol) continue;
    if (entry.kind == LedgerKind.openTrade) {
      entry.validate();
      open++;
    } else if (entry.kind == LedgerKind.closedTrade) {
      entry.validate();
      closed++;
      final sign = entry.side == PaperSide.buy ? 1 : -1;
      gross += (entry.exitPrice! - entry.entryPrice!) * entry.quantity! * sign;
      fees += entry.fee;
      net += entry.realizedPnl;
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
    'schema': 'tradelab.paper_journal_summary.v1',
    'source': 'device_local_simulation',
    'symbol': symbol,
    'open_count': audit.open,
    'closed_count': audit.closed,
    'gross_realized': audit.gross,
    'recorded_closed_fees': audit.recordedClosedFees,
    'net_realized': audit.net,
    'unavailable': ['open_valuation', 'stop_orders', 'risk_approval'],
  });
}
