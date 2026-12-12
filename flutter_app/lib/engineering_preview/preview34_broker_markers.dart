import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_confirmed_fill_overlay.dart';
import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_workspace.dart';
import 'preview34_broker_prefix.dart';

/// A malformed lane is omitted atomically; never reuse a stale fill from an
/// earlier candle prefix or resynthesize a fill from a strategy label.
List<PineConfirmedFill> preview34ConfirmedFills(
  List<PineWorkspaceLane> lanes,
  List<PineChartCandle> candles,
) {
  final marks = <PineConfirmedFill>[];
  for (final lane in lanes) {
    final run = lane.run;
    if (!lane.script.enabled ||
        lane.script.kind != PineLaneKind.strategy ||
        lane.error != null ||
        run == null ||
        run.revealed.length != candles.length) continue;
    if (!Iterable<int>.generate(candles.length)
        .every((i) => identical(candles[i], run.revealed[i]))) continue;
    marks.addAll(preview34VerifiedFillRows(run.result, candles));
  }
  return List.unmodifiable(marks);
}

/// Projects only the verified and confirmed execution records in a supplied
/// prefix. This does not assign intra-candle time, price targets or stop levels.
List<PineConfirmedFill> preview34VerifiedFillRows(
  PineResult result,
  List<PineChartCandle> candles,
) {
  try {
    verifyPreview34BrokerPrefix(result, candles);
    final report = PineStrategyReport.fromResult(result);
    if (report == null) return const [];
    final verified = <PineConfirmedFill>[];
    for (final row in report.fills) {
      final bar = row['filled_bar'] as int;
      final price = double.parse(row['price'] as String);
      final kind = switch ((row['action'], row['side'])) {
        ('entry', 'buy') => PineConfirmedFillKind.buyEntry,
        ('entry', 'sell') => PineConfirmedFillKind.sellEntry,
        (
          'close' ||
              'exit' ||
              'exit_limit' ||
              'exit_stop' ||
              'exit_trailing' ||
              'close_all' ||
              'margin_call',
          'buy' || 'sell'
        ) =>
          PineConfirmedFillKind.exit,
        (_, 'buy' || 'sell') => PineConfirmedFillKind.other,
        _ => throw const FormatException('Unrecognized broker side'),
      };
      verified.add((bar: bar, candle: candles[bar], price: price, kind: kind));
    }
    return List.unmodifiable(verified);
  } on FormatException {
    return const [];
  } on TypeError {
    return const [];
  }
}
