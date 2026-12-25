import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pine_runtime/deep_backtest_window_bounds.dart';
import '../pine_runtime/deep_curve_sample_lookup.dart';
import '../pine_runtime/preview_host_backtest_control.dart';
import '../pine_runtime/pine_strategy_report.dart' show PineMonthlyRisk;
import 'preview_monthly_risk.dart';
import 'preview34_ui.dart';
import 'preview34_deep_replay.dart';

part 'ep40_report_comparison.dart';

enum PreviewDeepPeriod {
  oneMonth(1, 'شهر', '1 month'),
  threeMonths(3, '3 أشهر', '3 months'),
  sixMonths(6, '6 أشهر', '6 months'),
  oneYear(12, 'سنة', '1 year'),
  twoYears(24, 'سنتان', '2 years'),
  fiveYears(60, '5 سنوات', '5 years'),
  tenYears(120, '10 سنوات', '10 years'),
  all(null, 'كل الأرشيف', 'All mounted'),
  custom(null, 'مخصص', 'Custom');

  const PreviewDeepPeriod(this.months, this.arabic, this.english);
  final int? months;
  final String arabic, english;
}

typedef PreviewDeepWindow = ({DateTime start, DateTime end});

/// Metadata is injected only by the authenticated owner archive adapter.
/// The end is an exclusive close frontier, not a latest/real-time quote.
final class PreviewDeepCoverage {
  PreviewDeepCoverage({
    required this.symbol,
    required this.timeframe,
    required this.firstUtc,
    required this.endUtc,
    required this.interval,
    required this.candles,
    required this.maxRunBars,
  }) {
    final span = endUtc.difference(firstUtc).inMilliseconds;
    if (!firstUtc.isUtc ||
        !endUtc.isUtc ||
        firstUtc.microsecond != 0 ||
        endUtc.microsecond != 0 ||
        symbol.isEmpty ||
        timeframe.isEmpty ||
        interval.inMilliseconds <= 0 ||
        interval.inMicroseconds % 1000 != 0 ||
        span <= 0 ||
        span % interval.inMilliseconds != 0 ||
        candles != span ~/ interval.inMilliseconds ||
        maxRunBars <= 0) {
      throw const FormatException('Invalid verified archive coverage');
    }
  }

  final String symbol, timeframe;
  final DateTime firstUtc, endUtc;
  final Duration interval;
  final int candles, maxRunBars;

  DeepBacktestWindowBounds? boundsFor(PreviewDeepWindow window) =>
      deepBacktestWindowBounds(
        start: window.start, end: window.end,
        firstMounted: firstUtc, endMounted: endUtc, interval: interval,
      );

  int? barsIn(PreviewDeepWindow window) {
    final bounds = boundsFor(window);
    return bounds?.outsideMount == 0 ? bounds!.requested : null;
  }

  /// Suggests only the exact intersection of an already grid-aligned
  /// request with the local mount. It is not a receipt or a coverage check.
  PreviewDeepWindow? selectableMountedOverlap(PreviewDeepWindow request) =>
      deepBacktestSelectableMountedOverlap(
        start: request.start,
        end: request.end,
        firstMounted: firstUtc,
        endMounted: endUtc,
        interval: interval,
        maxRunBars: maxRunBars,
      );

  PreviewDeepWindow? forPeriod(
    PreviewDeepPeriod period, {
    String from = '',
    String until = '',
  }) {
    if (period == PreviewDeepPeriod.all) return (start: firstUtc, end: endUtc);
    if (period == PreviewDeepPeriod.custom) {
      final start = previewDeepUtcMinute(from);
      final end = previewDeepUtcMinute(until);
      return start == null || end == null || !start.isBefore(end)
          ? null
          : (start: start, end: end);
    }
    final end = endUtc;
    final targetMonth = DateTime.utc(end.year, end.month - period.months!);
    final lastDay = DateTime.utc(
      targetMonth.year,
      targetMonth.month + 1,
      0,
    ).day;
    final start = DateTime.utc(
      targetMonth.year,
      targetMonth.month,
      end.day <= lastDay ? end.day : lastDay,
      end.hour,
      end.minute,
      end.second,
      end.millisecond,
      end.microsecond,
    );
    // Preserve exact UTC calendar intent. An unaligned start is not runnable.
    return (start: start, end: end);
  }
}

String _deepUtcMinuteText(DateTime value) =>
    value.toIso8601String().substring(0, 16).replaceFirst('T', ' ');

DateTime? previewDeepUtcDay(String raw) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (year < 1900 || year > 9999) return null;
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day
      ? parsed
      : null;
}

/// An explicit whole UTC minute, or the existing date-only midnight.
DateTime? previewDeepUtcMinute(String raw) {
  final ascii = raw.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
    final code = match[0]!.codeUnitAt(0);
    return (code - (code >= 0x06f0 ? 0x06f0 : 0x0660)).toString();
  });
  final match = RegExp(
    r'^(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}):(\d{2}))?$',
  ).firstMatch(ascii);
  if (match == null) return null;
  final day = previewDeepUtcDay(match[1]!);
  if (day == null) return null;
  final hour = int.parse(match[2] ?? '0');
  final minute = int.parse(match[3] ?? '0');
  if (hour > 23 || minute > 59) return null;
  return DateTime.utc(day.year, day.month, day.day, hour, minute);
}

enum PreviewDeepFailureKind { budget, deadline, coverage, cancelled, engine }

final class PreviewDeepFailure implements Exception {
  const PreviewDeepFailure(this.kind);
  final PreviewDeepFailureKind kind;
}

/// A terminal attestation from the mounted driver. No partial broker result
/// may be passed through this surface. The owner adapter validates the
/// underlying receipt/authentication; this checks the UI's selected scope.
final class PreviewDeepReceipt {
  const PreviewDeepReceipt({
    required this.window,
    required this.processed,
    required this.sha256,
    this.broker,
    this.marketProvenance,
  });

  final PreviewDeepBrokerSummary? broker;
  final PreviewDeepMarketProvenance? marketProvenance;
  final PreviewDeepWindow window;
  final int processed;
  final String sha256;
}

/// Fingerprints supplied by the authenticated native receipt. Not a
/// separate verification of individual candles in Flutter.
final class PreviewDeepMarketProvenance {
  const PreviewDeepMarketProvenance({
    required this.archiveSha256,
    required this.marketSha256,
  });

  final String archiveSha256;
  final String marketSha256;

  bool get valid =>
      _summaryHash.hasMatch(archiveSha256) && _summaryHash.hasMatch(marketSha256);
}

typedef PreviewDeepClosedTrade = ({
  int entryBar, int exitBar, String direction, String quantity,
  String entryPrice, String exitPrice, String net,
});

final class PreviewDeepBrokerSummary {
  const PreviewDeepBrokerSummary({
    required this.fills,
    required this.closedTrades,
    required this.equity,
    required this.netProfit,
    required this.openProfit,
    required this.maxDrawdown,
    this.equityCurve = const [],
    this.monthlyRisk,
    this.recentClosed,
  });

  final int fills, closedTrades;
  final String equity, netProfit, openProfit, maxDrawdown;
  final List<PreviewDeepEquityPoint> equityCurve;
  final PineMonthlyRisk? monthlyRisk;
  // null is a legacy receipt that did not retain a ledger.
  final List<PreviewDeepClosedTrade>? recentClosed;
}

/// Display only the data fingerprints supplied by the same engine receipt.
Future<void> showPreviewDeepMarketProvenance(
  BuildContext context,
  PreviewDeepMarketProvenance provenance,
) async {
  if (!provenance.valid) return;
  String l(String ar, String en) => previewLabel(context, ar, en);
  await showPreviewPanel<void>(
    context,
    l('بصمات بيانات المحاكاة', 'Simulation data fingerprints'),
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l('بصمة الأرشيف', 'Archive SHA-256')),
        SelectableText(provenance.archiveSha256, textDirection: TextDirection.ltr),
        Text(l('بصمة بيانات السوق', 'Market data SHA-256')),
        SelectableText(provenance.marketSha256, textDirection: TextDirection.ltr),
      ],
    ),
    fitContent: true,
  );
}

final _summaryHash = RegExp(r'^[0-9a-f]{64}$');
final _summaryMarket = RegExp(r'^(?:[A-Z0-9_]{2,16}:)?[A-Z0-9._-]{2,32}$');
final _summaryFrame = RegExp(r'^[A-Za-z0-9]{1,12}$');
final _summaryDecimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]{1,4})?$');

