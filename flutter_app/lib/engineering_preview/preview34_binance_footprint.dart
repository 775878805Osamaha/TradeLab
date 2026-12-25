import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/binance_trade_footprint.dart';
import '../data/binance_trade_range.dart';
import '../data/binance_witnessed_trade_intervals.dart';
import '../data/causal_market_event_tape.dart';
import 'preview34_ui.dart';

class Preview34BinanceFootprint extends StatefulWidget {
  const Preview34BinanceFootprint({
    super.key,
    required this.snapshot,
    this.inlineExit,
    this.openInlineBand,
  });
  final BinanceTradeRange snapshot;
  final VoidCallback? inlineExit;
  final ValueChanged<Widget Function(VoidCallback close)>? openInlineBand;

  @override
  State<Preview34BinanceFootprint> createState() => _FootprintState();
}

enum _FootprintCells { sides, total, delta }

class _FootprintState extends State<Preview34BinanceFootprint> {
  static const _levelHeight = 44.0;
  final _grid = GlobalKey();
  final _bands = TextEditingController(text: '20');
  final _rows = ScrollController();
  final _times = ScrollController();
  final _awayFromLatest = ValueNotifier(false);
  int _width = 20, _duration = 1000, _selected = -1;
  int? _anchorTrade;
  MarketEventAddress? _profileStart;
  int? _profileStartUtc;
  bool _profileGap = false;
  FootprintInterval? get _selection =>
      _selected < 0 ? null : _model.tape.events.elementAtOrNull(_selected);
  bool _invalid = false;
  _FootprintCells _cells = _FootprintCells.sides;
  bool _showImbalances = false, _showAuctions = false;
  int _imbalanceThreshold = 300;
  late BinanceTradeFootprint _model;

  @override
  void initState() {
    super.initState();
    _loadSnapshot();
    _times.addListener(_timeScrollChanged);
  }

