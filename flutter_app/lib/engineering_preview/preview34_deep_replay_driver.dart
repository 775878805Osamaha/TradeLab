import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_closed_candles.dart';
import 'preview34_history_target.dart';

const preview34DeepReplayRows = preview34HistoryPageSize;

/// No script state, live prices, paths or reusable provider credentials.
abstract interface class Preview34DeepReplayDriver {
  String get seriesIdentity;
  String get interval;
  int get durationMs;
  int get sealedThroughMs;
  Future<List<PineChartCandle>> read(int closeUtcMs);
  void cancel();
  void close();
}

/// A driver that knows the earliest candle in its admitted archive. The
/// public HTTP driver does not guess a listing date or assert coverage.
abstract interface class Preview34BoundedDeepReplayDriver
    implements Preview34DeepReplayDriver {
  int get firstOpenUtcMs;
}

/// A distinct signed-archive mode, never a proxy for the online price page.
abstract interface class Preview34VerifiedStrategyReplayDriver
    implements Preview34DeepReplayDriver {
  String get strategyTitle;
  ({int cursor, int? anchor, bool checkpointSaved, String equity})? get outcome;
  Future<List<PineChartCandle>> readVerified(int closeUtcMs,
      {required bool persist});
}

typedef Preview34ReplayEquityPoint = ({int closeUtcMs, String equity});
typedef Preview34ReplayEquityComparison = ({
  Preview34ReplayEquityPoint checkpoint,
  Preview34ReplayEquityPoint displayed,
});

abstract interface class Preview34CheckpointComparisonDriver {
  bool get canCompareCheckpoint;
  Future<Preview34ReplayEquityComparison> compareCheckpoint(int displayedCloseUtcMs);
}

abstract interface class Preview34CheckpointReopenDriver {
  bool get canReopenCheckpoint;
  Future<List<PineChartCandle>> reopenLatestCheckpoint(int ceilingCloseUtcMs);
}

abstract interface class Preview34CheckpointConfirmationDriver {
  bool get canConfirmCheckpoint;
}

/// Optional exact one-candle operation on an already verified archive frame.
abstract interface class Preview34AdjacentStrategyReplayDriver {
  Future<List<PineChartCandle>> stepVerified(
    int currentCloseUtcMs, {
    required bool forward,
  });
}

/// This driver is online Binance closed history, not the native archive.
/// It never requests a page extending past the exact session cursor.
final class Preview34BinanceDeepReplayDriver
    implements Preview34DeepReplayDriver {
  Preview34BinanceDeepReplayDriver({
    required this.symbol,
    required this.interval,
    required Preview34ClosedCandles api,
    required DateTime admittedAt,
  })  : _api = api,
        durationMs = (preview34Timeframes[interval] ?? 0) * 60000 {
    if (!preview34SupportsHistoryJump(symbol, interval) || durationMs <= 0) {
      throw const FormatException('Unsupported closed Replay series');
    }
    sealedThroughMs =
        admittedAt.millisecondsSinceEpoch ~/ durationMs * durationMs;
    if (sealedThroughMs < durationMs) {
      throw const FormatException('Invalid Replay clock');
    }
  }

  final TradeSymbol symbol;
  final Preview34ClosedCandles _api;
  @override
  final String interval;
  @override
  final int durationMs;
  @override
  late final int sealedThroughMs;

  @override
  String get seriesIdentity => 'BINANCE:${symbol.code} · $interval';

  @override
  Future<List<PineChartCandle>> read(int closeUtcMs) async {
    if (closeUtcMs < durationMs ||
        closeUtcMs > sealedThroughMs ||
        closeUtcMs % durationMs != 0) {
      throw const FormatException('Replay position outside admitted window');
    }
    final rows = await _api.loadReplayPageAt(symbol, interval, closeUtcMs);
    return verifyPreview34DeepReplayPage(
      rows.map((row) => PineChartCandle(
            row.candle,
            row.timestamp,
            row.timestamp + durationMs,
          )),
      closeUtcMs: closeUtcMs,
      durationMs: durationMs,
      sealedThroughMs: sealedThroughMs,
    );
  }

  @override
  void cancel() => _api.cancel();
  @override
  void close() => _api.close();
}

List<PineChartCandle> verifyPreview34DeepReplayPage(
  Iterable<PineChartCandle> raw, {
  required int closeUtcMs,
  required int durationMs,
  required int sealedThroughMs,
}) {
  if (durationMs <= 0 ||
      closeUtcMs < durationMs ||
      closeUtcMs % durationMs != 0 ||
      closeUtcMs > sealedThroughMs) {
    throw const FormatException('Replay position outside admitted window');
  }
  final rows = List<PineChartCandle>.unmodifiable(
    raw.take(preview34DeepReplayRows + 1),
  );
  if (rows.isEmpty ||
      rows.length > preview34DeepReplayRows ||
      rows.last.closeUtcMs != closeUtcMs) {
    throw const FormatException('Incomplete or oversized closed Replay page');
  }
  int? prior;
  for (final row in rows) {
    if (!row.confirmed ||
        row.openUtcMs < 0 ||
        row.openUtcMs % durationMs != 0 ||
        row.closeUtcMs - row.openUtcMs != durationMs ||
        row.closeUtcMs > closeUtcMs ||
        (prior != null && prior != row.openUtcMs)) {
      throw const FormatException('Invalid causal Replay rows');
    }
    row.toPineBar();
    prior = row.closeUtcMs;
  }
  return rows;
}