/// Portable summary of the verified terminal receipt only. Intentionally
/// excludes strategy/script names, source, inputs, accounts, paths, candles,
/// individual trades and equity samples. Use exact broker decimal strings.
String? previewDeepSummaryJson(
  PreviewDeepCoverage coverage,
  PreviewDeepReceipt receipt,
) {
  if (!_summaryMarket.hasMatch(coverage.symbol) ||
      !_summaryFrame.hasMatch(coverage.timeframe) ||
      !_summaryHash.hasMatch(receipt.sha256) ||
      coverage.barsIn(receipt.window) != receipt.processed ||
      receipt.processed <= 0 || receipt.processed > coverage.maxRunBars) {
    return null;
  }
  if (receipt.broker case final broker?) {
    final values = [broker.equity, broker.netProfit, broker.openProfit,
        broker.maxDrawdown];
    if (broker.fills < 0 || broker.closedTrades < 0 ||
        values.any((text) => text.length > 128 ||
            !_summaryDecimal.hasMatch(text)) ||
        broker.maxDrawdown.startsWith('-')) return null;
  }
  final broker = receipt.broker;
  final provenance = receipt.marketProvenance;
  if (provenance != null && !provenance.valid) return null;
  return const JsonEncoder.withIndent('  ').convert({
    'schema': provenance == null
        ? 'tradelab.deep-backtest-summary.v1'
        : 'tradelab.deep-backtest-summary.v2',
    'simulation': true,
    'market': coverage.symbol,
    'timeframe': coverage.timeframe,
    'first_open_utc': receipt.window.start.toIso8601String(),
    'end_exclusive_utc': receipt.window.end.toIso8601String(),
    'closed_candles': receipt.processed,
    'receipt_sha256': receipt.sha256,
    if (provenance != null) 'market_provenance': {
      'archive_sha256': provenance.archiveSha256,
      'market_sha256': provenance.marketSha256,
    },
    if (broker != null) 'broker_summary': {
      'fills': broker.fills,
      'closed_trades': broker.closedTrades,
      'equity': broker.equity,
      'net_profit': broker.netProfit,
      'open_profit': broker.openProfit,
      'max_bar_close_drawdown_amount': broker.maxDrawdown,
    },
  });
}

typedef PreviewDeepEquityPoint = ({int openMs, double equity, double? drawdown});

typedef PreviewDeepSampleMeasurement = ({
  int firstMs,
  int lastMs,
  int observedSamples,
  double equityChange,
  double? drawdownChange,
});

/// Compare two witnessed worker samples in UTC order. No interpolation,
/// reconstruction from intervening candles, or trade-PnL claim.
PreviewDeepSampleMeasurement? previewDeepMeasureSamples(
  List<PreviewDeepEquityPoint> points,
  int a,
  int b,
) {
  final start = math.min(a, b), end = math.max(a, b);
  if (start < 0 || end >= points.length || start == end) return null;
  final first = points[start], last = points[end];
  var previous = -1;
  for (var i = start; i <= end; i++) {
    final point = points[i];
    if (point.openMs <= previous ||
        point.openMs > 253402300799999 ||
        !point.equity.isFinite) return null;
    previous = point.openMs;
  }
  final delta = last.equity - first.equity;
  if (!delta.isFinite) return null;
  final low = first.drawdown, high = last.drawdown;
  final lossChange = low != null &&
          high != null &&
          low.isFinite &&
          high.isFinite &&
          low >= 0 &&
          high >= 0
      ? high - low
      : null;
  return (
    firstMs: first.openMs,
    lastMs: last.openMs,
    observedSamples: end - start + 1,
    equityChange: delta,
    drawdownChange: lossChange,
  );
}

final class PreviewDeepCancellation {
  final _requested = Completer<void>();
  bool get requested => _requested.isCompleted;
  Future<void> get signal => _requested.future;
  PreviewHostBacktestControl? _pause;
  PreviewHostPause get pause => requested ? PreviewHostPause.unavailable
      : _pause?.pause ?? PreviewHostPause.unavailable;

  void bindPause(PreviewHostBacktestControl control) {
    if (!requested) _pause = control;
  }

  void unbindPause(PreviewHostBacktestControl control) {
    if (identical(_pause, control)) _pause = null;
  }

  bool requestPause(bool paused) => !requested && (_pause?.requestPause(paused) ?? false);

  void cancel() {
    _pause = null;
    if (!requested) _requested.complete();
  }
}

/// The wiring layer owns archive authentication, strategy source, engine and
/// broker attestation; the panel owns period selection and result fencing.
abstract interface class PreviewDeepDriver {
  PreviewDeepCoverage get coverage;
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  });
}

final class PreviewDeepVerifiedPreflight {
  const PreviewDeepVerifiedPreflight({
    required this.start,
    required this.end,
    required this.candles,
    required this.coveredCandles,
    required this.exceedsBarBudget,
  });

  final DateTime start;
  final DateTime end;
  final int candles;
  final int coveredCandles;
  final bool exceedsBarBudget;
  int get uncoveredCandles => candles - coveredCandles;
}

abstract interface class PreviewDeepPreflightSource {
  Future<PreviewDeepVerifiedPreflight?> preflight({
    required Object horizon,
    DateTime? customStart,
    DateTime? end,
    required PreviewDeepCancellation cancellation,
  });
}

abstract interface class PreviewDeepArchiveReplaySource {
  Preview34DeepReplayDriver? createSealedReplay();
}

typedef PreviewDeepDriverDiscovery = Future<PreviewDeepDriver?> Function(
  PreviewDeepCancellation cancellation,
);

/// A capability bound to one admitted symbol, interval and Pine revision.
final class PreviewDeepReportAccess {
  const PreviewDeepReportAccess({
    required this.save,
    required this.read,
    required this.current,
  });

  final Future<void> Function(PreviewDeepReceipt) save;
  final Future<PreviewDeepReceipt?> Function() read;
  final bool Function() current;
}

Future<void> showPreviewDeepBacktest(
  BuildContext context, {
  PreviewDeepDriver? driver,
  PreviewDeepDriverDiscovery? discoverDriver,
  String? strategyTitle,
  ValueChanged<PreviewDeepReceipt>? onVerified,
  PreviewDeepReportAccess? reportAccess,
  ValueNotifier<bool>? retirement,
}) => Navigator.of(context).push<void>(
  PageRouteBuilder<void>(
    fullscreenDialog: true,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => PreviewDeepBacktest(
      driver: driver,
      discoverDriver: discoverDriver,
      strategyTitle: strategyTitle,
      onVerified: onVerified,
      reportAccess: reportAccess,
      retirement: retirement,
    ),
  ),
);

class PreviewDeepBacktest extends StatefulWidget {
  const PreviewDeepBacktest({
    super.key,
    this.driver,
    this.discoverDriver,
    this.strategyTitle,
    this.onVerified,
    this.reportAccess,
    this.retirement,
  });

  final PreviewDeepDriver? driver;
  final PreviewDeepDriverDiscovery? discoverDriver;
  final String? strategyTitle;
  final ValueChanged<PreviewDeepReceipt>? onVerified;
  final PreviewDeepReportAccess? reportAccess;
  final ValueNotifier<bool>? retirement;

  @override
  State<PreviewDeepBacktest> createState() => _PreviewDeepBacktestState();
}

enum _Run {
  idle,
  running,
  cancelling,
  complete,
  cancelled,
  budget,
  deadline,
  coverage,
  failed,
}

class _PreviewDeepBacktestState extends State<PreviewDeepBacktest> {
  final _from = TextEditingController();
  final _until = TextEditingController();
  PreviewDeepPeriod _period = PreviewDeepPeriod.oneYear;
  _Run _state = _Run.idle;
  int _processed = 0, _target = 0, _epoch = 0;
  bool _observedProgress = false;
  bool _confirmingBack = false;
  final _clock = Stopwatch();
  Timer? _ticks;
  PreviewDeepCancellation? _cancellation;
  PreviewDeepCancellation? _mount;
  PreviewDeepDriver? _mountedDriver;
  PreviewDeepReceipt? _receipt, _savedReceipt;
  PreviewDeepReportAccess? _runReports;
  bool _reportBusy = false;
  String? _reportNotice;

  bool _reportCurrent(PreviewDeepReportAccess access) =>
      mounted && !_busy && widget.retirement?.value != true &&
      identical(widget.reportAccess, access) && access.current();

