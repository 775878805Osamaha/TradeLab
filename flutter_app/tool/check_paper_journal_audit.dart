import 'dart:convert';

import '../lib/paper/paper_journal_audit.dart';
import '../lib/paper/paper_ledger.dart';

LedgerEntry entry(
  int id, {
  String account = 'local:guest',
  String symbol = 'BTCUSDT',
  LedgerKind kind = LedgerKind.closedTrade,
  PaperSide side = PaperSide.buy,
  double? exitPrice = 20,
  double fee = 1,
  double quantity = 2,
}) => LedgerEntry(
  id: id,
  accountKey: account,
  kind: kind,
  timestampMs: 10,
  symbol: symbol,
  side: side,
  quantity: quantity,
  entryPrice: 15,
  exitPrice: exitPrice,
  fee: fee,
);

void main() {
  final fixture = [
    entry(1),
    entry(2, side: PaperSide.sell, fee: 2),
    entry(3, kind: LedgerKind.openTrade, exitPrice: null, fee: 5),
    entry(4, account: 'ctrader:synthetic', fee: 9),
    entry(5, symbol: 'ETHUSDT', fee: 9),
    const LedgerEntry(
      id: 6,
      accountKey: 'local:guest',
      kind: LedgerKind.deposit,
      timestampMs: 12,
      amount: 20,
    ),
  ];
  final audit = reconcilePaperJournal(
    fixture,
    accountKey: 'local:guest',
    symbol: 'BTCUSDT',
  );
  if (audit !=
      (open: 1, closed: 2, gross: 0.0, recordedClosedFees: 3.0, net: -3.0)) {
    throw StateError('unexpected audit: $audit');
  }
  final empty = reconcilePaperJournal(
    fixture,
    accountKey: 'local:other',
    symbol: 'BTCUSDT',
  );
  if (empty !=
      (open: 0, closed: 0, gross: 0.0, recordedClosedFees: 0.0, net: 0.0)) {
    throw StateError('account fence failed: $empty');
  }
  for (final invalid in [
    [entry(8, fee: double.nan)],
    [entry(9, quantity: 3e307), entry(10, quantity: 3e307)],
  ]) {
    try {
      reconcilePaperJournal(
        invalid,
        accountKey: 'local:guest',
        symbol: 'BTCUSDT',
      );
      throw StateError('invalid aggregate accepted');
    } on FormatException {
      continue;
    }
  }
  final encoded = encodePaperJournalAudit(
    fixture,
    accountKey: 'local:guest',
    symbol: 'BTCUSDT',
  );
  final exported = jsonDecode(encoded) as Map<String, dynamic>;
  if (exported.length != 9 ||
      exported['schema'] != 'tradelab.paper_journal_summary.v1' ||
      exported['source'] != 'device_local_simulation' ||
      exported['symbol'] != 'BTCUSDT' ||
      exported['open_count'] != 1 ||
      exported['closed_count'] != 2 ||
      exported['gross_realized'] != 0 ||
      exported['recorded_closed_fees'] != 3 ||
      exported['net_realized'] != -3 ||
      (exported['unavailable'] as List).join(',') !=
          'open_valuation,stop_orders,risk_approval' ||
      encoded.contains('local:guest') ||
      encoded.contains('ctrader:') ||
      encoded.contains('ETHUSDT') ||
      encoded !=
          encodePaperJournalAudit(
            fixture.take(3),
            accountKey: 'local:guest',
            symbol: 'BTCUSDT',
          )) {
    throw StateError('export did not match scoped stored simulation');
  }
  print('5 paper reconciliation and export cases passed');
}
