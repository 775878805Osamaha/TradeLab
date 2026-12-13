import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_confirmed_fill_overlay.dart';
import '../pine_runtime/pine_strategy_report.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_replay_playback.dart';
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
        !run.matchesInputs(lane.script.inputs) ||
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
      verified.add(_mark(row, bar, candles[bar]));
    }
    return List.unmodifiable(verified);
  } on FormatException {
    return const [];
  } on TypeError {
    return const [];
  }
}

/// A seek returns one confirmed broker receipt, not a complete ledger.
/// Do not use historical markers or accumulate marks across seeks; a rewind
/// must replace this projection even when the former fill was already painted.
List<PineConfirmedFill> preview34ReplayConfirmedFills(
  PineReplayPlaybackFrame playback,
  List<PineChartCandle> supplied,
  Iterable<PineWorkspaceScript> scripts,
) {
  final bar = playback.cursor - 1;
  if (bar < 0 || bar >= supplied.length) return const [];
  final candle = supplied[bar];
  final rows = playback.frame['scripts'];
  if (!candle.confirmed ||
      playback.frame['time_close'] != candle.closeUtcMs ||
      rows is! List<Object?> ||
      rows.length > PineWorkspaceSnapshot.maxEnabled) {
    return const [];
  }
  final strategies = {
    for (final script in scripts)
      if (script.enabled && script.kind == PineLaneKind.strategy) script.id,
  };
  final seen = <String>{};
  final markers = <PineConfirmedFill>[];
  try {
    for (final lane in rows) {
      if (lane is! List<Object?> || lane.length != 3 || lane[0] is! String) {
        throw const FormatException('Invalid Replay broker lane');
      }
      final key = lane[0]! as String;
      if (!seen.add(key)) throw const FormatException('Duplicate Replay lane');
      if (!strategies.contains(key)) continue;
      final tick = lane[1];
      final receipt = lane[2];
      if (tick is! Map<String, Object?> ||
          tick['bar_index'] != bar ||
          tick['confirmed'] != true ||
          receipt is! Map<String, Object?> ||
          receipt['time'] != candle.openUtcMs ||
          receipt['time_close'] != candle.closeUtcMs ||
          receipt['post_fill'] is! Map<String, Object?>) {
        throw const FormatException(
            'Replay broker receipt outside current candle');
      }
      final post = receipt['post_fill']! as Map<String, Object?>;
      final fills = post['fills'];
      if (fills is! List<Object?>) {
        throw const FormatException('Missing Replay fills');
      }
      for (final raw in fills) {
        if (raw is! Map<String, Object?> ||
            raw['filled_bar'] is! int ||
            raw['filled_bar'] != bar ||
            raw['submitted_bar'] is! int ||
            (raw['submitted_bar']! as int) < 0 ||
            (raw['submitted_bar']! as int) > bar) {
          throw const FormatException('Replay fill outside current candle');
        }
        for (final value in [raw['quantity'], raw['fee']]) {
          if (value is! String || double.tryParse(value)?.isFinite != true) {
            throw const FormatException('Invalid Replay fill decimal');
          }
        }
        markers.add(_mark(raw, bar, candle));
      }
    }
    if (!seen.containsAll(strategies)) return const [];
    return List.unmodifiable(markers);
  } on FormatException {
    return const [];
  } on TypeError {
    return const [];
  }
}

PineConfirmedFill _mark(
  Map<String, Object?> row,
  int bar,
  PineChartCandle candle,
) {
  final rawPrice = row['price'];
  final price = rawPrice is String ? double.tryParse(rawPrice) : null;
  if (price == null || !price.isFinite) {
    throw const FormatException('Invalid broker fill price');
  }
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
  return (bar: bar, candle: candle, price: price, kind: kind);
}
