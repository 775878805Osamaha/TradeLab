import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_compare_viewport.dart';
import 'preview34_ui.dart';
import 'preview34_quant_workspace.dart';
import 'preview_fixture.dart';

enum Preview34CompareFrame {
  five('5m', '5', 300000),
  fifteen('15m', '15', 900000);

  const Preview34CompareFrame(this.interval, this.pine, this.stepMs);
  final String interval;
  final String pine;
  final int stepMs;

  static Preview34CompareFrame? fromInterval(String interval) {
    for (final frame in values) {
      if (frame.interval == interval) return frame;
    }
    return null;
  }

  static Preview34CompareFrame? fromPine(String pine) {
    for (final frame in values) {
      if (frame.pine == pine) return frame;
    }
    return null;
  }
}

const _minBars = previewCompareMinBars;
const _maxBars = previewCompareMaxBars;
const _maxDateMs = 253402300799999;
const _compareSymbols = {'BINANCE:BTCUSDT', 'BINANCE:ETHUSDT'};

typedef PreviewComparePair = ({PineChartCandle main, PineChartCandle peer});

/// Accept only equal, strictly contiguous, raw closed BTC/ETH 5m or 15m
/// spans. The current chart's last visible close pins the peer's horizon.
List<PreviewComparePair> preview34ComparePairs(
  PreviewFixture primary,
  PreviewFixture companion,
  int cutoff,
) {
  if (primary.symbol == companion.symbol ||
      primary.timeframe != companion.timeframe) {
    throw const FormatException('Unsupported comparison identity');
  }
  final a = _validateWindow(primary, cutoff),
      b = _validateWindow(companion, cutoff);
  final count = math.min(a.length, b.length);
  final result = <PreviewComparePair>[];
  for (var i = 0; i < count; i++) {
    final main = a[a.length - count + i], peer = b[b.length - count + i];
    if (main.openUtcMs != peer.openUtcMs ||
        main.closeUtcMs != peer.closeUtcMs) {
      throw const FormatException('Unmatched comparison candle');
    }
    result.add((main: main, peer: peer));
  }
  return List.unmodifiable(result);
}

List<PineChartCandle> _validateWindow(
  PreviewFixture fixture,
  int cutoff,
) {
  final frame = Preview34CompareFrame.fromPine(fixture.timeframe);
  if (frame == null ||
      !_compareSymbols.contains(fixture.symbol) ||
      cutoff <= 0 ||
      cutoff > _maxDateMs ||
      cutoff % frame.stepMs != 0) {
    throw const FormatException('Unsupported comparison identity');
  }
  if (fixture.script != null ||
      fixture.feeds.isNotEmpty ||
      fixture.candles.length < _minBars ||
      fixture.candles.length > _maxBars) {
    throw const FormatException('Unexpected comparison source');
  }
  final bars = fixture.candles;
  var lastEnd = bars.first.openUtcMs;
  for (final bar in bars) {
    if (!bar.confirmed ||
        bar.openUtcMs < 0 ||
        bar.openUtcMs % frame.stepMs != 0 ||
        bar.openUtcMs != lastEnd ||
        bar.closeUtcMs != bar.openUtcMs + frame.stepMs ||
        bar.closeUtcMs > cutoff) {
      throw const FormatException('Invalid comparison candle identity');
    }
    bar.toPineBar();
    final c = bar.candle;
    if (c.low <= 0 || c.high > double.maxFinite / 4)
      throw const FormatException('Nonpositive market price');
    lastEnd = bar.closeUtcMs;
  }
  if (lastEnd != cutoff) {
    throw const FormatException('Unwitnessed comparison end');
  }
  return bars;
}

typedef PreviewCompareIndexed = ({double main, double peer});

/// Index each market independently to the first admitted close. The anchor
/// belongs to the entire immutable matched window, never to the viewport.
List<PreviewCompareIndexed>? preview34CompareIndexed(List<PreviewComparePair> bars) {
  if (bars.length < _minBars || bars.length > _maxBars) return null;
  final anchor = bars.first;
  double? index(double base, double close) {
    if (!base.isFinite || !close.isFinite || base <= 0 || close <= 0) {
      return null;
    }
    final ratio = close / base;
    final level = ratio >= 1e-300
        ? (ratio * 100)
        : math.exp(math.log(close) - math.log(base) + math.log(100));
    // The margin keeps the rendered axis arithmetic finite too. Raw candles
    // remain available even if an index is not representable.
    return level > 0 && level <= double.maxFinite / 4 ? level : null;
  }

  final levels = <PreviewCompareIndexed>[];
  for (final bar in bars) {
    final main = index(anchor.main.candle.close, bar.main.candle.close);
    final peer = index(anchor.peer.candle.close, bar.peer.candle.close);
    if (main == null || peer == null) return null;
    levels.add((main: main, peer: peer));
  }
  return List.unmodifiable(levels);
}

typedef PreviewCompareResearch = ({
  int firstCloseUtcMs,
  int lastCloseUtcMs,
  int returnCount,
  double mainLogReturn,
  double peerLogReturn,
  double mainLastPeriod,
  double peerLastPeriod,
  double? correlation,
});