  void _openReplay(PreviewDeepArchiveReplaySource source, {int? initialClose}) {
    if (_busy || !identical(_driver, source) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    final driver = source.createSealedReplay();
    if (driver == null) return;
    Navigator.of(context).push<void>(PageRouteBuilder<void>(
      pageBuilder: (page, _, __) => Scaffold(body: SafeArea(
        child: Preview34DeepReplayPane(
          driver: driver,
          initialCloseUtcMs: initialClose,
          onExit: () => Navigator.of(page).pop(),
        ),
      )),
    ));
  }

  Future<void> _saveReport(PreviewDeepReportAccess access,
      PreviewDeepReceipt receipt) async {
    if (!_reportCurrent(access) || _reportBusy ||
        !identical(_runReports, access) ||
        !identical(_receipt, receipt) || _state != _Run.complete ||
        receipt.broker == null || receipt.marketProvenance?.valid != true) return;
    setState(() { _reportBusy = true; _reportNotice = null; });
    try {
      await access.save(receipt);
      if (_reportCurrent(access) && identical(_receipt, receipt)) {
        setState(() { _savedReceipt = receipt; _reportNotice = 'saved'; });
      }
    } on Object {
      if (_reportCurrent(access)) setState(() => _reportNotice = 'saveFailed');
    } finally {
      if (mounted) setState(() => _reportBusy = false);
    }
  }

  Future<void> _openSavedReport(PreviewDeepReportAccess access) async {
    if (!_reportCurrent(access) || _reportBusy ||
        ModalRoute.of(context)?.isCurrent != true) return;
    setState(() { _reportBusy = true; _reportNotice = null; });
    try {
      final saved = await access.read();
      if (!mounted || !_reportCurrent(access) || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (saved == null) {
        setState(() => _reportNotice = 'missing');
        return;
      }
      if (saved.broker == null || saved.marketProvenance?.valid != true) {
        throw const FormatException('Saved report is missing its result binding');
      }
      final current = _state == _Run.complete && identical(access, _runReports)
          ? _receipt : null;
      final coverage = _driver?.coverage;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (page) {
          String l(String ar, String en) => previewLabel(page, ar, en);
          return Scaffold(
            key: const Key('deep-saved-report'),
            backgroundColor: PreviewPalette.of(page).surface,
            body: SafeArea(child: Column(children: [
              PreviewChromeBar(
                title: l('تقرير المحاكاة المحفوظ', 'Saved simulation report'),
                allowTwoTitleLines: true,
                actions: [PreviewAction(
                  key: const Key('deep-saved-report-back'),
                  label: l('رجوع', 'Back'), icon: Icons.arrow_back,
                  onPressed: () => Navigator.of(page).pop(),
                )],
              ),
              if (_reportCurrent(access)) Expanded(child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  if (widget.strategyTitle case final title?) PreviewHeading(title: title),
                  Text(l('استُعيد من هذا الجهاز دون إعادة تشغيل المحرك.',
                    'Restored from this device without rerunning the engine.')),
                  _DateRange(
                    start: saved.window.start.toIso8601String(),
                    end: saved.window.end.toIso8601String(),
                    ink: PreviewPalette.of(page).muted,
                  ),
                  PreviewRow(title: l('الشموع المعالجة', 'Candles processed'),
                    subtitle: '${saved.processed}'),
                  if (current != null && coverage != null &&
                      identical(current, _receipt) && _state == _Run.complete)
                    _ReportComparisonTile(
                      result: comparePreviewDeepReports(coverage, saved, current),
                    ),
                  ..._simulationResultWidgets(page, saved.broker!),
                  _closedTradesRow(page, saved),
                ],
              )),
            ])),
          );
        },
      ));
    } on Object {
      if (_reportCurrent(access)) setState(() => _reportNotice = 'readFailed');
    } finally {
      if (mounted) setState(() => _reportBusy = false);
    }
  }

  Widget _closedTradesRow(BuildContext context, PreviewDeepReceipt receipt,
      {PreviewDeepArchiveReplaySource? replay}) {
    final broker = receipt.broker!;
    final rows = broker.recentClosed;
    final start = receipt.window.start.millisecondsSinceEpoch;
    final step = receipt.window.end.difference(receipt.window.start).inMilliseconds ~/
        receipt.processed;
    String l(String ar, String en) => previewLabel(context, ar, en);
    String utc(int bar) => _deepUtcMinuteText(
      DateTime.fromMillisecondsSinceEpoch(start + step * bar, isUtc: true));
    return PreviewRow(
      key: const Key('deep-closed-trades'),
      title: l('الصفقات المغلقة', 'Closed trades'),
      subtitle: rows == null
          ? l('لم تُحفظ تفاصيل الصفقات في هذا الإصدار', 'Trade details were not retained in this receipt')
          : l('آخر ${rows.length} من ${broker.closedTrades}',
              'Last ${rows.length} of ${broker.closedTrades}'),
      onTap: rows == null || rows.isEmpty ? null : () async {
        final chosen = await showPreviewPanel<int>(
        context,
        l('الصفقات المغلقة · محاكاة', 'Closed trades · simulation'),
        Builder(builder: (panel) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, trade) in rows.reversed.indexed)
              PreviewRow(
                key: ValueKey('deep-closed-trade-$index'),
                title: '${trade.direction == 'long' ? l('شراء', 'Long') : l('بيع', 'Short')} · ${trade.net}',
                subtitleLines: 4,
                subtitle: [
                  '${l('شمعة الدخول UTC', 'Entry candle UTC')}: ${utc(trade.entryBar)} · ${trade.entryPrice}',
                  '${l('شمعة الخروج UTC', 'Exit candle UTC')}: ${utc(trade.exitBar)} · ${trade.exitPrice}',
                  '${l('الكمية', 'Qty')}: ${trade.quantity}',
                  if (replay != null) l('افتح Replay عند إغلاق الخروج', 'Replay at the exit close'),
                ].join('\n'),
                onTap: replay == null ? null : () => Navigator.of(panel).pop(trade.exitBar),
              ),
          ],
        )),
        );
        if (!mounted || chosen == null || replay == null ||
            !identical(_receipt, receipt)) return;
        _openReplay(replay, initialClose: start + step * (chosen + 1));
      },
    );
  }

  List<Widget> _simulationResultWidgets(BuildContext context,
      PreviewDeepBrokerSummary broker) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return [
      PreviewHeading(title: l('نتائج المحاكاة', 'Simulation results')),
      if (broker.equityCurve.isNotEmpty)
        PreviewDeepEquityCurve(key: ObjectKey(broker), points: broker.equityCurve),
      PreviewRow(
        key: const Key('deep-monthly-risk'),
        title: l('العائد المعدّل بالمخاطر', 'Risk-adjusted returns'),
        subtitle: broker.monthlyRisk == null
            ? l('لا توجد عينة شهرية مؤهلة', 'No qualified monthly sample')
            : l('${broker.monthlyRisk!.count} أشهر UTC مكتملة',
                '${broker.monthlyRisk!.count} complete UTC months'),
        onTap: () => showPreviewPanel<void>(
          context, l('العائد المعدّل بالمخاطر', 'Risk-adjusted returns'),
          PreviewMonthlyRiskDetails(broker.monthlyRisk), fitContent: true,
        ),
      ),
      for (final (label, value) in [
        (l('الصفقات المغلقة', 'Closed trades'), '${broker.closedTrades}'),
        (l('التنفيذات', 'Fills'), '${broker.fills}'),
        (l('حقوق الحساب', 'Equity'), broker.equity),
        (l('صافي الربح', 'Net profit'), broker.netProfit),
        (l('الربح المفتوح', 'Open profit'), broker.openProfit),
        (l('أقصى تراجع عند الإغلاق', 'Max bar-close drawdown'), broker.maxDrawdown),
      ]) PreviewRow(title: label, subtitle: value),
    ];
  }

  PreviewDeepCancellation? _preflighting;
  PreviewDeepVerifiedPreflight? _preflight;
  bool _preflightUnavailable = false;
  PreviewDeepDriver? get _driver => widget.retirement?.value == true
      ? null : widget.driver ?? _mountedDriver;
  bool get _busy => _cancellation != null;

  @override
  void initState() {
    super.initState();
    widget.retirement?.addListener(_retire);
    _discover();
  }

  void _retire() {
    if (!mounted || widget.retirement?.value != true) return;
    _cancellation?.cancel();
    _mount?.cancel();
    _resetPreflight();
    _mount = null;
    _mountedDriver = null;
    _stopTimer();
    setState(() => _state = _Run.cancelled);
  }

  void _discover() {
    if (widget.retirement?.value == true) return;
    final discovery = widget.discoverDriver;
    if (widget.driver != null || discovery == null) return;
    final token = PreviewDeepCancellation();
    _mount = token;
    unawaited(() async {
      PreviewDeepDriver? result;
      try {
        result = await discovery(token);
      } on Object {
        // A failed mount is never replaced with chart or synthetic rows.
      }
      if (!mounted || !identical(_mount, token) || token.requested) return;
      setState(() {
        _mountedDriver = result;
        _mount = null;
      });
    }());
  }

  @override
  void didUpdateWidget(covariant PreviewDeepBacktest oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A replacement report capability can identify a different Pine revision
    // even when the archive driver itself is unchanged.
    if (!identical(oldWidget.reportAccess, widget.reportAccess)) {
      _runReports = null;
      _savedReceipt = null;
      _reportNotice = null;
    }
    if (!identical(oldWidget.driver, widget.driver) ||
        !identical(oldWidget.discoverDriver, widget.discoverDriver)) {
      _resetPreflight();
      _mount?.cancel();
      _mount = null;
      _mountedDriver = null;
      _epoch++;
      if (_cancellation case final previous?) {
        previous.cancel();
        _state = _Run.cancelling;
      } else {
        _reset();
      }
      _discover();
    }
  }

  @override
  void dispose() {
    widget.retirement?.removeListener(_retire);
    _epoch++;
    _cancellation?.cancel();
    _preflighting?.cancel();
    _mount?.cancel();
    _stopTimer();
    _from.dispose();
    _until.dispose();
    super.dispose();
  }

  void _resetPreflight() {
    _preflighting?.cancel();
    _preflighting = null;
    _preflight = null;
    _preflightUnavailable = false;
  }

  void _selectMountedOverlap(PreviewDeepCoverage coverage) {
    if (_busy || !identical(_driver?.coverage, coverage)) return;
    final requested = coverage.forPeriod(
      _period,
      from: _from.text,
      until: _until.text,
    );
    final overlap =
        requested == null ? null : coverage.selectableMountedOverlap(requested);
    if (overlap == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _period = PreviewDeepPeriod.custom;
      _from.text = _deepUtcMinuteText(overlap.start);
      _until.text = _deepUtcMinuteText(overlap.end);
      _reset();
    });
  }

  Future<void> _checkWindow(PreviewDeepWindow window) async {
    final driver = _driver;
    if (driver is! PreviewDeepPreflightSource || _busy || _preflighting != null) {
      return;
    }
    final token = PreviewDeepCancellation();
    final selected = _period;
    final Object horizon = switch (selected) {
      PreviewDeepPeriod.oneMonth => '1m',
      PreviewDeepPeriod.threeMonths => '3m',
      PreviewDeepPeriod.sixMonths => '6m',
      PreviewDeepPeriod.all => 'all',
      PreviewDeepPeriod.custom => 'custom',
      _ => selected.months! ~/ 12,
    };
    setState(() {
      _preflighting = token;
      _preflight = null;
      _preflightUnavailable = false;
    });
    PreviewDeepVerifiedPreflight? report;
    try {
      report = await (driver as PreviewDeepPreflightSource).preflight(
        horizon: horizon,
        customStart: selected == PreviewDeepPeriod.custom ? window.start : null,
        end: window.end,
        cancellation: token,
      );
    } on Object {
      // Preserve the explicit local-only fallback, never a verified label.
    }
    if (!mounted || !identical(_preflighting, token) || token.requested ||
        !identical(driver, _driver) || selected != _period) {
      return;
    }
    setState(() {
      _preflighting = null;
      _preflight = report?.start == window.start && report?.end == window.end
          ? report
          : null;
      _preflightUnavailable = _preflight == null;
    });
  }

  void _stopTimer() {
    _ticks?.cancel();
    _ticks = null;
    _clock.stop();
  }

  void _reset() {
    _resetPreflight();
    _stopTimer();
    _clock.reset();
    _state = _Run.idle;
    _processed = _target = 0;
    _observedProgress = false;
    _receipt = _savedReceipt = null;
    _runReports = null;
    _reportNotice = null;
  }

  void _cancel() {
    _cancellation?.cancel();
    if (mounted && _busy) setState(() => _state = _Run.cancelling);
  }

  Future<void> _backWhileRunning() async {
    final job = _cancellation;
    if (_confirmingBack || job == null || job.requested ||
        _state != _Run.running) return;
    final epoch = _epoch;
    _confirmingBack = true;
    try {
      final stop = await showPreviewPanel<bool>(
        context,
        previewLabel(context, 'الاختبار ما زال يعمل', 'Backtest still running'),
        Builder(builder: (panel) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PreviewRow(
              key: const ValueKey('deep-back-keep-running'),
              title: previewLabel(panel, 'متابعة التشغيل', 'Keep simulation running'),
              subtitle: previewLabel(panel,
                'العودة إلى تقدم هذا الاختبار.',
                'Return to this run’s progress.'),
              onTap: () => Navigator.of(panel).pop(false),
            ),
            PreviewRow(
              key: const ValueKey('deep-back-confirm-cancel'),
              title: previewLabel(panel, 'إلغاء هذا التشغيل', 'Cancel this run'),
              subtitle: previewLabel(panel,
                'لن يُنشر تقرير عند الإلغاء.',
                'A cancelled run publishes no report.'),
              onTap: () => Navigator.of(panel).pop(true),
            ),
          ],
        )),
        compact: true,
        fitContent: true,
      );
      if (mounted && stop == true && _epoch == epoch &&
          identical(_cancellation, job) && !job.requested &&
          _state == _Run.running) {
        _cancel();
      }
    } finally {
      _confirmingBack = false;
    }
  }

  Future<void> _run(PreviewDeepWindow window, int count) async {
    final driver = _driver;
    if (driver == null ||
        _busy ||
        _preflighting != null || _reportBusy ||
        driver.coverage.barsIn(window) != count ||
        count > driver.coverage.maxRunBars) {
      return;
    }
    final epoch = ++_epoch;
    final cancellation = PreviewDeepCancellation();
    setState(() {
      _state = _Run.running;
      _receipt = _savedReceipt = null;
      _runReports = widget.reportAccess;
      _reportNotice = null;
      _cancellation = cancellation;
      _processed = 0;
      _observedProgress = false;
      _target = count;
      _clock
        ..reset()
        ..start();
    });
    _ticks = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && identical(_cancellation, cancellation)) setState(() {});
    });
    bool current() => mounted && _epoch == epoch;
    var malformedProgress = false;
    PreviewDeepReceipt? verified;
    _Run terminal;
    try {
      final report = await driver.run(
        window,
        cancellation: cancellation,
        onProcessed: (next) {
          if (!current() ||
              !identical(_cancellation, cancellation) ||
              cancellation.requested)
            return;
          if (next < _processed || next > count) {
            malformedProgress = true;
            cancellation.cancel();
            return;
          }
          if (!cancellation.requested &&
              (!_observedProgress || next != _processed)) {
            setState(() {
              _observedProgress = true;
              _processed = next;
            });
          }
        },
      );
      if (malformedProgress) {
        terminal = _Run.failed;
      } else if (cancellation.requested) {
        terminal = _Run.cancelled;
      } else if (report.window == window &&
          report.processed == count &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(report.sha256)) {
        terminal = _Run.complete;
        verified = report;
      } else {
        terminal = _Run.failed;
      }
    } on PreviewDeepFailure catch (error) {
      terminal = malformedProgress
          ? _Run.failed
          : cancellation.requested
          ? _Run.cancelled
          : switch (error.kind) {
              PreviewDeepFailureKind.budget => _Run.budget,
              PreviewDeepFailureKind.deadline => _Run.deadline,
              PreviewDeepFailureKind.coverage => _Run.coverage,
              PreviewDeepFailureKind.cancelled => _Run.cancelled,
              PreviewDeepFailureKind.engine => _Run.failed,
            };
    } on Object {
      terminal = !malformedProgress && cancellation.requested
          ? _Run.cancelled
          : _Run.failed;
    }
    if (identical(_cancellation, cancellation)) _stopTimer();
    if (!current()) {
      // Driver replacement fences the result immediately, but does not
      // admit a second worker while this job is still releasing itself.
      if (mounted && identical(_cancellation, cancellation)) {
        setState(() {
          _cancellation = null;
          _reset();
        });
      }
      return;
    }
    setState(() {
      _cancellation = null;
      _state = terminal;
      _receipt = verified;
      if (verified != null) {
        _processed = count;
        _observedProgress = true;
      }
    });
    if (verified != null) widget.onVerified?.call(verified);
  }

  Future<void> _copySummary(PreviewDeepReceipt receipt,
      PreviewDeepCoverage coverage, String payload) async {
    bool current() => mounted && !_busy && _state == _Run.complete &&
        identical(receipt, _receipt) && identical(coverage, _driver?.coverage);
    if (!current()) return;
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: payload));
      copied = true;
    } on Object {
      // The verified result is still valid even if the OS cannot copy it.
    }
    if (!current()) return;
    final note = copied
        ? previewLabel(context, 'نُسخ ملخص المحاكاة', 'Simulation summary copied')
        : previewLabel(context, 'تعذّر نسخ الملخص', 'Could not copy summary');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(note)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    String iso(DateTime value) =>
        value.toIso8601String().replaceFirst('T', ' ');
    final pause = _cancellation?.pause ?? PreviewHostPause.unavailable;
    final coverage = _driver?.coverage;
    final receipt = _receipt;
    final summary = coverage != null && receipt != null && _state == _Run.complete
        ? previewDeepSummaryJson(coverage, receipt) : null;
    final requested = coverage?.forPeriod(
      _period,
      from: _from.text,
      until: _until.text,
    );
    final windowBounds = requested == null ? null : coverage!.boundsFor(requested);
    final mountedOverlap =
        requested == null ? null : coverage!.selectableMountedOverlap(requested);
    final count = windowBounds?.outsideMount == 0 ? windowBounds!.requested : null;
    final admission = switch ((coverage, requested, count)) {
      (null, _, _) when _mount != null => l(
        'جارٍ فحص الأرشيف المحلي الموثّق…',
        'Checking the verified local archive…',
      ),
      (null, _, _) => l(
        'لا يوجد أرشيف محلي موثّق ومحمّل. التشغيل غير متاح.',
        'No verified local archive is mounted. Run is unavailable.',
      ),
      (_, null, _) => l(
        'أدخل تاريخين أو وقتين صالحين بتوقيت UTC، على أن تسبق البداية النهاية.',
        'Enter valid UTC dates or minutes, with the start before the end.',
      ),
      (_, _, null) => l(
        'الفترة خارج التغطية أو لا تتوافق مع فواصل الشموع.',
        'The period is outside coverage or not aligned to the candle grid.',
      ),
      (final mounted?, _, final bars?) when bars > mounted.maxRunBars => l(
        'تتجاوز الفترة ميزانية التشغيل: ${mounted.maxRunBars} شمعة.',
        'The period exceeds the run budget: ${mounted.maxRunBars} candles.',
      ),
      _ => null,
    };
    final status = switch (_state) {
      _Run.idle => null,
      _Run.running => switch (pause) {
        PreviewHostPause.requestingPause => l(
          'طلب الإيقاف المؤقت؛ بانتظار العامل', 'Pause requested; awaiting worker',
        ),
        PreviewHostPause.paused => l(
          'متوقف مؤقتًا عند نقطة معالجة مؤكدة', 'Paused at a confirmed boundary',
        ),
        PreviewHostPause.requestingResume => l(
          'طلب الاستئناف؛ بانتظار العامل', 'Resume requested; awaiting worker',
        ),
        _ => l('تشغيل', 'Running'),
      },
      _Run.cancelling => l(
        'طلب الإلغاء؛ بانتظار المحرك',
        'Cancellation requested; waiting for engine',
      ),
      _Run.complete => l(
        'اكتمل بقرينة متحققة',
        'Completed with a verified receipt',
      ),
      _Run.cancelled => l(
        'أُلغي التشغيل، ولم يُنشر تقرير',
        'Canceled; no report published',
      ),
      _Run.budget => l(
        'توقّف عند حد الموارد، ولم يُنشر تقرير',
        'Resource budget exceeded; no report published',
      ),
      _Run.deadline => l(
        'انتهت مهلة التشغيل، ولم يُنشر تقرير',
        'Run deadline exceeded; no report published',
      ),
      _Run.coverage => l(
        'فشلت تغطية البيانات، ولم يُنشر تقرير',
        'Coverage rejected; no report published',
      ),
      _Run.failed => l(
        'فشل التشغيل، ولم يُنشر تقرير',
        'Run failed; no report published',
      ),
    };
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) unawaited(_backWhileRunning());
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        body: SafeArea(
          child: Column(
            children: [
              PreviewChromeBar(
                title: l('الاختبار التاريخي الموسّع', 'Deep Backtesting'),
                allowTwoTitleLines: true,
                actions: [
                  PreviewAction(
                    key: const ValueKey('deep-back'),
                    label: l('رجوع', 'Back'),
                    icon: Icons.arrow_back,
                    onPressed: () {
                      if (_busy) {
                        unawaited(_backWhileRunning());
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                  ),
                ],
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 16),
                  children: [
                    if (widget.strategyTitle case final title?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: PreviewHeading(title: title),
                      ),
                    PreviewRow(
                      title: l(
                        'تغطية الأرشيف الفعلية',
                        'Actual archive coverage',
                      ),
                      subtitle: coverage == null
                          ? l('غير محمّل', 'Not mounted')
                          : '${coverage.symbol} · ${coverage.timeframe}\n'
                                '${l('شموع مغلقة', 'Closed candles')}: ${coverage.candles}',
                    ),
                    if (coverage != null)
                      _DateRange(
                        start: iso(coverage.firstUtc),
                        end: iso(coverage.endUtc),
                        ink: colors.muted,
                      ),
                    if (_driver
                        case final PreviewDeepArchiveReplaySource replay)
                      PreviewRow(
                        key: const Key('deep-archive-strategy-replay'),
                        title: l(
                          'Replay الاستراتيجية من الأرشيف',
                          'Replay strategy from archive',
                        ),
                        subtitle: l(
                          'محاكاة من بداية الأرشيف أو نقطة موثّقة',
                          'Simulation from archive start or a verified checkpoint',
                        ),
                        onTap: _busy ? null : () => _openReplay(replay),
                      ),
                    if (widget.reportAccess case final reports?)
                      PreviewRow(
                        key: const Key('deep-open-saved-report'),
                        title: l('فتح آخر تقرير محفوظ', 'Open last saved report'),
                        subtitle: l('للرمز والفريم وإصدار Pine الحالي',
                            'For this symbol, interval and Pine revision'),
                        onTap: _reportBusy || !_reportCurrent(reports)
                            ? null : () => unawaited(_openSavedReport(reports)),
                      ),
                    if (_reportNotice != null)
                      Semantics(liveRegion: true, child: Text(
                        key: const Key('deep-report-notice'),
                        switch (_reportNotice) {
                          'saved' => l('حُفظ التقرير على هذا الجهاز.', 'Report saved on this device.'),
                          'missing' => l('لا يوجد تقرير محفوظ لهذا النطاق.', 'No saved report for this scope.'),
                          'saveFailed' => l('تعذّر الحفظ. بقيت نتيجة التشغيل معروضة.',
                              'Save failed. The current result was kept.'),
                          _ => l('تعذّر فتح التقرير. بقيت نتيجة التشغيل دون تغيير.',
                              'Could not open the report. The current result was unchanged.'),
                        },
                      )),
                    const SizedBox(height: 6),
                    PreviewHeading(title: l('الفترة', 'Period')),
                    const SizedBox(height: 4),
                    LayoutBuilder(
                      builder: (context, size) {
                        final scale = MediaQuery.textScalerOf(context)
                            .scale(13);
                        final columns = size.maxWidth < 240 || scale > 26
                            ? 1
                            : size.maxWidth < 320 || scale > 18
                            ? 2
                            : 3;
                        final width =
                            (size.maxWidth - (columns - 1) * 4) / columns;
                        return Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final period in PreviewDeepPeriod.values)
                              SizedBox(
                                width: width,
                                child: PreviewAction(
                                  key: ValueKey('deep-period-${period.name}'),
                                  label: l(period.arabic, period.english),
                                  showLabel: true,
                                  labelLines: 2,
                                  flatSelection: true,
                                  tabIndicator: true,
                                  selected: _period == period,
                                  onPressed: _busy
                                      ? null
                                      : () => setState(() {
                                          _period = period;
                                          _reset();
                                        }),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    if (_period == PreviewDeepPeriod.custom) ...[
                      const SizedBox(height: 10),
                      for (final (label, controller, key) in [
                        (l('البداية UTC', 'Start UTC'), _from, 'start'),
                        (
                          l('النهاية غير مشمولة UTC', 'Exclusive end UTC'),
                          _until,
                          'end',
                        ),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TextField(
                            key: ValueKey('deep-custom-$key'),
                            controller: controller,
                            enabled: !_busy,
                            textDirection: TextDirection.ltr,
                            keyboardType: TextInputType.text,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: previewFieldDecoration(
                              context,
                              label: label,
                            ).copyWith(hintText: 'YYYY-MM-DD HH:MM'),
                            onChanged: (_) => setState(_reset),
                          ),
                        ),
                    ],
                    if (requested != null) ...[
                      PreviewRow(
                        title: l('النطاق المحدد', 'Requested window'),
                        subtitle: windowBounds == null
                            ? null
                            : '${l('الشموع المطلوبة', 'Requested candles')}: ${windowBounds.requested}',
                      ),
                      _DateRange(
                        start: iso(requested.start),
                        end: iso(requested.end),
                        ink: colors.muted,
                      ),
                    ],
                    if (windowBounds != null &&
                        windowBounds.outsideMount > 0 &&
                        _preflight == null)
                      PreviewRow(
                        key: const ValueKey('deep-local-window-bounds'),
                        title: l('تقدير محلي حسب حدود الأرشيف', 'Local estimate by archive bounds'),
                        subtitle: l(
                          'داخل حدود الأرشيف: ${windowBounds.insideMount} · خارجها: ${windowBounds.outsideMount}',
                          'Within archive bounds: ${windowBounds.insideMount} · Outside: ${windowBounds.outsideMount}',
                        ),
                      ),
                    if (mountedOverlap != null) ...[
                      PreviewAction(
                        key: const ValueKey('deep-select-mounted-overlap'),
                        label: l('اختيار الجزء داخل حدود الأرشيف',
                            'Select the part within the archive'),
                        showLabel: true,
                        labelLines: 2,
                        onPressed: _busy
                            ? null
                            : () => _selectMountedOverlap(coverage!),
                      ),
                      _DateRange(
                        start: _deepUtcMinuteText(mountedOverlap.start),
                        end: _deepUtcMinuteText(mountedOverlap.end),
                        ink: colors.muted,
                      ),
                    ],
                    if (requested != null && coverage != null) ...[
                      if (_driver is PreviewDeepPreflightSource)
                        PreviewAction(
                          key: const ValueKey('deep-preflight'),
                          label: l('فحص الفترة', 'Check window'),
                          showLabel: true,
                          onPressed: _busy || _preflighting != null
                              ? null
                              : () => unawaited(_checkWindow(requested)),
                        ),
                      if (_preflight case final report?)
                        PreviewRow(
                          key: const ValueKey('deep-preflight-result'),
                          title: l('تغطية الأرشيف للفترة', 'Archive window coverage'),
                          subtitle: l(
                            'المطلوب: ${report.candles} · المتاح: ${report.coveredCandles} · الناقص: ${report.uncoveredCandles}',
                            'Requested: ${report.candles} · Covered: ${report.coveredCandles} · Missing: ${report.uncoveredCandles}',
                          ),
                        ),
                      if (_preflight?.exceedsBarBudget == true)
                        Text(l(
                          'تتجاوز الفترة سقف ${coverage.maxRunBars} شمعة.',
                          'Window exceeds the ${coverage.maxRunBars}-candle limit.',
                        )),
                      if (_preflight == null)
                        Text(
                          _preflighting != null
                              ? l('جارٍ فحص الفترة…', 'Checking window…')
                              : _preflightUnavailable || _driver is! PreviewDeepPreflightSource
                              ? l('الفحص المسبق غير متاح؛ التقدير محلي فقط.',
                                  'Preflight unavailable; local estimate only.')
                              : l('التقدير محلي حتى تفحص الفترة.',
                                  'Local estimate until you check the window.'),
                          key: const ValueKey('deep-preflight-note'),
                        ),
                    ],
                    if (admission != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          admission,
                          key: const ValueKey('deep-admission'),
                          style: TextStyle(color: colors.muted, fontSize: 13),
                        ),
                      ),
                    if (status != null) ...[
                      Semantics(
                        liveRegion: true,
                        child: PreviewRow(
                          key: const ValueKey('deep-run-status'),
                          title: status,
                          subtitle: _observedProgress
                              ? '${l('المعالَج', 'Processed')}: $_processed / $_target'
                              : l(
                                  'لم يُرسل العامل عدادًا موثّقًا بعد.',
                                  'No verified count reported by the worker yet.',
                                ),
                        ),
                      ),
                      PreviewRow(
                        key: const ValueKey('deep-run-time'),
                        title: l('زمن التشغيل', 'Elapsed time'),
                        subtitle: '${_clock.elapsed.inSeconds} s',
                      ),
                      if (_observedProgress && _target > 0)
                        PreviewRow(
                          key: const ValueKey('deep-run-progress'),
                          title: l('نسبة الشموع المعالَجة', 'Processed share'),
                          subtitle: switch (_state) {
                            _Run.complete => '100%',
                            _Run.running when _processed == _target => l(
                              'بانتظار النتيجة النهائية',
                              'Awaiting the final receipt',
                            ),
                            _Run.running => '${_processed * 100 ~/ _target}%',
                            _Run.cancelling => l(
                              'ثُبّت العداد بعد طلب الإلغاء',
                              'Count frozen after cancellation request',
                            ),
                            _ => l(
                              'آخر عداد مؤكد؛ لم يُنشر تقرير',
                              'Last verified count; no report published',
                            ),
                          },
                        ),
                    ],
                    if (summary != null && coverage != null && receipt != null)
                      PreviewAction(
                        key: const Key('deep-copy-verified-summary'),
                        label: l('نسخ ملخّص المحاكاة الموثّق', 'Copy verified simulation summary'),
                        showLabel: true,
                        labelLines: 2,
                        icon: Icons.copy_outlined,
                        onPressed: () => unawaited(_copySummary(receipt, coverage, summary)),
                      ),
                    if (receipt?.marketProvenance case final provenance?
                        when summary != null)
                      PreviewRow(
                        key: const Key('deep-market-provenance'),
                        title: l('بصمات بيانات المحاكاة', 'Simulation data fingerprints'),
                        subtitle: l('من الإيصال النهائي للمحرك', 'From the final engine receipt'),
                        onTap: () => showPreviewDeepMarketProvenance(context, provenance),
                      ),
                    if (receipt?.broker case final broker?) ...[
                      if (widget.reportAccess case final reports?
                          when identical(reports, _runReports))
                        PreviewRow(
                          key: const Key('deep-save-report'),
                          title: identical(_savedReceipt, receipt)
                              ? l('التقرير محفوظ', 'Report saved')
                              : l('حفظ التقرير على هذا الجهاز', 'Save report on this device'),
                          onTap: _reportBusy || identical(_savedReceipt, receipt) ||
                              receipt!.marketProvenance?.valid != true || !_reportCurrent(reports)
                              ? null : () => unawaited(_saveReport(reports, receipt)),
                        ),
                      if (_driver case final PreviewDeepArchiveReplaySource replay when coverage != null)
                        PreviewRow(
                          key: const Key('deep-replay-report-start'),
                          title: l('Replay من أول إغلاق في فترة التقرير',
                            'Replay from the first close in this report'),
                          subtitle: l(
                            'تعرض الإعادة الأرشيف حتى الإغلاق المختار. قد تختلف تهيئة الاستراتيجية عن الاختبار.',
                            'Replay reveals the archive through the selected close. Strategy warm-up may differ from this backtest.'),
                          onTap: _busy ? null : () => _openReplay(replay,
                            initialClose: receipt!.window.start.millisecondsSinceEpoch +
                                coverage.interval.inMilliseconds),
                        ),
                      ..._simulationResultWidgets(context, broker),
                      _closedTradesRow(context, receipt!,
                        replay: _driver is PreviewDeepArchiveReplaySource
                          ? _driver as PreviewDeepArchiveReplaySource : null),
                    ],
                  ],
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.line)),
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: _busy
                      ? Wrap(
                          spacing: 8,
                          children: [
                            if (pause != PreviewHostPause.unavailable)
                              PreviewAction(
                                key: const ValueKey('deep-pause'),
                                label: switch (pause) {
                                  PreviewHostPause.paused => l('استئناف', 'Resume'),
                                  PreviewHostPause.requestingPause => l('طلب الإيقاف المؤقت…', 'Pausing…'),
                                  PreviewHostPause.requestingResume => l('طلب الاستئناف…', 'Resuming…'),
                                  _ => l('إيقاف مؤقت', 'Pause'),
                                },
                                showLabel: true,
                                labelLines: 2,
                                onPressed: pause == PreviewHostPause.running || pause == PreviewHostPause.paused
                                    ? () {
                                        if (_cancellation?.requestPause(pause == PreviewHostPause.running) == true) {
                                          setState(() {});
                                        }
                                      }
                                    : null,
                              ),
                            PreviewAction(
                              key: const ValueKey('deep-cancel'),
                              label: l('إلغاء التشغيل', 'Cancel run'),
                              showLabel: true,
                              labelLines: 2,
                              onPressed: _state == _Run.cancelling ? null : _cancel,
                            ),
                          ],
                        )
                      : PreviewAction(
                          key: const ValueKey('deep-run'),
                          label: l('تشغيل المحاكاة', 'Run simulation'),
                          showLabel: true,
                          labelLines: 2,
                          icon: Icons.play_arrow,
                          onPressed:
                              !_reportBusy && _preflighting == null &&
                                  (_preflight == null ||
                                      (!_preflight!.exceedsBarBudget &&
                                          _preflight!.uncoveredCandles == 0)) &&
                                  admission == null &&
                                  requested != null &&
                                  count != null
                              ? () => unawaited(_run(requested, count))
                              : null,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateRange extends StatelessWidget {
  const _DateRange({required this.start, required this.end, required this.ink});
  final String start, end;
  final Color ink;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          start,
          textDirection: TextDirection.ltr,
          style: TextStyle(color: ink, fontSize: 12),
        ),
        Text(
          end,
          textDirection: TextDirection.ltr,
          style: TextStyle(color: ink, fontSize: 12),
        ),
      ],
    ),
  );
}

/// Only completed worker samples can enter the result view. Their timestamps,
/// not their list offsets, place them on the time axis.
class PreviewDeepEquityCurve extends StatefulWidget {
  const PreviewDeepEquityCurve({super.key, required this.points});

  final List<PreviewDeepEquityPoint> points;

  @override
  State<PreviewDeepEquityCurve> createState() => _EquityCurveState();
}

class _EquityCurveState extends State<PreviewDeepEquityCurve> {
  int? _selection, _anchor;
  bool _lookingUp = false;
  bool _drawdown = false;
  List<PreviewDeepEquityPoint> get points => widget.points;

  @override
  void didUpdateWidget(covariant PreviewDeepEquityCurve oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.points, points)) {
      _selection = _anchor = null;
      _drawdown = false;
    }
  }

  void _select(int index) {
    final target = index.clamp(0, points.length - 1);
    if (target != _selection) setState(() => _selection = target);
  }

  Future<void> _lookupSample() async {
    if (_lookingUp || points.isEmpty ||
        ModalRoute.of(context)?.isCurrent != true) return;
    _lookingUp = true;
    final receipt = points;
    if (receipt.indexed.any((entry) {
      final (i, sample) = entry;
      return sample.openMs < 0 || sample.openMs > 253402300799999 ||
          (i > 0 && sample.openMs <= receipt[i - 1].openMs);
    })) {
      _lookingUp = false;
      return;
    }
    bool owns() => mounted && identical(points, receipt);
    try {
      final selected = await showPreviewPanel<int>(
        context,
        previewLabel(context, 'عينات التشغيل · UTC', 'Run samples · UTC'),
        _CurveSampleBrowser(points: receipt, owns: owns, selected: _selection),
        fitContent: true,
      );
      if (selected == null || !owns() || selected < 0 ||
          selected >= receipt.length ||
          ModalRoute.of(context)?.isCurrent != true) return;
      _select(selected);
    } finally {
      _lookingUp = false;
    }
  }

  void _pick(double dx, double width) {
    if (width <= 12) return;
    final first = points.first.openMs;
    final fraction = ((dx - 6) / (width - 12)).clamp(0.0, 1.0);
    final instant = first + (points.last.openMs - first) * fraction;
    var lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (points[mid].openMs < instant) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    _select(
        lo > 0 && instant - points[lo - 1].openMs <= points[lo].openMs - instant
            ? lo - 1
            : lo);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    String axisInstant(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    final firstMs = points.isEmpty ? 0 : points.first.openMs;
    final lastMs = points.isEmpty ? 0 : points.last.openMs;
    final sameDay = firstMs ~/ 86400000 == lastMs ~/ 86400000;
    final shortAcrossMidnight = !sameDay && lastMs - firstMs < 86400000;
    String axisLabel(int ms) {
      final iso = axisInstant(ms);
      final date = iso.substring(0, 10);
      if (!sameDay && !shortAcrossMidnight) return date;
      final sameMinute = firstMs ~/ 60000 == lastMs ~/ 60000;
      final sameSecond = firstMs ~/ 1000 == lastMs ~/ 1000;
      final precision = !sameMinute ? 16 : !sameSecond ? 19 : 23;
      final time = iso.substring(11, precision);
      if (firstMs == lastMs || shortAcrossMidnight) return '$date\n$time';
      return time;
    }
    final hasDrawdown = points.every((point) => point.drawdown != null);
    final title = _drawdown
        ? l('منحنى التراجع', 'Drawdown curve')
        : l('منحنى رصيد المحاكاة', 'Simulated equity curve');
    final detail = _drawdown
        ? l('التراجع عن أعلى رصيد عند إغلاق الشموع · UTC',
            'Loss from the running bar-close equity peak · UTC')
        : l(
            'عينات من التشغيل المكتمل · UTC',
            'Samples from the completed run · UTC',
          );
    String sampleLabel(int index) {
      final point = points[index];
      return '${DateTime.fromMillisecondsSinceEpoch(point.openMs, isUtc: true).toIso8601String()} · ${_drawdown ? point.drawdown : point.equity}';
    }

    final selected = _selection, anchor = _anchor;
    final measurement = anchor == null || selected == null
        ? null
        : previewDeepMeasureSamples(points, anchor, selected);

    final selectedLabel = selected == null ? null : sampleLabel(selected);
    final next = selected == points.length - 1 ? null : (selected ?? -1) + 1;
    final previous = selected == null || selected == 0 ? null : selected - 1;
    final inspect =
        l('المس المنحنى لفحص عينة', 'Touch the curve to inspect a sample');
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasDrawdown) ...[
            LayoutBuilder(builder: (context, limits) {
              final choices = [
                PreviewAction(
                  key: const Key('deep-curve-select-equity'),
                  label: l('الرصيد', 'Equity'),
                  showLabel: true,
                  flatSelection: true,
                  tabIndicator: true,
                  selected: !_drawdown,
                  onPressed: () => setState(() => _drawdown = false),
                ),
                PreviewAction(
                  key: const Key('deep-curve-select-drawdown'),
                  label: l('التراجع', 'Drawdown'),
                  showLabel: true,
                  flatSelection: true,
                  tabIndicator: true,
                  selected: _drawdown,
                  onPressed: () => setState(() => _drawdown = true),
                ),
              ];
              if (limits.maxWidth < 178 ||
                  MediaQuery.textScalerOf(context).scale(13) > 23) {
                return Column(children: choices);
              }
              return Row(children: [
                Expanded(child: choices.first),
                const SizedBox(width: 8),
                Expanded(child: choices.last),
              ]);
            }),
            const SizedBox(height: 8),
          ],
          PreviewHeading(title: title),
          const SizedBox(height: 4),
          Text(detail, style: TextStyle(color: colors.muted, fontSize: 12)),
          const SizedBox(height: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                LayoutBuilder(
                    builder: (_, constraints) => Semantics(
                          label: '$title · $detail',
                          value: selectedLabel ??
                              l('لا توجد عينة محددة', 'No sample selected'),
                          increasedValue:
                              next == null ? null : sampleLabel(next),
                          decreasedValue:
                              previous == null ? null : sampleLabel(previous),
                          onIncrease: next == null ? null : () => _select(next),
                          onDecrease:
                              previous == null ? null : () => _select(previous),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (event) => _pick(
                                event.localPosition.dx, constraints.maxWidth),
                            onHorizontalDragStart: (event) => _pick(
                                event.localPosition.dx, constraints.maxWidth),
                            onHorizontalDragUpdate: (event) => _pick(
                                event.localPosition.dx, constraints.maxWidth),
                            child: SizedBox(
                              width: double.infinity,
                              height: 112,
                              child: CustomPaint(
                                key: Key(_drawdown
                                    ? 'deep-drawdown-curve'
                                    : 'deep-equity-curve'),
                                painter: _EquityPainter(
                                  points,
                                  colors.accent,
                                  colors.line,
                                  _selection,
                                  _anchor,
                                  _drawdown,
                                ),
                              ),
                            ),
                          ),
                        )),
                Row(
                  children: [
                    Expanded(
                        child: Text(
                      axisLabel(firstMs),
                      semanticsLabel: axisInstant(firstMs),
                      key: const Key('deep-equity-first'),
                      style: TextStyle(color: colors.muted, fontSize: 11),
                    )),
                    if (points.last.openMs != points.first.openMs) ...[
                      const SizedBox(width: 6),
                      Expanded(
                          child: Text(
                        axisLabel(lastMs),
                        semanticsLabel: axisInstant(lastMs),
                        key: const Key('deep-equity-last'),
                        textAlign: TextAlign.end,
                        style: TextStyle(color: colors.muted, fontSize: 11),
                      )),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  selectedLabel ?? inspect,
                  key: const ValueKey('deep-equity-sample'),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
                if (points.length > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(width: 44, child: Transform.flip(
                        flipX: true,
                        child: PreviewAction(
                          key: const Key('deep-curve-previous'),
                          label: l('العينة السابقة', 'Previous sample'),
                          icon: Icons.chevron_right,
                          onPressed: previous == null ? null : () => _select(previous),
                        ),
                      )),
                      const SizedBox(width: 8),
                      SizedBox(width: 44, child: PreviewAction(
                        key: const Key('deep-curve-next'),
                        label: l('العينة التالية', 'Next sample'),
                        icon: Icons.chevron_right,
                        onPressed: next == null ? null : () => _select(next),
                      )),
                    ],
                  ),
              ],
            ),
          ),
          PreviewAction(
            key: const Key('deep-curve-sample-lookup'),
            label: l('البحث عن عينة مرصودة بتوقيت UTC',
                'Find an observed sample in UTC'),
            visibleLabel: l('بحث عن عينة · UTC', 'Find sample · UTC'),
            icon: Icons.search,
            showLabel: true,
            labelLines: 2,
            onPressed: _lookupSample,
          ),
          if (points.length > 1 && selected != null) ...[
            const SizedBox(height: 4),
            OutlinedButton(
              key: const Key('deep-curve-measure'),
              onPressed: () =>
                  setState(() => _anchor = anchor == null ? selected : null),
              child: Text(anchor == null
                  ? l('قياس من هذه العينة', 'Measure from this sample')
                  : l('مسح القياس', 'Clear measurement')),
            ),
            if (anchor != null && selected == anchor)
              Text(
                  l('اختر عينة ثانية من المنحنى.',
                      'Select a second point on the curve.'),
                  key: const Key('deep-curve-measure-pending'),
                  style: TextStyle(color: colors.muted)),
            if (anchor != null && selected != anchor && measurement == null)
              Text(
                  l('لم يتأكد قياس هاتين العينتين.',
                      'This sample span could not be measured.'),
                  style: TextStyle(color: colors.muted)),
            if (measurement != null) _MeasuredSamples(measurement),
          ],
        ],
      ),
    );
  }
}