  @override
  void didUpdateWidget(covariant Preview34BinanceFootprint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.snapshot, oldWidget.snapshot)) _loadSnapshot();
  }

  void _loadSnapshot() {
    _selected = -1;
    _anchorTrade = null;
    _model = BinanceTradeFootprint.fromSnapshot(widget.snapshot,
        intervalMs: 1000, ticksPerLevel: 1, revealedSourceCount: 0);
    _selectProjection(1000, _width);
    // Busy trade pages may span less than a second. Shorter intervals still
    // require both witnesses; do not treat the edge as a completed bucket.
    for (final shorter in [500, 250]) {
      if (_model.tape.events.isNotEmpty) break;
      _selectProjection(shorter, _width);
    }
  }

  @override
  void dispose() {
    _bands.dispose();
    _rows.dispose();
    _times.removeListener(_timeScrollChanged);
    _times.dispose();
    _awayFromLatest.dispose();
    super.dispose();
  }

  void _timeScrollChanged() {
    _awayFromLatest.value = _times.hasClients && _times.offset > .5;
  }

  void _returnToLatestInterval() {
    if (!_times.hasClients || _times.offset <= .5) return;
    // Reversed timeline: this moves only the viewport. The exact selected
    // bucket and its Price Ladder must not be replaced by the newest bucket.
    _times.jumpTo(0);
  }

  void _selectWitnessedInterval(int index, {bool center = false}) {
    final data = _model;
    final events = data.tape.events;
    if (index < 0 ||
        index >= events.length ||
        data.tape.addressAt(index,
                revealedSourceCount: data.tape.source.length) ==
            null) return;
    setState(() {
      _selected = index;
      _profileGap = false;
      _anchorTrade = events[index].lastTradeOrdinal;
    });
    if (_rows.hasClients) _rows.jumpTo(0);
    if (center && _times.hasClients) {
      final viewport = _times.position;
      final unit = _duration < 1000 ? 99.0 : 80.0;
      final offset =
          (events.length - index - .5) * unit - viewport.viewportDimension / 2;
      _times.jumpTo(offset.clamp(0.0, viewport.maxScrollExtent));
    }
  }

  bool _selectProjection(int interval, int ticks) {
    try {
      final data = BinanceTradeFootprint.fromSnapshot(widget.snapshot,
          intervalMs: interval, ticksPerLevel: ticks);
      _model = data;
      _profileStart = null;
      _profileStartUtc = null;
      _profileGap = false;
      final anchor = _anchorTrade;
      final events = data.tape.events;
      final index = anchor == null
          ? events.length - 1
          : data.eventContainingTrade(anchor) ?? -1;
      _selected = index;
      if (anchor == null && index >= 0) {
        _anchorTrade = events[index].lastTradeOrdinal;
      }
      _duration = interval;
      _width = ticks;
      _invalid = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !identical(_model, data) ||
            _selected != index ||
            !_times.hasClients) {
          return;
        }
        final viewport = _times.position;
        final unit = interval < 1000 ? 99.0 : 80.0;
        final offset = index < 0
            ? 0.0
            : (events.length - index - .5) * unit -
                viewport.viewportDimension / 2;
        _times.jumpTo(offset.clamp(0.0, viewport.maxScrollExtent));
      });
      if (_rows.hasClients) _rows.jumpTo(0);
      return true;
    } on RangeError {
      _invalid = true;
      return false;
    }
  }

  int? _input() =>
      int.tryParse(String.fromCharCodes(_bands.text.trim().runes.map((rune) {
        if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 48;
        if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 48;
        return rune;
      })));

  String _time(int ms) {
    final full =
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    return full.substring(11, _duration < 1000 ? 23 : 19);
  }

  String _v(BigInt amount) => BinanceTradeFootprint.quantityLabel(amount);

  void _focusPointOfControl(FootprintInterval interval) {
    if (!_rows.hasClients || !identical(_selection, interval)) {
      return;
    }
    final poc = interval.pointOfControl;
    if (poc == null) return;
    final index = interval.levels.indexOf(poc);
    if (index < 0) return;
    final scroll = _rows.position;
    _rows.jumpTo(((_levelHeight * (index + .5)) - scroll.viewportDimension / 2)
        .clamp(0.0, scroll.maxScrollExtent));
    // Move the outer panel to its grid, not the lazy row's render object
    // (which needn't exist before the inner scroll jumps).
    final grid = _grid.currentContext;
    if (grid != null) Scrollable.ensureVisible(grid, alignment: .15);
  }

  void _openBand(
      FootprintInterval interval, FootprintLevel? band, String? label) {
    if (!identical(_selection, interval)) return;
    final tape = _model.tape;
    final address =
        tape.addressAt(_selected, revealedSourceCount: tape.source.length);
    if (address == null || !identical(tape.events[_selected], interval)) return;
    try {
      final prints = band == null
          ? _model.intervalTrades(address, revealedSourceCount: tape.source.length)
          : _model.bandTrades(address, band, revealedSourceCount: tape.source.length);
      final symbol = widget.snapshot.symbol;
      final base = widget.snapshot.assets?.base;
      final quote = widget.snapshot.assets?.quote;
      if (widget.openInlineBand case final open?) {
        open((close) => _FootprintBandRoute(
              symbol: symbol,
              band: label,
              start: interval.startUtcMs,
              end: interval.endUtcMs,
              trades: prints,
              baseAsset: base,
              quoteAsset: quote,
              inlineExit: close,
            ));
      } else {
        Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => _FootprintBandRoute(
            symbol: symbol,
            band: label,
            start: interval.startUtcMs,
            end: interval.endUtcMs,
            trades: prints,
            baseAsset: base,
            quoteAsset: quote,
          ),
        ));
      }
    } on FormatException {
      // No source view can be opened for an unverified cell.
    }
  }

  void _openVolumeProfile(MarketEventAddress end) {
    final start = _profileStart;
    if (start == null) return;
    final profile = _model.volumeProfile(start, end,
        revealedSourceCount: _model.tape.source.length);
    if (profile == null) {
      setState(() => _profileGap = true);
      return;
    }
    final snapshot = widget.snapshot;
    String quantity(BigInt value) => BinanceTradeFootprint.quantityLabel(value);
    final bandWidth = snapshot.tickUnits * _model.ticksPerLevel;
    var area = footprintValueArea(profile, bandWidth: bandWidth);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final palette = PreviewPalette.of(context);
        String l(String ar, String en) => previewLabel(context, ar, en);
        final net = profile.buy - profile.sell;
        final maximum =
            profile.pointOfControl.buy + profile.pointOfControl.sell;
        double width(BigInt units) =>
            (units * BigInt.from(10000) ~/ maximum).toDouble() / 10000;
        final start =
            DateTime.fromMillisecondsSinceEpoch(profile.startUtcMs, isUtc: true)
                .toIso8601String();
        final end =
            DateTime.fromMillisecondsSinceEpoch(profile.endUtcMs, isUtc: true)
                .toIso8601String();
        return StatefulBuilder(builder: (context, update) {
          final bps = (area.included * BigInt.from(10000) ~/ area.total).toInt();
          final share = '${bps ~/ 100}.${(bps % 100).toString().padLeft(2, '0')}%';
          return FractionallySizedBox(
            heightFactor: .86,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ListView.builder(
                  key: const Key('footprint-profile-scroll'),
                  itemCount: profile.levels.length + 1,
                  itemBuilder: (context, item) {
                    if (item == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                              l('بروفايل الحجم لنطاق ثابت',
                                  'Fixed-range Volume Profile'),
                              key: const Key('footprint-profile-title'),
                              style: TextStyle(
                                  color: palette.ink,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700)),
                          Text(
                              'BINANCE:${snapshot.symbol} · ${profile.trades} '
                              '${l('صفقة', 'prints')}',
                              textDirection: TextDirection.ltr),
                          Text('$start\n$end',
                              textDirection: TextDirection.ltr,
                              style: TextStyle(color: palette.muted, fontSize: 12)),
                          Text(
                              l('شراء ${quantity(profile.buy)} · بيع ${quantity(profile.sell)}',
                                  'Buy ${quantity(profile.buy)} · Sell ${quantity(profile.sell)}'),
                              key: const Key('footprint-profile-totals')),
                          Text(
                            l('صافي حجم النطاق  \u2066${quantity(net)}\u2069',
                                'Range volume delta  ${quantity(net)}'),
                            key: const Key('footprint-profile-delta'),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${l('نقطة التحكم', 'POC')}: ${snapshot.formatPrice(profile.pointOfControl.priceFloor)}'
                            ' · ${quantity(maximum)}',
                            key: const Key('footprint-profile-poc-summary'),
                            style: TextStyle(color: palette.accent, fontWeight: FontWeight.w600),
                          ),
                          Text(
                              l('الكميات الفعلية للأصل · لا تقدير من الشموع',
                                  'Actual base-asset volume · no candle estimates'),
                              style: TextStyle(color: palette.muted, fontSize: 12)),
                          Row(children: [
                            Expanded(child: Text(l('منطقة القيمة المستهدفة', 'Value area target'))),
                            DropdownButton<int>(
                              key: const Key('footprint-area-target'),
                              value: area.percent,
                              items: [
                                for (final pct in [50, 68, 70, 80, 90, 100])
                                  DropdownMenuItem<int>(value: pct,
                                      child: Text('$pct%', textDirection: TextDirection.ltr)),
                              ],
                              onChanged: (pct) {
                                if (pct != null) {
                                  update(() => area = footprintValueArea(profile,
                                      bandWidth: bandWidth, percent: pct));
                                }
                              },
                            ),
                          ]),
                          Text('VAH  ${snapshot.formatPrice(area.high)}    VAL  ${snapshot.formatPrice(area.low)}',
                              key: const Key('footprint-area-edges'),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(color: palette.accent, fontWeight: FontWeight.w600)),
                          Text(l('حصة الحجم الفعلية · $share', 'Actual volume share · $share'),
                              key: const Key('footprint-area-share')),
                          Text(l('تُحتسب نقطة التحكم دائمًا، ويتوقف التوسّع قبل تجاوز النسبة.',
                              'The POC is always included. Expansion stops before exceeding the target.'),
                              style: TextStyle(color: palette.muted, fontSize: 12)),
                          const Divider(),
                        ],
                      );
                    }
                    final index = item - 1;
                    final level = profile.levels[index];
                    final low = snapshot.formatPrice(level.priceFloor);
                    final high = snapshot.formatPrice(level.priceCeiling);
                    final poc = level == profile.pointOfControl;
                    final mark = level.priceCeiling == area.high &&
                            level.priceFloor == area.low ? ' · VAH / VAL'
                        : level.priceCeiling == area.high ? ' · VAH'
                        : level.priceFloor == area.low ? ' · VAL'
                        : level.priceFloor > area.low && level.priceCeiling < area.high
                            ? ' · VA' : '';
                    return Padding(
                      key: Key(
                          'footprint-profile-level-${level.priceFloor}'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                              '${low == high ? low : '$low–$high'}'
                              '${poc ? ' · POC' : ''}$mark',
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                  color: palette.ink,
                                  fontWeight:
                                      poc ? FontWeight.w700 : null)),
                          LayoutBuilder(builder: (context, constraints) {
                            return Row(
                              textDirection: TextDirection.ltr,
                              children: [
                                SizedBox(
                                    width: constraints.maxWidth *
                                        width(level.sell),
                                    height: 7,
                                    child: const ColoredBox(
                                        color: Color(0xfff23645))),
                                SizedBox(
                                    width: constraints.maxWidth *
                                        width(level.buy),
                                    height: 7,
                                    child: const ColoredBox(
                                        color: Color(0xff089981))),
                              ],
                            );
                          }),
                          Text(
                              l('شراء ${quantity(level.buy)} · بيع ${quantity(level.sell)}',
                                  'Buy ${quantity(level.buy)} · Sell ${quantity(level.sell)}'),
                              style: TextStyle(
                                  color: palette.muted, fontSize: 12)),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final snapshot = widget.snapshot;
    final events = _model.tape.events;
    final selected = _selection;
    final tape = _model.tape;
    final revealed = tape.source.length;
    final selectedAddress =
        tape.addressAt(_selected, revealedSourceCount: revealed);
    final cumulative = selectedAddress == null
        ? null
        : _model.cumulativeDelta(selectedAddress,
            revealedSourceCount: revealed);
    final levels = selected?.levels ?? const <FootprintLevel>[];
    final control = selected?.pointOfControl;
    final imbalances = _showImbalances && selected != null
        ? footprintDiagonalImbalances(selected,
            tickUnits: widget.snapshot.tickUnits,
            thresholdPercent: _imbalanceThreshold)
        : const <int, FootprintImbalance>{};
    final peak = levels.fold(BigInt.zero, (p, level) {
      final magnitude = switch (_cells) {
        _FootprintCells.sides =>
          level.buy > level.sell ? level.buy : level.sell,
        _FootprintCells.total => level.buy + level.sell,
        _FootprintCells.delta => (level.buy - level.sell).abs(),
      };
      return p > magnitude ? p : magnitude;
    });
    String bandLabel(FootprintLevel level) {
      final low = snapshot.formatPrice(level.priceFloor);
      final high = snapshot.formatPrice(level.priceCeiling);
      return low == high ? low : '$low–$high';
    }

    const sell = Color(0xfff23645), buy = Color(0xff089981);

    return Scaffold(
        body: SafeArea(child: LayoutBuilder(builder: (context, box) {
      final boardHeight = math.max(179.0, box.maxHeight - 466);
      return Column(children: [
        Row(children: [
          SizedBox(
              width: 52,
              child: PreviewAction(
                key: const Key('preview34-binance-footprint-exit'),
                label: l('عودة للشارت', 'Back to chart'),
                icon: Icons.arrow_back,
                onPressed: widget.inlineExit ?? () => Navigator.pop(context),
              )),
          Expanded(
              child: Text(l('بصمة الحجم', 'Volume Footprint'),
                  key: const Key('preview34-binance-footprint-mode'),
                  style: TextStyle(
                      color: palette.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700))),
        ]),
        Expanded(
            child: SingleChildScrollView(
                child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('BINANCE:${snapshot.symbol}',
                textDirection: TextDirection.ltr,
                style:
                    TextStyle(color: palette.ink, fontWeight: FontWeight.w700)),
            Text(
                l('كميات الأصل الفعلية · جهة المبادر · الفترات المثبتة فقط.',
                    'Actual base-asset quantity · aggressor side · witnessed intervals only.'),
                style: TextStyle(color: palette.muted, fontSize: 12)),
            if (snapshot.assets case final assets?)
              Text(
                  l('الكميات بوحدة ${assets.base}، والأسعار بوحدة ${assets.quote}.',
                      'Quantities in ${assets.base}; prices in ${assets.quote}.'),
                  key: const Key('preview34-binance-footprint-units'),
                  style: TextStyle(color: palette.muted, fontSize: 12)),
            Wrap(children: [
              for (final duration in BinanceTradeFootprint.supportedIntervals)
                IntrinsicWidth(
                    child: PreviewAction(
                  key: Key('preview34-binance-footprint-duration-$duration'),
                  label: duration < 1000
                      ? l('$duration ملث', '${duration}ms')
                      : l('${duration ~/ 1000} ث', '${duration ~/ 1000}s'),
                  showLabel: true,
                  horizontalPadding: 3,
                  selected: _duration == duration,
                  onPressed: () =>
                      setState(() => _selectProjection(duration, _width)),
                )),
            ]),
            Row(children: [
              Expanded(
                  child: TextField(
                key: const Key('preview34-binance-footprint-band'),
                controller: _bands,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    isDense: true,
                    labelText:
                        l('حركات السعر لكل صف', 'Exchange ticks per row')),
              )),
              PreviewAction(
                  key: const Key('preview34-binance-footprint-apply'),
                  label: l('تطبيق', 'Apply'),
                  showLabel: true,
                  onPressed: () {
                    final value = _input();
                    setState(() {
                      if (value == null) {
                        _invalid = true;
                      } else {
                        _selectProjection(_duration, value);
                      }
                    });
                    FocusScope.of(context).unfocus();
                  }),
            ]),
            if (_invalid)
              Text(
                  l('التحجيم خارج النطاق المدعوم.',
                      'Price grouping is outside supported bounds.'),
                  key: const Key('preview34-binance-footprint-invalid'),
                  style: TextStyle(color: palette.muted)),
            const SizedBox(height: 6),
            Text(
                l('${events.length} فترة مثبتة · ${snapshot.trades.length} صفقة في اللقطة',
                    '${events.length} witnessed intervals · ${snapshot.trades.length} snapshot trades'),
                key: const Key('preview34-binance-footprint-coverage'),
                style: TextStyle(color: palette.muted, fontSize: 12)),
            if (selectedAddress != null) ...[
              Wrap(spacing: 8, children: [
                PreviewAction(
                  key: const Key('footprint-profile-start'),
                  label: l('تثبيت بداية النطاق', 'Mark range start'),
                  icon: Icons.flag_outlined,
                  showLabel: true,
                  onPressed: () => setState(() {
                    _profileStart = selectedAddress;
                    _profileStartUtc = selected!.startUtcMs;
                    _profileGap = false;
                  }),
                ),
                if (_profileStart != null)
                  PreviewAction(
                    key: const Key('footprint-profile-open'),
                    label: l('عرض بروفايل الحجم', 'Open Volume Profile'),
                    icon: Icons.bar_chart,
                    showLabel: true,
                    onPressed: () => _openVolumeProfile(selectedAddress),
                  ),
              ]),
              if (_profileStartUtc case final utc?)
                Text(
                    l('بداية النطاق: ${_time(utc)} · اختر الطرف الآخر',
                        'Marked: ${_time(utc)} · select the other endpoint'),
                    style: TextStyle(color: palette.muted, fontSize: 12)),
              if (_profileGap)
                Text(
                    l('النطاق غير متصل؛ لم تُحتسب فترات مفقودة.',
                        'The range is not contiguous; missing intervals are not estimated.'),
                    key: const Key('footprint-profile-gap')),
            ],
            if (events.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                      l('لا توجد فترة كاملة داخل نافذة الصفقات. جرّب مدة أقصر.',
                          'No complete interval in this trade window. Try a shorter interval.'),
                      key: const Key('preview34-binance-footprint-empty'))),
            if (events.isNotEmpty) ...[
              const SizedBox(height: 4),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(children: [
                  Expanded(
                      child: SizedBox(
                          height: 46,
                          child: ListView.builder(
                            key: const Key(
                                'preview34-binance-footprint-timeline'),
                            controller: _times,
                            scrollDirection: Axis.horizontal,
                            reverse: true,
                            itemCount: events.length,
                            itemBuilder: (context, reverseIndex) {
                              final i = events.length - 1 - reverseIndex;
                              final event = events[i];
                              return SizedBox(
                                  width: _duration < 1000 ? 99 : 80,
                                  child: PreviewAction(
                                    key: Key(
                                        'preview34-binance-footprint-interval-$i'),
                                    label: '${_time(event.startUtcMs)} UTC',
                                    visibleLabel: _time(event.startUtcMs),
                                    showLabel: true,
                                    selected: i == _selected,
                                    onPressed: () =>
                                        _selectWitnessedInterval(i),
                                  ));
                            },
                          ))),
                  ValueListenableBuilder(
                    valueListenable: _awayFromLatest,
                    builder: (context, away, _) => PreviewAction(
                      key: const Key('preview34-binance-footprint-latest'),
                      label: l(
                          'العودة لأحدث فترة مثبتة دون تغيير الفترة المحددة',
                          'Return to latest witnessed interval without changing selection'),
                      icon: Icons.last_page,
                      onPressed: away ? _returnToLatestInterval : null,
                    ),
                  ),
                ]),
              ),
            ],
            if (selected == null && _anchorTrade != null)
              Text(
                l('الصفقة المحددة خارج الفترات المثبتة لهذه المدة.',
                    'The selected trade is outside witnessed intervals at this duration.'),
                key:
                    const Key('preview34-binance-footprint-anchor-unavailable'),
              ),
            if (selected != null) ...[
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                PreviewAction(
                  key: const Key('preview34-binance-footprint-previous'),
                  label: l(
                      'الفترة المثبتة السابقة', 'Previous witnessed interval'),
                  icon: Icons.skip_previous,
                  onPressed: _selected > 0
                      ? () =>
                          _selectWitnessedInterval(_selected - 1, center: true)
                      : null,
                ),
                PreviewAction(
                  key: const Key('preview34-binance-footprint-next'),
                  label: l('الفترة المثبتة التالية', 'Next witnessed interval'),
                  icon: Icons.skip_next,
                  onPressed: _selected + 1 < events.length
                      ? () =>
                          _selectWitnessedInterval(_selected + 1, center: true)
                      : null,
                ),
              ]),
              Row(children: [
                for (final (mode, ar, en) in const [
                  (_FootprintCells.sides, 'شراء / بيع', 'Buy / Sell'),
                  (_FootprintCells.total, 'الإجمالي', 'Total'),
                  (_FootprintCells.delta, 'الصافي', 'Delta'),
                ])
                  Expanded(
                    child: PreviewAction(
                      key:
                          Key('preview34-binance-footprint-cells-${mode.name}'),
                      label: l(ar, en),
                      showLabel: true,
                      horizontalPadding: 3,
                      labelLines: 2,
                      labelAlignment: TextAlign.center,
                      tabIndicator: true,
                      selected: mode == _cells,
                      onPressed: () => setState(() => _cells = mode),
                    ),
                  ),
              ]),
              if (_cells == _FootprintCells.sides)
                Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(children: [
                      Expanded(
                          child: Text(l('بيع مبادر', 'Aggressor sell'),
                              style: const TextStyle(color: sell))),
                      Expanded(
                          child: Text(l('مستوى السعر', 'Price band'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: palette.muted))),
                      Expanded(
                          child: Text(l('شراء مبادر', 'Aggressor buy'),
                              textAlign: TextAlign.right,
                              style: const TextStyle(color: buy))),
                    ]))
              else
                Row(children: [
                  Expanded(child: Text(l('مستوى السعر', 'Price band'))),
                  Expanded(
                      child: Text(_cells == _FootprintCells.total
                          ? l('إجمالي حجم الأصل', 'Total base volume')
                          : l('الصافي: شراء − بيع', 'Delta: buy - sell'))),
                ]),
              if (control != null)
                Row(children: [
                  Expanded(
                    child: Text(
                        l('أعلى حجم (POC): ${bandLabel(control)} · ${_v(control.buy + control.sell)}',
                            'POC: ${bandLabel(control)} · ${_v(control.buy + control.sell)}'),
                        key: const Key('preview34-binance-footprint-poc'),
                        style: TextStyle(color: palette.accent, fontSize: 11)),
                  ),
                  PreviewAction(
                    key: const Key('preview34-binance-footprint-focus-poc'),
                    label: l(
                        'انتقل إلى صف أعلى حجم', 'Go to Point of Control row'),
                    icon: Icons.my_location,
                    onPressed: () => _focusPointOfControl(selected),
                  ),
                ]),
              Row(children: [
                Expanded(
                  child: PreviewAction(
                    key: const Key(
                        'preview34-binance-footprint-toggle-imbalance'),
                    label: l('اختلال الحجم بين الصفوف', 'Diagonal imbalance'),
                    visibleLabel: l('الاختلال', 'Imbalance'),
                    showLabel: true,
                    selected: _showImbalances,
                    onPressed: () =>
                        setState(() => _showImbalances = !_showImbalances),
                  ),
                ),
                Expanded(
                  child: PreviewAction(
                    key: const Key(
                        'preview34-binance-footprint-toggle-auctions'),
                    label: l('المزاد عند قمّة وقاع الفترة',
                        'High/low auction status'),
                    visibleLabel: l('المزاد', 'Auction'),
                    showLabel: true,
                    selected: _showAuctions,
                    onPressed: () =>
                        setState(() => _showAuctions = !_showAuctions),
                  ),
                ),
              ]),
              if (_showAuctions)
                if (selected.auctionEdges case final edges?) ...[
                  for (final (side, price, quantity) in [
                    ('high', edges.high, edges.sellAtHigh),
                    ('low', edges.low, edges.buyAtLow),
                  ])
                    Text(
                      (side == 'high'
                              ? l('بيع مبادر عند القمّة',
                                  'Aggressor sell at high')
                              : l('شراء مبادر عند القاع',
                                  'Aggressor buy at low')) +
                          ' ${snapshot.formatPrice(price)}: ${_v(quantity)} · ' +
                          (quantity > BigInt.zero
                              ? l('مزاد غير مكتمل', 'Unfinished auction')
                              : l('مزاد مكتمل', 'Completed auction')),
                      key: Key('preview34-binance-footprint-auction-$side'),
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                  Text(
                      l('من صفقات الفترة المغلقة فقط؛ لا إسقاط على الفترات التالية.',
                          'Exact extreme trades in this closed interval only. No forward projection.'),
                      style: TextStyle(color: palette.muted, fontSize: 11)),
                ] else
                  Text(
                      l('لا تصنيف للمزاد عند وجود سعر تداول واحد فقط.',
                          'Auction status needs distinct high and low prices.'),
                      key:
                          const Key('preview34-binance-footprint-auction-flat'),
                      style: TextStyle(color: palette.muted, fontSize: 12)),
              if (_showImbalances)
                Row(children: [
                  for (final percent in [200, 300, 500])
                    Expanded(
                      child: PreviewAction(
                        key: Key('preview34-binance-footprint-ratio-$percent'),
                        label: '$percent%',
                        showLabel: true,
                        selected: _imbalanceThreshold == percent,
                        onPressed: () =>
                            setState(() => _imbalanceThreshold = percent),
                      ),
                    ),
                ]),
              Text(
                  l('اضغط نطاقًا لعرض صفقاته الفعلية.',
                      'Tap a price band to inspect its contributing trades.'),
                  style: TextStyle(color: palette.muted, fontSize: 11)),
              const SizedBox(height: 5),
              DecoratedBox(
                key: _grid,
                decoration: BoxDecoration(
                    border: Border(
                        top: BorderSide(color: palette.line),
                        bottom: BorderSide(color: palette.line))),
                child: SizedBox(
                    height: boardHeight,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: ListView.builder(
                        key: const Key('preview34-binance-footprint-levels'),
                        controller: _rows,
                        itemCount: levels.length,
                        itemExtent: _levelHeight,
                        itemBuilder: (context, i) {
                          final level = levels[i];
                          final isPoc = control?.priceFloor == level.priceFloor;
                          final band = bandLabel(level);
                          final delta = level.buy - level.sell;
                          final value = _cells == _FootprintCells.total
                              ? level.buy + level.sell
                              : delta;
                          final bandText = Text(
                            band,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 10,
                                color: isPoc ? palette.accent : palette.ink,
                                fontWeight: isPoc ? FontWeight.w700 : null),
                          );
                          final imbalance = imbalances[level.priceFloor];
                          return InkWell(
                              key: Key(
                                  'preview34-binance-footprint-band-${level.priceFloor}'),
                              onTap: () => _openBand(selected, level, band),
                              child: DecoratedBox(
                                key: isPoc
                                    ? const Key(
                                        'preview34-binance-footprint-poc-row')
                                    : null,
                                decoration: BoxDecoration(
                                    color: isPoc
                                        ? palette.accent.withValues(alpha: .09)
                                        : i.isEven
                                            ? palette.layer
                                            : null,
                                    border: Border(
                                        bottom: BorderSide(
                                            color: isPoc
                                                ? palette.accent
                                                : palette.line))),
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                            horizontal:
                                                _showImbalances ? 4 : 0),
                                        child: _cells == _FootprintCells.sides
                                            ? Row(children: [
                                                Expanded(
                                                    child: _cell(
                                                        level.sell,
                                                        peak,
                                                        sell,
                                                        true,
                                                        palette.ink)),
                                                Expanded(child: bandText),
                                                Expanded(
                                                    child: _cell(
                                                        level.buy,
                                                        peak,
                                                        buy,
                                                        false,
                                                        palette.ink)),
                                              ])
                                            : Row(children: [
                                                Expanded(child: bandText),
                                                Expanded(
                                                    child: _cell(
                                                        value,
                                                        peak,
                                                        _cells ==
                                                                _FootprintCells
                                                                    .total
                                                            ? palette.accent
                                                            : value.isNegative
                                                                ? sell
                                                                : buy,
                                                        true,
                                                        palette.ink,
                                                        key: Key(
                                                            'preview34-binance-footprint-value-${level.priceFloor}'))),
                                              ]),
                                      ),
                                    ),
                                    if (imbalance?.sell ?? false)
                                      Positioned(
                                        left: 0,
                                        top: 0,
                                        bottom: 0,
                                        child: Semantics(
                                          label:
                                              l('اختلال بيع', 'Sell imbalance'),
                                          child: SizedBox(
                                            key: Key(
                                                'footprint-sell-imbalance-${level.priceFloor}'),
                                            width: 3,
                                            child:
                                                const ColoredBox(color: sell),
                                          ),
                                        ),
                                      ),
                                    if (imbalance?.buy ?? false)
                                      Positioned(
                                        right: 0,
                                        top: 0,
                                        bottom: 0,
                                        child: Semantics(
                                          label:
                                              l('اختلال شراء', 'Buy imbalance'),
                                          child: SizedBox(
                                            key: Key(
                                                'footprint-buy-imbalance-${level.priceFloor}'),
                                            width: 3,
                                            child: const ColoredBox(color: buy),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ));
                        },
                      ),
                    )),
              ),
              const SizedBox(height: 6),
              Text(
                  l('بيع ${_v(selected.sell)} · شراء ${_v(selected.buy)} · فرق ${_v(selected.delta)}',
                      'Sell ${_v(selected.sell)} · Buy ${_v(selected.buy)} · Δ ${_v(selected.delta)}'),
                  key: const Key('preview34-binance-footprint-total')),
              if (cumulative != null)
                Text(
                    l('الفرق التراكمي للفترات المتصلة: \u2066${_v(cumulative.delta)}\u2069 · الفترات: ${cumulative.intervals} · من \u2066#${snapshot.trades[cumulative.firstTradeOrdinal].id}\u2069',
                        'Contiguous cumulative Δ: ${_v(cumulative.delta)} · intervals: ${cumulative.intervals} · from #${snapshot.trades[cumulative.firstTradeOrdinal].id}'),
                    key: const Key('preview34-binance-footprint-cumulative'),
                    style: TextStyle(color: palette.ink, fontSize: 12)),
              if (cumulative?.resetAfterGap == true)
                Text(
                    l('بداية جديدة بعد فجوة في الفترات المرصودة.',
                        'Restarted after a gap in witnessed intervals.'),
                    key: const Key(
                        'preview34-binance-footprint-cumulative-reset'),
                    style: TextStyle(color: palette.muted, fontSize: 11)),
              Text(
                  l('صفقات #${snapshot.trades[selected.firstTradeOrdinal].id}–${snapshot.trades[selected.lastTradeOrdinal].id} · شاهد الإغلاق #${snapshot.trades[selected.boundaryWitnessOrdinal].id}',
                      'Trades #${snapshot.trades[selected.firstTradeOrdinal].id}–${snapshot.trades[selected.lastTradeOrdinal].id} · right witness #${snapshot.trades[selected.boundaryWitnessOrdinal].id}'),
                  key: const Key('preview34-binance-footprint-witness'),
                  style: TextStyle(color: palette.muted, fontSize: 11)),
              if (selectedAddress != null)
                PreviewAction(
                  key: const Key('footprint-interval-prints'),
                  icon: Icons.receipt_long_outlined,
                  label: l('شريط صفقات الفترة', 'Interval trade tape'),
                  size: 48,
                  showLabel: true,
                  onPressed: () => _openBand(selected, null, null),
                ),
            ],
            const SizedBox(height: 6),
            Text(
                l('تُستبعد الفترتان الطرفيتان والفترات بلا صفقات. العرض للقراءة فقط.',
                    'Edge buckets and intervals with no trades are omitted. Read-only.'),
                style: TextStyle(color: palette.muted, fontSize: 12)),
          ]),
        ))),
      ]);
    })));
  }

  Widget _cell(BigInt quantity, BigInt peak, Color color, bool left, Color ink,
      {Key? key}) {
    final share = peak == BigInt.zero
        ? 0.0
        : ((quantity.abs() * BigInt.from(1000)) ~/ peak).toInt() / 1000;
    return Stack(
        key: key,
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        children: [
          FractionallySizedBox(
              widthFactor: share,
              child: ColoredBox(
                  color: color.withValues(alpha: .19),
                  child: const SizedBox(height: 33))),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Text(_v(quantity),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: ink, fontSize: 12))),
        ]);
  }
}

