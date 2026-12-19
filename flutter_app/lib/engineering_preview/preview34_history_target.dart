import '../data/market_api.dart' show MarketBar;
import '../data/tradelab_data.dart';
import 'preview34_closed_candles.dart';

enum Preview34HistoryInputIssue {
  empty,
  format,
  calendar,
  openOrFuture,
  misaligned,
  unsupported
}

/// The latest completed interval or the same UTC slot N days earlier.
String? preview34HistoryPreset({
  required String interval,
  required DateTime nowUtc,
  int daysAgo = 0,
}) {
  final minutes = preview34Timeframes[interval];
  if (minutes == null || daysAgo < 0) return null;
  final duration = minutes * 60000;
  final boundary = nowUtc.millisecondsSinceEpoch ~/ duration * duration;
  final open = boundary - duration - daysAgo * Duration.millisecondsPerDay;
  if (open <= 0) return null;
  return preview34HistoryUtcMinute(open);
}

String preview34HistoryUtcMinute(int epochMs) =>
    DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true)
        .toIso8601String()
        .substring(0, 16)
        .replaceFirst('T', ' ');

/// An explicit UTC selection on the Preview's fixed-interval Binance route.
/// It never reaches Replay, uncovered markets, or an open candle.
final class Preview34HistoryTarget {
  const Preview34HistoryTarget._({
    required this.interval,
    required this.openUtcMs,
    required this.closeUtcMs,
  });

  final String interval;
  final int openUtcMs, closeUtcMs;
  int get durationMs => closeUtcMs - openUtcMs;

  static Preview34HistoryTarget? parse(
    String input, {
    required String interval,
    required DateTime nowUtc,
  }) =>
      validate(input, interval: interval, nowUtc: nowUtc).target;

  static ({Preview34HistoryTarget? target, Preview34HistoryInputIssue? issue})
      validate(
    String input, {
    required String interval,
    required DateTime nowUtc,
    bool exactOpening = false,
  }) {
    final duration = (preview34Timeframes[interval] ?? 0) * 60000;
    if (duration == 0) {
      return (target: null, issue: Preview34HistoryInputIssue.unsupported);
    }
    if (input.isEmpty) {
      return (target: null, issue: Preview34HistoryInputIssue.empty);
    }
    if (input.length > 32) {
      return (target: null, issue: Preview34HistoryInputIssue.format);
    }
    final ascii = input.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
      final code = m[0]!.codeUnitAt(0);
      return (code >= 0x6f0 ? code - 0x6f0 : code - 0x660).toString();
    });
    final parts = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}))?$',
    ).firstMatch(ascii);
    if (parts == null) {
      return (target: null, issue: Preview34HistoryInputIssue.format);
    }
    int number(int index) => int.parse(parts[index] ?? '0');
    final timestamp = DateTime.utc(
      number(1),
      number(2),
      number(3),
      number(4),
      number(5),
    );
    // DateTime normalizes invalid calendar fields. Do not turn a typo into
    // an unintended older request or a different month's instrument chart.
    if (timestamp.year != number(1) ||
        timestamp.month != number(2) ||
        timestamp.day != number(3) ||
        timestamp.hour != number(4) ||
        timestamp.minute != number(5)) {
      return (target: null, issue: Preview34HistoryInputIssue.calendar);
    }
    final requested = timestamp.millisecondsSinceEpoch;
    if (requested <= 0) {
      return (target: null, issue: Preview34HistoryInputIssue.calendar);
    }
    if (exactOpening && requested % duration != 0) {
      return (target: null, issue: Preview34HistoryInputIssue.misaligned);
    }
    final open = requested ~/ duration * duration;
    final close = open + duration;
    if (close > nowUtc.millisecondsSinceEpoch) {
      return (target: null, issue: Preview34HistoryInputIssue.openOrFuture);
    }
    return (
      target: Preview34HistoryTarget._(
        interval: interval,
        openUtcMs: open,
        closeUtcMs: close,
      ),
      issue: null,
    );
  }
}

bool preview34SupportsHistoryJump(TradeSymbol pair, String interval) =>
    pair.source == TradeSource.binance &&
    pair.kind == InstrumentKind.crypto &&
    const {'BTCUSDT', 'ETHUSDT'}.contains(pair.code) &&
    preview34Timeframes.containsKey(interval);

/// Establishes an independent bounded window ending at the requested verified
/// candle, using the production Preview's pinned official HTTPS route.
/// Never walks every intervening page or increases its existing row cap.
Future<List<MarketBar>> loadPreview34DateJumpRows(
  TradeSymbol pair,
  String interval,
  Preview34ClosedCandles api,
  Preview34HistoryTarget target, {
  required DateTime nowUtc,
}) async {
  if (!preview34SupportsHistoryJump(pair, interval) ||
      target.interval != interval ||
      target.closeUtcMs > nowUtc.millisecondsSinceEpoch) {
    throw const FormatException('Unverified date jump target');
  }
  final duration = target.durationMs;
  final latestBoundary = nowUtc.millisecondsSinceEpoch ~/ duration * duration;
  final rows = await api.load(
    pair,
    interval,
    // The older-before contract excludes the live horizon. If selecting the
    // newest closed bar from an old chart, the same current-window contract
    // remains legitimate. Still trim on a single verified UTC rollover.
    beforeUtcMs: target.closeUtcMs < latestBoundary ? target.closeUtcMs : null,
  );
  final endpoint = rows.indexWhere((bar) => bar.timestamp == target.openUtcMs);
  if (endpoint < 0) {
    throw const FormatException('Requested closed candle missing');
  }
  return List<MarketBar>.unmodifiable(rows.take(endpoint + 1));
}