class _CurveSampleBrowser extends StatefulWidget {
  const _CurveSampleBrowser({
    required this.points, required this.owns, required this.selected,
  });
  final List<PreviewDeepEquityPoint> points;
  final bool Function() owns;
  final int? selected;

  @override
  State<_CurveSampleBrowser> createState() => _CurveSampleBrowserState();
}

class _CurveSampleBrowserState extends State<_CurveSampleBrowser> {
  late final _times = [for (final point in widget.points) point.openMs];
  String _query = '';
  bool _retired = false;

  void _choose(int? index) {
    if (!widget.owns()) {
      setState(() => _retired = true);
      return;
    }
    if (index != null && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final lookup = deepCurveSampleLookup(_times, _query);
    if (_retired || !widget.owns()) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          l('تغيّر التشغيل. أغلق اللوحة وافتح العينات الحالية.',
              'The run changed. Close this panel and open the current samples.'),
          key: const Key('deep-curve-lookup-retired'),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l('لا تظهر إلا العينات التي أصدرها العامل. لا توجد قيم بين العينات.',
              'Only samples emitted by the worker are listed. Nothing between samples is inferred.')),
          const SizedBox(height: 6),
          TextField(
            key: const Key('deep-curve-lookup-query'),
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.search,
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (query) => setState(() => _query = query),
            onSubmitted: (query) =>
                _choose(deepCurveSampleLookup(_times, query).exact),
            decoration: previewFieldDecoration(
              context, label: l('تاريخ أو وقت UTC', 'UTC date or time'),
            ).copyWith(hintText: 'YYYY-MM-DD'),
          ),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              lookup.count == 0
                  ? l('لا توجد عينة بهذا الوقت.', 'No observed sample at this time.')
                  : l('العينات: ${lookup.indices.length} من ${lookup.count}',
                      'Samples: ${lookup.indices.length} of ${lookup.count}'),
              key: const Key('deep-curve-lookup-count'),
              style: TextStyle(color: p.muted),
            ),
          ),
          if (lookup.count > lookup.indices.length)
            Text(l('ضيّق البحث لإظهار عينات أخرى.',
                'Narrow the search to find other samples.')),
          for (final index in lookup.indices)
            PreviewRow(
              key: ValueKey('deep-curve-lookup-point-${_times[index]}'),
              title: DateTime.fromMillisecondsSinceEpoch(
                  _times[index], isUtc: true).toIso8601String(),
              titleDirection: TextDirection.ltr,
              subtitle: l('الرصيد: ${widget.points[index].equity}',
                  'Equity: ${widget.points[index].equity}'),
              trailing: index == widget.selected
                  ? const Padding(
                      padding: EdgeInsetsDirectional.only(end: 12),
                      child: Icon(Icons.check, size: 18),
                    )
                  : null,
              onTap: () => _choose(index),
            ),
        ],
      ),
    );
  }
}