class _FootprintBandRoute extends StatefulWidget {
  const _FootprintBandRoute(
      {required this.symbol,
      required this.band,
      required this.start,
      required this.end,
      required this.trades,
      this.baseAsset,
      this.quoteAsset,
      this.inlineExit});

  final String symbol;
  final String? band;
  final int start, end;
  final List<BinanceRangeTrade> trades;
  final VoidCallback? inlineExit;
  final String? baseAsset, quoteAsset;

  @override
  State<_FootprintBandRoute> createState() => _FootprintBandRouteState();
}

class _FootprintBandRouteState extends State<_FootprintBandRoute> {
  final _list = ScrollController();
  FootprintPrintSide _side = FootprintPrintSide.all;

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _FootprintBandRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.trades, widget.trades)) {
      _side = FootprintPrintSide.all;
      if (_list.hasClients) _list.jumpTo(0);
    }
  }

  void _pick(FootprintPrintSide side) {
    if (_side == side) return;
    setState(() => _side = side);
    if (_list.hasClients) _list.jumpTo(0);
  }

  static String _utc(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final filtered = footprintPrintsBySide(widget.trades, _side);
    final trades = filtered.trades;
    final asset = widget.baseAsset;
    final volume = BinanceTradeFootprint.quantityLabel(filtered.base);
    final baseLabel = asset == null ? volume : '$volume $asset';
    return Scaffold(
      key: const Key('preview34-footprint-band-route'),
      backgroundColor: palette.surface,
      body: SafeArea(
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewChromeBar(
              title: widget.band == null
                  ? l('شريط صفقات الفترة', 'Interval trade tape')
                  : l('صفقات نطاق السعر', 'Price-band trades'),
              actions: [
                PreviewAction(
                  key: const Key('preview34-footprint-band-back'),
                  label: l('عودة لبصمة الحجم', 'Back to footprint'),
                  icon: Icons.arrow_back,
                  onPressed:
                      widget.inlineExit ?? () => Navigator.of(context).pop(),
                ),
              ]),
          Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.band == null
                      ? 'BINANCE:${widget.symbol} · UTC'
                      : 'BINANCE:${widget.symbol} · ${widget.band}',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                          color: palette.ink, fontWeight: FontWeight.w700)),
                  Text('${_utc(widget.start)}\n${_utc(widget.end)}',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: palette.muted, fontSize: 11)),
                  Text(
                      l('${trades.length} صفقة فعلية في الفترة المغلقة. عرض فقط.',
                          '${trades.length} actual trades in the closed interval. Read-only.'),
                      key: const Key('preview34-footprint-band-count')),
                  Row(children: [
                    for (final (side, ar, en) in const [
                      (FootprintPrintSide.all, 'الكل', 'All'),
                      (FootprintPrintSide.buy, 'شراء', 'Buy'),
                      (FootprintPrintSide.sell, 'بيع', 'Sell'),
                    ])
                      Expanded(
                        child: PreviewAction(
                          key:
                              Key('preview34-footprint-band-side-${side.name}'),
                          label: l(ar, en),
                          showLabel: true,
                          tabIndicator: true,
                          selected: _side == side,
                          onPressed: () => _pick(side),
                        ),
                      ),
                  ]),
                  Text(l('حجم الأصل: $baseLabel', 'Base volume: $baseLabel'),
                      key: const Key('preview34-footprint-band-side-volume')),
                  if (trades.isNotEmpty && widget.quoteAsset != null)
                    Text(
                      l('قيمة التداول الفعلية:', 'Observed traded notional:') +
                          ' ${BinanceSpotQuoteNotional.label(filtered.quote)} ${widget.quoteAsset}',
                      key: const Key('preview34-footprint-band-side-notional'),
                    ),
                ],
              )),
          Expanded(
              child: trades.isEmpty
                  ? Center(
                      child: Text(
                          l('لا توجد صفقات لهذه الجهة في النطاق المثبت.',
                              'No trades on this side in the witnessed band.'),
                          key:
                              const Key('preview34-footprint-band-side-empty')))
                  : ListView.builder(
                      controller: _list,
                      key: const Key('preview34-footprint-band-prints'),
                      itemCount: trades.length,
                      itemBuilder: (context, i) {
                        final trade = trades[i];
                        return DecoratedBox(
                          key:
                              Key('preview34-footprint-band-trade-${trade.id}'),
                          decoration: BoxDecoration(
                              border: Border(
                                  bottom: BorderSide(color: palette.line))),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text('#${trade.id} · ${trade.price}',
                                      textDirection: TextDirection.ltr,
                                      style: TextStyle(
                                          color: palette.ink,
                                          fontWeight: FontWeight.w700)),
                                  Text(
                                      l('كمية الأصل: ${trade.quantity}',
                                          'Base quantity: ${trade.quantity}'),
                                      style: TextStyle(color: palette.ink)),
                                  Text(_utc(trade.utcMs),
                                      textDirection: TextDirection.ltr,
                                      style: TextStyle(
                                          color: palette.muted, fontSize: 11)),
                                  Text(
                                      trade.buyerMaker
                                          ? l('بيع مبادر', 'Aggressor sell')
                                          : l('شراء مبادر', 'Aggressor buy'),
                                      style: TextStyle(
                                          color: palette.muted, fontSize: 12)),
                                ]),
                          ),
                        );
                      },
                    )),
        ],
      )),
    );
  }
}
