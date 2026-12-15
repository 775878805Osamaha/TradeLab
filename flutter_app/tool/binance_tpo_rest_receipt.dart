// Local reproduction only. Given the small, independently qualified archive
// fixture on disk, compare a real bounded public REST receipt field-for-field.
import 'dart:convert';
import 'dart:io';

import 'package:tradelab_flutter/data/binance_trade_tpo_rest.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
        'Usage: dart run tool/binance_tpo_rest_receipt.dart SYMBOL PROFILE_JSON');
    exitCode = 2;
    return;
  }
  final timer = Stopwatch()..start();
  try {
    final file = File(args[1]);
    if (await file.length() > BinanceTpoRest.maxResponseBytes) {
      throw const FormatException('Local fixture exceeds its byte bound');
    }
    final expected = jsonDecode(await file.readAsString()) as Map;
    final result = await BinanceTpoRest.load(
      symbol: args[0],
      startUtcMs: expected['startUtcMs'] as int,
      endUtcMs: expected['endUtcMs'] as int,
      blockMinutes: expected['blockMinutes'] as int,
      rowTicks: expected['rowTicks'] as int,
    );
    final profile = result.profile;
    final cells = [
      for (final stamp in profile.stamps)
        [stamp.block, stamp.row, profile.witness(stamp).aggregateId],
    ];
    final left = result.window.source.first.aggregateId;
    final right = result.window.source.last.aggregateId;
    final exact = result.window.tickUnits == expected['tickUnits'] &&
        left == expected['leftAggregateId'] &&
        right == expected['rightAggregateId'] &&
        profile.tape.length == expected['aggregateRows'] &&
        profile.underlyingTrades == expected['underlyingTrades'] &&
        jsonEncode(cells) == jsonEncode(expected['expectedCells']);
    print(jsonEncode({
      'symbol': result.symbol,
      'requests': result.requests,
      'bytes': result.responseBytes,
      'elapsedMs': result.elapsed.inMilliseconds,
      'aggregate': profile.tape.length,
      'underlying': profile.underlyingTrades,
      'cells': cells.length,
      'left': left,
      'right': right,
      'exactArchiveOracle': exact,
    }));
    if (!exact) exitCode = 1;
  } catch (error) {
    stderr.writeln(jsonEncode({
      'elapsedMs': timer.elapsedMilliseconds,
      'qualified': false,
      'type': error.runtimeType.toString(),
    }));
    exitCode = 1;
  }
}