/// Input is the immutable, matched output of [preview34ComparePairs].
/// Each sample is log(close[i] / close[i-1]) at the same UTC close.
PreviewCompareResearch preview34CompareResearch(List<PreviewComparePair> bars) {
  if (bars.length < 2 || bars.length > _maxBars) {
    throw const FormatException('Invalid paired research range');
  }
  double logReturn(double previous, double current) {
    final delta = (current - previous) / previous;
    // Preserve precision for almost-unchanged prices where 1 + delta rounds.
    if (delta.abs() < 1e-8) return delta - delta * delta / 2;
    final ratio = current / previous;
    if (ratio > 0 && ratio.isFinite) return math.log(ratio);
    return math.log(current) - math.log(previous);
  }

  var meanX = 0.0, meanY = 0.0, varX = 0.0, varY = 0.0, covariance = 0.0;
  for (var i = 1; i < bars.length; i++) {
    final prior = bars[i - 1], next = bars[i];
    final x = logReturn(prior.main.candle.close, next.main.candle.close);
    final y = logReturn(prior.peer.candle.close, next.peer.candle.close);
    final dx = x - meanX, dy = y - meanY;
    meanX += dx / i;
    meanY += dy / i;
    varX += dx * (x - meanX);
    varY += dy * (y - meanY);
    covariance += dx * (y - meanY);
  }
  final denominator = math.sqrt(varX) * math.sqrt(varY);
  return (
    firstCloseUtcMs: bars.first.main.closeUtcMs,
    lastCloseUtcMs: bars.last.main.closeUtcMs,
    returnCount: bars.length - 1,
    mainLogReturn:
        logReturn(bars.first.main.candle.close, bars.last.main.candle.close),
    peerLogReturn:
        logReturn(bars.first.peer.candle.close, bars.last.peer.candle.close),
    mainLastPeriod: logReturn(
        bars[bars.length - 2].main.candle.close, bars.last.main.candle.close),
    peerLastPeriod: logReturn(
        bars[bars.length - 2].peer.candle.close, bars.last.peer.candle.close),
    correlation:
        denominator > 0 ? (covariance / denominator).clamp(-1.0, 1.0) : null,
  );
}

final _compareUtcMinute = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2})$');

/// Locate an exact witnessed candle open in the immutable aligned window.
/// Calendar overflow, another timezone, gaps and unobserved times are never
/// rounded or coerced to a neighboring candle.
int? preview34CompareIndexAtUtc(List<PreviewComparePair> pairs, String input) {
  if (input.length > 32 || pairs.isEmpty) return null;
  final normalized = String.fromCharCodes(input.trim().runes.map((rune) {
    if (rune >= 0x660 && rune <= 0x669) return rune - 0x660 + 0x30;
    if (rune >= 0x6f0 && rune <= 0x6f9) return rune - 0x6f0 + 0x30;
    return rune;
  }));
  final match = _compareUtcMinute.firstMatch(normalized);
  if (match == null || match.end != normalized.length) return null;
  final year = int.parse(match[1]!), month = int.parse(match[2]!), day = int.parse(match[3]!);
  final hour = int.parse(match[4]!), minute = int.parse(match[5]!);
  final date = DateTime.utc(year, month, day, hour, minute);
  if (year < 1970 || date.year != year || date.month != month ||
      date.day != day || date.hour != hour || date.minute != minute) {
    return null;
  }
  final exact = date.millisecondsSinceEpoch;
  var start = 0, end = pairs.length;
  while (start < end) {
    final probe = (start + end) ~/ 2;
    if (pairs[probe].main.openUtcMs < exact) {
      start = probe + 1;
    } else {
      end = probe;
    }
  }
  return start < pairs.length && pairs[start].main.openUtcMs == exact &&
      pairs[start].peer.openUtcMs == exact ? start : null;
}

String _compareDate(int utc) =>
    '${DateTime.fromMillisecondsSinceEpoch(utc, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';

class Preview34MarketCompare extends StatefulWidget {
  const Preview34MarketCompare({
    super.key,
    required this.primary,
    required this.companion,
    required this.cutoff,
    required this.loadPeer,
    required this.retired,
    required this.current,
    required this.cancel,
    this.researchWorkspace,
  });

  final PreviewFixture primary;
  final String companion;
  final int cutoff;
  final Future<PreviewFixture> Function() loadPeer;
  final Future<void> retired;
  final bool Function() current;
  final VoidCallback cancel;
  final PreviewQuantWorkspace? researchWorkspace;

  @override
  State<Preview34MarketCompare> createState() => _CompareState();
}