class _MeasuredSamples extends StatelessWidget {
  const _MeasuredSamples(this.span);
  final PreviewDeepSampleMeasurement span;

  static String _time(int ms) {
    final iso =
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    return '${iso.split('.').first.replaceFirst('T', ' ')} UTC';
  }

  static String _signed(double number) {
    if (number == 0) return '0';
    final str = number.toStringAsPrecision(10).split('e');
    final significand = str.first.contains('.')
        ? str.first
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '')
        : str.first;
    final clean = str.length == 1 ? significand : '${significand}e${str[1]}';
    return '${number > 0 ? '+' : ''}$clean';
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    Widget cell(String label, String value, String id) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
            Text(value,
                key: Key(id),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                    color: p.ink, fontSize: 14, fontWeight: FontWeight.w700)),
          ]),
        );
    return Semantics(
        liveRegion: true,
        child: Container(
          key: const Key('deep-curve-measured-span'),
          width: double.infinity,
          margin: const EdgeInsets.only(top: 7),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: p.layer,
              border: Border.all(color: p.line),
              borderRadius: BorderRadius.circular(8)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                l('الفرق بين عينتين مرصودتين',
                    'Difference between observed samples'),
                style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
            cell(
                l('أول عينة وآخر عينة', 'First and last sample'),
                '${_time(span.firstMs)}\n${_time(span.lastMs)}',
                'deep-curve-measured-utc'),
            cell(
                l('العينات المرصودة، لا عدد الشموع',
                    'Observed samples, not bar count'),
                '${span.observedSamples}',
                'deep-curve-measured-count'),
            cell(l('تغيّر الرصيد', 'Equity change'), _signed(span.equityChange),
                'deep-curve-measured-equity'),
            if (span.drawdownChange case final loss?)
              cell(
                  l('تغيّر قيمة التراجع عند الإغلاق',
                      'Close drawdown amount change'),
                  _signed(loss),
                  'deep-curve-measured-loss'),
          ]),
        ));
  }
}

