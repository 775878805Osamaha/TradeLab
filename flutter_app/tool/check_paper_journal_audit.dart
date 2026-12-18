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
      (open: 1, closed: 2, gross: 0.0, recordedClosedFees: 3.0, net: -3.0, profitable: 1, losing: 1, breakEven: 0,
       long: (open: 1, closed: 1, gross: 10.0, fees: 1.0, net: 9.0),
       short: (open: 0, closed: 1, gross: -10.0, fees: 2.0, net: -12.0))) {
    throw StateError('unexpected audit: $audit');
  }
  final empty = reconcilePaperJournal(
    fixture,
    accountKey: 'local:other',
    symbol: 'BTCUSDT',
  );
  if (empty.open != 0 || empty.closed != 0 || empty.net != 0 ||
      empty.long.closed != 0 || empty.short.closed != 0) {
    throw StateError('account fence failed: $empty');
  }
  for (final invalid in [
    [entry(8, fee: double.nan)],
    [entry(1), entry(1, side: PaperSide.sell)],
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
  if (exported.length != 11 ||
      exported['schema'] != 'tradelab.paper_journal_summary.v3' ||
      exported['source'] != 'device_local_simulation' ||
      exported['symbol'] != 'BTCUSDT' ||
      exported['open_count'] != 1 ||
      exported['closed_count'] != 2 ||
      exported['gross_realized'] != 0 ||
      exported['recorded_closed_fees'] != 3 ||
      exported['net_realized'] != -3 ||
      exported['closed_outcomes']['profitable_fraction'] != 0.5 ||
      exported['sides']['long']['recorded_closed_fees'] != 1 ||
      exported['sides']['short']['net_realized'] != -12 ||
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
  final allOutcomes = reconcilePaperJournal(
    [entry(1, fee: 9), entry(2, fee: 10), entry(3, fee: 11)],
    accountKey: 'local:guest',
    symbol: 'BTCUSDT',
  );
  if (allOutcomes.profitable != 1 || allOutcomes.breakEven != 1 ||
      allOutcomes.losing != 1 || allOutcomes.closed != 3) {
    throw StateError('outcomes must be based on net closes: $allOutcomes');
  }
  final noCloses = jsonDecode(encodePaperJournalAudit(
    fixture,
    accountKey: 'unknown',
    symbol: 'BTCUSDT',
  ));
  if (noCloses['closed_outcomes']['profitable_fraction'] != null) {
    throw StateError('empty journal has no win rate');
  }
  print('8 paper reconciliation and export cases passed');
}