class _CompareState extends State<Preview34MarketCompare> {
  List<PreviewComparePair>? _pairs;
  bool _failed = false;
  bool _requested = false;
  bool _showResearch = false;
  bool _showIndex = false;
  List<PreviewCompareIndexed>? _indexed;
  PreviewQuantAdd? _saved;
  PreviewCompareResearch? _research;
  PreviewCompareResearch? _visibleResearch;
  bool _researchVisibleOnly = false;
  bool _retired = false;
  int? _selected;
  double _first = 0, _window = 28;
  double _startFirst = 0, _startWindow = 28, _focalX = 0;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.retired.then((_) {
        if (!mounted) return;
        widget.cancel();
        setState(() {
          _retired = true;
          _pairs = null;
          _research = null;
          _indexed = null;
          _showResearch = false;
          _showIndex = false;
        });
      }),
    );
    try {
      if (!_compareSymbols.contains(widget.companion) ||
          widget.companion == widget.primary.symbol) {
        throw const FormatException('Unsupported peer');
      }
      _validateWindow(widget.primary, widget.cutoff);
    } on Object {
      _failed = true;
    }
  }

  void _confirm() {
    if (_requested || _failed || _retired || !widget.current()) return;
    setState(() => _requested = true);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final peer = await widget.loadPeer().timeout(const Duration(seconds: 21));
      if (!mounted || _retired || !widget.current()) return;
      if (peer.symbol != widget.companion) {
        throw const FormatException('Unexpected peer');
      }
      final pairs = preview34ComparePairs(widget.primary, peer, widget.cutoff);
      final indexed = preview34CompareIndexed(pairs);
      setState(() {
        _pairs = pairs;
        _indexed = indexed;
        _window = math.min(28, pairs.length).toDouble();
        _first = pairs.length - _window;
        _selected = pairs.length - 1;
      });
    } on Object {
      widget.cancel();
      if (!mounted || _retired || !widget.current()) return;
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    widget.cancel();
    super.dispose();
  }

  double _clampFirst(double value, double visible) =>
      value.clamp(0.0, _pairs!.length - visible).toDouble();

  void _zoom(double factor) {
    final pairs = _pairs;
    if (pairs == null || _retired || !widget.current()) return;
    final next = (_window / factor).clamp(_minBars, pairs.length).toDouble();
    final center = _first + _window / 2;
    setState(() {
      _window = next;
      _first = _clampFirst(center - next / 2, next);
    });
  }

  void _inspect(double local, double width) {
    final pairs = _pairs;
    if (pairs == null || _retired || !widget.current() || width <= 0) return;
    final index = (_first + local / width * _window).floor();
    setState(() => _selected = index.clamp(0, pairs.length - 1).toInt());
  }

  void _inspectIndex(int delta) => _visitIndex(_selected! + delta);

  void _visitIndex(int next) {
    final pairs = _pairs;
    if (pairs == null || _retired || !widget.current() ||
        next < 0 || next >= pairs.length) return;
    setState(() {
      _selected = next;
      if (next < _first) _first = _clampFirst(next.toDouble(), _window);
      if (next + 1 > _first + _window) {
        _first = _clampFirst(next + 1 - _window, _window);
      }
    });
  }

  Future<void> _locate() async {
    final pairs = _pairs;
    if (pairs == null || _retired || !widget.current()) return;
    final result = await showPreviewPanel<int>(
      context,
      previewLabel(context, 'انتقل إلى شمعة', 'Go to candle'),
      _CompareUtcLocator(
        pairs: pairs, retired: widget.retired, current: widget.current,
      ),
      fitContent: true,
    );
    if (!mounted || result == null || !identical(pairs, _pairs)) return;
    _visitIndex(result);
  }

  bool _choosingViewport = false;

  Future<void> _chooseViewport() async {
    final pairs = _pairs;
    final selected = _selected;
    final indexed = _showIndex;
    final ownerRoute = ModalRoute.of(context);
    if (_choosingViewport || pairs == null || selected == null ||
        _retired || !widget.current() || ownerRoute?.isCurrent != true) {
      return;
    }
    _choosingViewport = true;
    final candidates = {
      for (final mode in PreviewCompareViewportPreset.values)
        mode: previewCompareViewport(mode, count: pairs.length, selected: selected),
    };
    bool owns() => mounted && !_retired && widget.current() &&
        identical(pairs, _pairs) && _selected == selected &&
        _showIndex == indexed && !_showResearch;
    try {
      final result = await showPreviewPanel<PreviewCompareViewportPreset>(
        context,
        previewLabel(context, 'نطاق الشارتين', 'Shared chart window'),
        Builder(builder: (panel) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          String title(PreviewCompareViewportPreset mode) => switch (mode) {
            PreviewCompareViewportPreset.all =>
              l('كل الشموع المتطابقة', 'Entire matching window'),
            PreviewCompareViewportPreset.latest =>
              l('آخر 28 شمعة كحد أقصى', 'Latest up to 28 candles'),
            PreviewCompareViewportPreset.selection =>
              l('حول الشمعة المحددة', 'Around selected candle'),
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 6),
                child: Text(l(
                  'يُغيّر النطاق في العرضين. اختيار أحدث نطاق يحدد آخر شمعة.',
                  'Applies to both panes. The latest range selects the last candle.',
                )),
              ),
              for (final entry in candidates.entries)
                if (entry.value case final range?)
                  PreviewTapRegion(
                    key: ValueKey('preview-compare-viewport-${entry.key.name}'),
                    label: title(entry.key),
                    value: l('${range.length} شمعة', '${range.length} candles'),
                    onTap: () {
                      if (ModalRoute.of(panel)?.isCurrent == true) {
                        Navigator.of(panel).pop(owns() ? entry.key : null);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(title(entry.key),
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(l('${range.length} شمعة', '${range.length} candles')),
                          Text(
                            '${_date(pairs[range.first].main.openUtcMs)}\n'
                            '${_date(pairs[range.first + range.length - 1].main.openUtcMs)}',
                            textDirection: TextDirection.ltr,
                            textAlign: Directionality.of(panel) == TextDirection.rtl
                                ? TextAlign.right : TextAlign.left,
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          );
        }),
        fitContent: true,
      );
      final range = result == null ? null : candidates[result];
      if (range == null || !owns() || ownerRoute?.isCurrent != true) {
        return;
      }
      setState(() {
        _first = range.first.toDouble();
        _window = range.length.toDouble();
        _selected = range.selected;
      });
    } finally {
      _choosingViewport = false;
    }
  }

  String _date(int utc) => _compareDate(utc);

  String _price(double value) => value.toStringAsFixed(2);

  Widget _pane(BuildContext context, bool peer) {
    final palette = PreviewPalette.of(context);
    final pairs = _pairs!;
    final selected = pairs[_selected!];
    final bar = peer ? selected.peer : selected.main;
    final symbol =
        (peer ? widget.companion : widget.primary.symbol).split(':').last;
    final viewStart = _first.floor();
    final viewEnd = math.min(pairs.length, (_first + _window).ceil());
    var high = -double.infinity, low = double.infinity;
    for (var i = viewStart; i < viewEnd; i++) {
      final candle = (peer ? pairs[i].peer : pairs[i].main).candle;
      high = math.max(high, candle.high);
      low = math.min(low, candle.low);
    }
    final pad = math.max((high - low) * .06, high * .00001);
    high += pad;
    low = math.max(0, low - pad);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 4),
          child: Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              Text(
                symbol,
                style: TextStyle(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'O ${_price(bar.candle.open)}  H ${_price(bar.candle.high)}  L ${_price(bar.candle.low)}  C ${_price(bar.candle.close)}',
                key: ValueKey('preview-compare-${peer ? 'peer' : 'main'}-ohlc'),
                textDirection: TextDirection.ltr,
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            ],
          ),
        ),
        Expanded(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              children: [
                Expanded(
                  child: _comparisonPlot(
                    ValueKey('preview-compare-${peer ? 'peer' : 'main'}-plot'),
                    _CompareCandles(pairs, peer, _first, _window, low, high,
                        _selected!, palette),
                  ),
                ),
                SizedBox(
                  width: 67,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [high, (high + low) / 2, low]
                          .map(
                            (p) => FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _price(p),
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _comparisonPlot(Key key, CustomPainter painter) =>
      LayoutBuilder(builder: (context, bounds) {
        final width = bounds.maxWidth;
        return GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _inspect(d.localPosition.dx, width),
          onLongPressStart: (d) => _inspect(d.localPosition.dx, width),
          onLongPressMoveUpdate: (d) => _inspect(d.localPosition.dx, width),
          onScaleStart: (d) {
            if (width <= 0 || _retired || !widget.current()) return;
            _startFirst = _first;
            _startWindow = _window;
            _focalX = d.localFocalPoint.dx / width;
          },
          onScaleUpdate: (d) {
            final pairs = _pairs;
            if (width <= 0 || pairs == null || _retired || !widget.current()) {
              return;
            }
            final visible = (_startWindow / d.scale)
                .clamp(_minBars, pairs.length).toDouble();
            final anchor = _startFirst + _focalX * _startWindow;
            setState(() {
              _first = _clampFirst(
                anchor - d.localFocalPoint.dx / width * visible, visible,
              );
              _window = visible;
            });
          },
          child: CustomPaint(painter: painter, child: const SizedBox.expand()),
        );
      });

  Widget _indexPane(BuildContext context, List<PreviewComparePair> pairs) {
    final colors = PreviewPalette.of(context);
    final points = _indexed!;
    final selected = points[_selected!];
    final first = _first.floor();
    final end = math.min(points.length, (_first + _window).ceil());
    var low = 100.0, high = 100.0;
    for (var i = first; i < end; i++) {
      low = math.min(low, math.min(points[i].main, points[i].peer));
      high = math.max(high, math.max(points[i].main, points[i].peer));
    }
    final pad = math.max((high - low) * .06, high * .00001);
    final bottom = math.max(0.0, low - pad), top = high + pad;
    final mainInk = colors.accent;
    final peerInk = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffffb969) : const Color(0xff9a4900);
    String val(double x) => x != 0 && (x.abs() < .001 || x.abs() > 1e7)
        ? x.toStringAsPrecision(4) : x.toStringAsFixed(3);
    String l(String ar, String en) => previewLabel(context, ar, en);

    Widget legend(String ticker, double level, Color ink, String key) => Text(
        '${ticker.split(':').last} · ${val(level)}',
        key: Key(key), textDirection: TextDirection.ltr,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ink));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l('مؤشر 100 عند أول إغلاق مشترك', 'Index 100 at first matched close'),
              style: TextStyle(fontSize: 12, color: colors.ink)),
          Text(_date(pairs.first.main.closeUtcMs),
              key: const Key('preview-compare-index-anchor'),
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 11, color: colors.muted)),
          Wrap(spacing: 12, runSpacing: 3, children: [
            legend(widget.primary.symbol, selected.main, mainInk,
                'preview-compare-index-main'),
            legend(widget.companion, selected.peer, peerInk,
                'preview-compare-index-peer'),
          ]),
        ]),
      ),
      Expanded(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(children: [
            Expanded(child: _comparisonPlot(
              const Key('preview-compare-index-plot'),
              _CompareIndexPainter(points, _first, _window, bottom, top,
                  _selected!, colors, mainInk, peerInk),
            )),
            SizedBox(width: 67, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [top, bottom + (top - bottom) / 2, bottom]
                    .map((value) => FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(val(value),
                              style: TextStyle(fontSize: 11, color: colors.muted)),
                        )).toList(),
              ),
            )),
          ]),
        ),
      ),
    ]);
  }

  void _saveResearch(PreviewCompareResearch data) {
    if (!widget.current() || _retired || _pairs == null ||
        !_showResearch || !identical(data, _research) || data.returnCount < 7) return;
    final workspace = widget.researchWorkspace;
    if (workspace == null) return;
    final mainBtc = widget.primary.symbol == 'BINANCE:BTCUSDT';
    final frame = Preview34CompareFrame.fromPine(widget.primary.timeframe)!;
    final result = workspace.add(PreviewQuantWindow(
      interval: frame.interval,
      firstClose: data.firstCloseUtcMs,
      lastClose: data.lastCloseUtcMs,
      samples: data.returnCount,
      btc: mainBtc ? data.mainLogReturn : data.peerLogReturn,
      eth: mainBtc ? data.peerLogReturn : data.mainLogReturn,
      correlation: data.correlation,
    ));
    setState(() => _saved = result);
  }

  Widget _researchPanel(BuildContext context, PreviewCompareResearch data) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String signed(double value) =>
        '${value > 0 ? '+' : ''}${(value * 100).toStringAsFixed(3)}%';
    final colors = PreviewPalette.of(context);
    Widget value(String key, String label, String result) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: colors.muted, fontSize: 12)),
              const SizedBox(height: 4),
              Text(result,
                  key: Key('preview-compare-research-$key'),
                  textDirection:
                      key == 'correlation' && data.correlation == null
                          ? null
                          : TextDirection.ltr,
                  style: TextStyle(
                      color: colors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        );
    return ListView(
      key: const Key('preview-compare-research-panel'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 18),
      children: [
        Text(l('بحث النافذة المشتركة', 'Paired-window research'),
            style: TextStyle(
                color: colors.ink, fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final visible in [false, true])
          PreviewAction(
            key: ValueKey('preview-compare-research-scope-${visible ? "visible" : "all"}'),
            label: visible
                ? l('الشموع الظاهرة بالكامل', 'Fully visible candles')
                : l('كل الشموع المطابقة', 'All matched candles'),
            showLabel: true,
            selected: _researchVisibleOnly == visible,
            onPressed: visible && _visibleResearch == null ? null : () {
              final pairs = _pairs;
              if (pairs == null || !widget.current() || _retired ||
                  _researchVisibleOnly == visible) return;
              setState(() {
                _researchVisibleOnly = visible;
                _research = visible ? _visibleResearch : preview34CompareResearch(pairs);
                _saved = null;
              });
            },
          ),
        Text(
          _researchVisibleOnly
              ? l('الشموع المغلقة الظاهرة بالكامل عند فتح البحث.',
                  'Fully visible closed candles when research opened.')
              : l('جميع الشموع المغلقة المعتمدة.',
                  'Full verified closed window, not just the visible portion.'),
          style: TextStyle(color: colors.muted),
        ),
        if (data.returnCount < 7)
          Text(l('الحفظ يتطلب سبعة أزواج عوائد على الأقل.',
              'Saving requires at least seven return pairs.')),
        if (widget.researchWorkspace != null) ...[
          OutlinedButton(
            key: const Key('preview-compare-save-research'),
            onPressed: data.returnCount < 7 ? null : () => _saveResearch(data),
            child: Text(l('أضف إلى سجل الأبحاث', 'Add to research lab')),
          ),
          if (_saved case final result?)
            Text(switch (result) {
              PreviewQuantAdd.added => l('أُضيفت لهذه الجلسة.', 'Added for this session.'),
              PreviewQuantAdd.existing => l('هذه النافذة موجودة.', 'This window is already added.'),
              PreviewQuantAdd.full => l('السجل ممتلئ. أزل نافذة من الإعدادات.', 'Lab is full. Remove a window in Settings.'),
              PreviewQuantAdd.invalid => l('تعذّر قبول النافذة.', 'The window was not admitted.'),
            }, key: const Key('preview-compare-save-status'),
              style: TextStyle(color: colors.muted)),
        ],
        value('sample', l('عينات العائد / الشموع', 'Return samples / candles'),
            '${data.returnCount} / ${data.returnCount + 1}'),
        Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                value('scope', l('أول وآخر إغلاق', 'First and last close'),
                    '${_date(data.firstCloseUtcMs)}\n${_date(data.lastCloseUtcMs)}'),
                value(
                    'main',
                    '${widget.primary.symbol.split(':').last} · ln(Cₙ/C₀)',
                    signed(data.mainLogReturn)),
                value('peer', '${widget.companion.split(':').last} · ln(Cₙ/C₀)',
                    signed(data.peerLogReturn)),
              ],
            )),
        value(
            'latest',
            l('آخر فترة (أعلى ثم أسفل)', 'Latest period (top, then bottom)'),
            '${signed(data.mainLastPeriod)} / ${signed(data.peerLastPeriod)}'),
        value(
            'correlation',
            l('ارتباط بيرسون للعوائد المتطابقة',
                'Pearson correlation of matched returns'),
            data.correlation?.toStringAsFixed(4) ??
                l('غير معرّف: التباين صفري', 'Undefined: zero variance')),
        OutlinedButton(
          key: const Key('preview-compare-research-close'),
          onPressed: () => setState(() => _showResearch = false),
          child: Text(l('رجوع إلى المقارنة', 'Back to comparison')),
        ),
      ],
    );
  }

  Widget _setup(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final colors = PreviewPalette.of(context);
    final frame = Preview34CompareFrame.fromPine(widget.primary.timeframe)!;
    final main = widget.primary.symbol.split(':').last;
    final peer = widget.companion.split(':').last;
    Widget field(String caption, String text, String key) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(caption,
                  style: TextStyle(fontSize: 12, color: colors.muted)),
              const SizedBox(height: 4),
              Text(text,
                  key: Key(key),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                      fontSize: 18,
                      color: colors.ink,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        );
    return ListView(
      key: const Key('preview-compare-setup'),
      padding: const EdgeInsetsDirectional.fromSTEB(18, 22, 18, 18),
      children: [
        Text(l('اختر السوق المقارن', 'Choose the comparison market'),
            style: TextStyle(
                fontSize: 21, color: colors.ink, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
            l('نفس الإطار الزمني ولحظة الإغلاق في السوقين. شموع مغلقة فقط.',
                'Both markets use the same timeframe and closing cutoff. Closed candles only.'),
            style: TextStyle(color: colors.muted)),
        const SizedBox(height: 12),
        field(l('الشارت الحالي', 'Current chart'), main,
            'preview-compare-setup-primary'),
        field(l('المصدر والإطار الزمني', 'Source and timeframe'),
            'Binance Spot · ${frame.interval}', 'preview-compare-setup-frame'),
        field(l('آخر إغلاق مؤكد', 'Last confirmed close'), _date(widget.cutoff),
            'preview-compare-setup-cutoff'),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('preview-compare-confirm'),
          onPressed: _confirm,
          child: Text(l('قارن مع $peer', 'Compare with $peer')),
        ),
        TextButton(
          key: const Key('preview-compare-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(l('إلغاء', 'Cancel')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final colors = PreviewPalette.of(context);
    final pairs = !_retired && widget.current() ? _pairs : null;
    return PopScope<void>(
      canPop: !_showResearch || pairs == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showResearch) setState(() => _showResearch = false);
      },
      child: Scaffold(
        key: const Key('preview-compare-route'),
        backgroundColor: colors.surface,
        body: SafeArea(
          child: Column(
            children: [
              PreviewChromeBar(
                title: l('مقارنة الأسواق', 'Market comparison'),
                actions: [
                  if (pairs != null && _indexed != null && !_showResearch)
                    PreviewAction(
                      key: const Key('preview-compare-toggle-index'),
                      icon: _showIndex ? Icons.candlestick_chart : Icons.show_chart,
                      label: _showIndex
                          ? l('عرض الأسعار الأصلية', 'Show raw prices')
                          : l('مقارنة الأداء: أساس 100', 'Compare performance: base 100'),
                      selected: _showIndex,
                      onPressed: () {
                        if (_retired || !widget.current()) return;
                        setState(() => _showIndex = !_showIndex);
                      },
                    ),
                  if (pairs != null && !_showResearch)
                    PreviewAction(
                      key: const Key('preview-compare-research'),
                      label: l('بحث النافذة', 'Window research'),
                      icon: Icons.analytics_outlined,
                      onPressed: () {
                        if (_retired || !widget.current()) return;
                        setState(() {
                          final range = previewCompareResearchRange(
                              _first, _window, pairs.length);
                          _visibleResearch = range == null ? null
                              : preview34CompareResearch(pairs.sublist(range.from, range.end));
                          _research = preview34CompareResearch(pairs);
                          _researchVisibleOnly = false;
                          _saved = null;
                          _showResearch = true;
                        });
                      },
                    ),
                  PreviewAction(
                    key: Key(_showResearch
                        ? 'preview-compare-research-back'
                        : 'preview-compare-back'),
                    label: _showResearch
                        ? l('رجوع إلى المقارنة', 'Back to comparison')
                        : l('رجوع للشارت', 'Back to chart'),
                    icon: Icons.arrow_back,
                    onPressed: () {
                      if (_showResearch) {
                        setState(() => _showResearch = false);
                      } else {
                        Navigator.pop(context);
                      }
                    },
                  ),
                ],
              ),
              if (_showResearch && _research != null && pairs != null)
                Expanded(child: _researchPanel(context, _research!))
              else if (!_requested && !_failed && !_retired && widget.current())
                Expanded(child: _setup(context))
              else if (pairs == null)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        (_retired || !widget.current())
                            ? l(
                                'انتهى سياق المقارنة.',
                                'The comparison context ended.',
                              )
                            : _failed
                                ? l(
                                    'لم تُثبت نافذة مشتركة مكتملة.',
                                    'A complete matching window could not be verified.',
                                  )
                                : l(
                                    'التحقق من شموع السوقين…',
                                    'Verifying the two market histories…',
                                  ),
                        key: const Key('preview-compare-status'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.muted),
                      ),
                    ),
                  ),
                )
              else ...[
                Text(
                  l(
                    'Binance Spot · ${widget.primary.timeframe} دقائق · شموع مغلقة',
                    'Binance Spot · ${widget.primary.timeframe}m · closed candles',
                  ),
                  key: const Key('preview-compare-frame'),
                  style: TextStyle(fontSize: 11, color: colors.muted),
                ),
                if (_showIndex && _indexed != null)
                  Expanded(child: _indexPane(context, pairs))
                else ...[
                  Expanded(child: _pane(context, false)),
                  Divider(height: 1, color: colors.line),
                  Expanded(child: _pane(context, true)),
                ],
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 67, left: 4),
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final scaler = MediaQuery.textScalerOf(context);
                        final room = bounds.maxWidth * 10 / scaler.scale(10);
                        final ticks = room >= 164
                            ? const [0.0, .5, .999]
                            : room >= 108
                                ? const [0.0, .999]
                                : const [.5];
                        return Row(
                          key: const Key('preview-compare-time-ruler'),
                          mainAxisAlignment: ticks.length == 1
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.spaceBetween,
                          children: [
                            for (final fraction in ticks)
                              Flexible(child: Text(
                                _date(
                                  pairs[(_first + _window * fraction)
                                          .floor()
                                          .clamp(0, pairs.length - 1)
                                          .toInt()]
                                      .main
                                      .openUtcMs,
                                ).substring(11, 16),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: colors.muted, fontSize: 10),
                              )),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                Row(
                  children: [
                    const SizedBox(width: 44),
                    Expanded(
                      child: Column(
                        children: [
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                _date(pairs[_selected!].main.openUtcMs),
                                key: const Key('preview-compare-utc'),
                                textDirection: TextDirection.ltr,
                                style: TextStyle(color: colors.ink, fontSize: 12),
                              ),
                            ),
                            Text(
                              '${_first.floor() + 1}–${(_first + _window).ceil()} / ${pairs.length}',
                              key: const Key('preview-compare-window'),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(color: colors.muted, fontSize: 10),
                            ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: PreviewAction(
                        key: const Key('preview-compare-viewport'),
                        label: l('اختر نطاق الشارتين', 'Choose shared chart window'),
                        icon: Icons.fit_screen,
                        onPressed: _chooseViewport,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PreviewAction(
                      key: const Key('preview-compare-previous'),
                      label: l('الشمعة السابقة', 'Previous candle'),
                      icon: Icons.arrow_back,
                      onPressed:
                          _selected! > 0 ? () => _inspectIndex(-1) : null,
                    ),
                    PreviewAction(
                      key: const Key('preview-compare-next'),
                      label: l('الشمعة التالية', 'Next candle'),
                      icon: Icons.chevron_right,
                      onPressed: _selected! + 1 < pairs.length
                          ? () => _inspectIndex(1)
                          : null,
                    ),
                    PreviewAction(
                      key: const Key('preview-compare-locate'),
                      label: l('انتقل إلى شمعة بتوقيت UTC', 'Go to candle by UTC'),
                      icon: Icons.calendar_today_outlined,
                      onPressed: _locate,
                    ),
                    PreviewAction(
                      key: const Key('preview-compare-zoom-out'),
                      label: l('تصغير', 'Zoom out'),
                      icon: Icons.horizontal_rule,
                      onPressed:
                          _window < pairs.length ? () => _zoom(.8) : null,
                    ),
                    PreviewAction(
                      key: const Key('preview-compare-zoom-in'),
                      label: l('تكبير', 'Zoom in'),
                      icon: Icons.add,
                      onPressed: _window > _minBars ? () => _zoom(1.25) : null,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CompareUtcLocator extends StatefulWidget {
  const _CompareUtcLocator({
    required this.pairs, required this.retired, required this.current,
  });

  final List<PreviewComparePair> pairs;
  final Future<void> retired;
  final bool Function() current;

  @override
  State<_CompareUtcLocator> createState() => _CompareUtcLocatorState();
}

class _CompareUtcLocatorState extends State<_CompareUtcLocator> {
  final _field = TextEditingController();
  bool _error = false, _retired = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.retired.then((_) {
      if (mounted) setState(() => _retired = true);
    }));
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _pick(int index) {
    if (!_retired && widget.current() && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, index);
    }
  }

  void _submit() {
    if (_retired || !widget.current()) return;
    final result = preview34CompareIndexAtUtc(widget.pairs, _field.text);
    if (result == null) {
      setState(() => _error = true);
      return;
    }
    _pick(result);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    if (_retired || !widget.current()) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(l('انتهى سياق المقارنة.', 'The comparison context ended.'),
          key: const Key('preview-compare-locator-retired')),
      );
    }
    final colors = PreviewPalette.of(context);
    final rangeStart = _compareDate(widget.pairs.first.main.openUtcMs);
    final rangeEnd = _compareDate(widget.pairs.last.main.openUtcMs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l('أدخل وقت افتتاح شمعة مثبتة في النافذة الحالية.',
                'Enter the opening time of a candle in this verified window.')),
              const SizedBox(height: 8),
              TextField(
                key: const Key('preview-compare-locator-input'),
                controller: _field,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                enableSuggestions: false,
                maxLength: 32,
                decoration: previewFieldDecoration(context,
                  label: l('وقت افتتاح الشمعة · UTC', 'Candle open · UTC')).copyWith(
                    hintText: 'YYYY-MM-DD HH:mm',
                    hintTextDirection: TextDirection.ltr,
                    counterText: '',
                  ),
                onChanged: (_) { if (_error) setState(() => _error = false); },
                onSubmitted: (_) => _submit(),
              ),
              if (_error)
                Semantics(
                  liveRegion: true,
                  child: Text(l('لا توجد شمعة مطابقة بهذا الوقت في النافذة.',
                    'No candle at that exact time in this window.'),
                    key: const Key('preview-compare-locator-error'),
                    style: TextStyle(color: colors.ink),
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: PreviewAction(
                  key: const Key('preview-compare-locator-apply'),
                  label: l('انتقل إلى الوقت المحدد', 'Go to exact time'),
                  icon: Icons.search,
                  showLabel: true,
                  labelLines: 2,
                  onPressed: _submit,
                ),
              ),
            ],
          ),
        ),
        PreviewRow(
          key: const Key('preview-compare-locator-earliest'),
          title: l('أقدم شمعة مثبتة', 'Earliest verified candle'),
          subtitle: rangeStart,
          onTap: () => _pick(0),
        ),
        PreviewRow(
          key: const Key('preview-compare-locator-latest'),
          title: l('أحدث شمعة مثبتة', 'Latest verified candle'),
          subtitle: rangeEnd,
          onTap: () => _pick(widget.pairs.length - 1),
        ),
      ],
    );
  }
}

class _CompareCandles extends CustomPainter {
  const _CompareCandles(
    this.pairs,
    this.peer,
    this.first,
    this.visible,
    this.low,
    this.high,
    this.selected,
    this.colors,
  );

  final List<PreviewComparePair> pairs;
  final bool peer;
  final double first, visible, low, high;
  final int selected;
  final PreviewPalette colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !high.isFinite || high <= low) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final p = Paint()..strokeWidth = 1;
    double x(int i) => (i - first + .5) * size.width / visible;
    double y(double price) => (high - price) * size.height / (high - low);
    p.color = colors.line;
    for (final level in [.05, .5, .95]) {
      final h = level * size.height;
      canvas.drawLine(Offset(0, h), Offset(size.width, h), p);
    }
    final half = math.max(.65, size.width / visible * .29);
    for (var i = first.floor();
        i < math.min(pairs.length, (first + visible).ceil());
        i++) {
      final candle = (peer ? pairs[i].peer : pairs[i].main).candle;
      final axis = x(i);
      p.color = candle.close >= candle.open
          ? const Color(0xff089981)
          : const Color(0xfff23645);
      canvas.drawLine(
        Offset(axis, y(candle.high)),
        Offset(axis, y(candle.low)),
        p,
      );
      final open = y(candle.open), close = y(candle.close);
      final top = math.min(open, close);
      canvas.drawRect(
        Rect.fromLTRB(
          axis - half,
          top,
          axis + half,
          math.max(top + 1, math.max(open, close)),
        ),
        p,
      );
    }
    final marker = x(selected);
    p.color = colors.accent;
    for (double yp = 0; yp < size.height; yp += 7) {
      canvas.drawLine(Offset(marker, yp), Offset(marker, yp + 4), p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CompareCandles oldDelegate) =>
      !identical(pairs, oldDelegate.pairs) ||
      peer != oldDelegate.peer ||
      first != oldDelegate.first ||
      visible != oldDelegate.visible ||
      low != oldDelegate.low ||
      high != oldDelegate.high ||
      selected != oldDelegate.selected ||
      colors != oldDelegate.colors;
}


class _CompareIndexPainter extends CustomPainter {
  const _CompareIndexPainter(this.points, this.first, this.visible,
      this.low, this.high, this.selected, this.colors, this.main, this.peer);

  final List<PreviewCompareIndexed> points;
  final double first, visible, low, high;
  final int selected;
  final PreviewPalette colors;
  final Color main, peer;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || high <= low || !high.isFinite) return;
    final start = first.floor();
    final end = math.min(points.length, (first + visible).ceil());
    double x(int i) => (i - first + .5) * size.width / visible;
    double y(double value) => (high - value) / (high - low) * size.height;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..color = colors.line;
    final anchor = y(100);
    for (var dx = 0.0; dx < size.width; dx += 8) {
      canvas.drawLine(Offset(dx, anchor), Offset(dx + 4, anchor), paint);
    }

    void series(Color color, bool primary) {
      final line = Path();
      for (var i = start; i < end; i++) {
        final point = y(primary ? points[i].main : points[i].peer);
        if (i == start) { line.moveTo(x(i), point); }
        else { line.lineTo(x(i), point); }
      }
      canvas.drawPath(line, Paint()..color = color
        ..style = PaintingStyle.stroke..strokeWidth = 2..strokeJoin = StrokeJoin.round);
    }
    series(main, true);
    series(peer, false);
    final marker = x(selected);
    paint.color = colors.muted;
    for (var dy = 0.0; dy < size.height; dy += 7) {
      canvas.drawLine(Offset(marker, dy), Offset(marker, dy + 4), paint);
    }
    for (final (value, color) in [(points[selected].main, main),
                                  (points[selected].peer, peer)]) {
      canvas.drawCircle(Offset(marker, y(value)), 3, Paint()..color = color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CompareIndexPainter old) =>
      !identical(points, old.points) || first != old.first ||
      visible != old.visible || low != old.low || high != old.high ||
      selected != old.selected || colors != old.colors ||
      main != old.main || peer != old.peer;
}