class _EquityPainter extends CustomPainter {
  const _EquityPainter(this.points, this.ink, this.grid, this.selection,
      this.anchor, this.drawdown);
  final List<PreviewDeepEquityPoint> points;
  final Color ink, grid;
  final int? selection, anchor;
  final bool drawdown;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 12 || size.height <= 12) return;
    final rect = Rect.fromLTWH(6, 6, size.width - 12, size.height - 12);
    final guide = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var line = 0; line < 3; line++) {
      final y = rect.top + rect.height * line / 2;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), guide);
    }
    double value(PreviewDeepEquityPoint point) =>
        drawdown ? point.drawdown! : point.equity;
    var min = drawdown ? 0.0 : points.first.equity;
    var max = min;
    var norm = 1.0;
    for (final point in points) {
      min = math.min(min, value(point));
      max = math.max(max, value(point));
      norm = math.max(norm, value(point).abs());
    }
    final spread = max / norm - min / norm;
    final first = points.first.openMs;
    final span = points.last.openMs - first;
    Offset at(PreviewDeepEquityPoint point) => Offset(
          span == 0
              ? rect.center.dx
              : rect.left + rect.width * (point.openMs - first) / span,
          spread == 0
              ? (drawdown ? rect.top : rect.center.dy)
              : drawdown
                  ? rect.top + rect.height * (value(point) / norm) / spread
                  : rect.bottom -
                      rect.height *
                          ((value(point) / norm - min / norm) / spread),
        );
    if (anchor case final left? when selection != null) {
      final a = at(points[left]), b = at(points[selection!]);
      canvas.drawRect(
          Rect.fromLTRB(math.min(a.dx, b.dx), rect.top, math.max(a.dx, b.dx),
              rect.bottom),
          Paint()..color = ink.withValues(alpha: .10));
      canvas.drawLine(
          Offset(a.dx, rect.top),
          Offset(a.dx, rect.bottom),
          Paint()
            ..color = ink.withValues(alpha: .85)
            ..strokeWidth = 1);
      canvas.drawCircle(
          a,
          4,
          Paint()
            ..color = ink
            ..strokeWidth = 1.3
            ..style = PaintingStyle.stroke);
    }
    final pen = Paint()
      ..color = ink
      ..strokeWidth = 1.5
      ..isAntiAlias = true;
    final last = at(points.last);
    if (points.length > 1) {
      final start = at(points.first);
      final path = Path()..moveTo(start.dx, start.dy);
      for (final point in points.skip(1)) {
        final next = at(point);
        path.lineTo(next.dx, next.dy);
      }
      pen.style = PaintingStyle.stroke;
      canvas.drawPath(path, pen);
    }
    pen.style = PaintingStyle.fill;
    canvas.drawCircle(last, 2.5, pen);
    if (selection case final index?) {
      final focus = at(points[index]);
      canvas.drawLine(
          Offset(focus.dx, rect.top),
          Offset(focus.dx, rect.bottom),
          Paint()
            ..color = ink.withValues(alpha: .55)
            ..strokeWidth = 1);
      canvas.drawCircle(focus, 4, pen);
    }
  }

  @override
  bool shouldRepaint(_EquityPainter oldDelegate) =>
      !identical(points, oldDelegate.points) ||
      ink != oldDelegate.ink ||
      grid != oldDelegate.grid ||
      selection != oldDelegate.selection ||
      anchor != oldDelegate.anchor ||
      drawdown != oldDelegate.drawdown;
}
