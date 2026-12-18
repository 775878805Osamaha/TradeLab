import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/binance_trade_range.dart';
import '../data/binance_witnessed_trade_intervals.dart';
import '../data/causal_market_event_tape.dart';
import '../data/fixed_tick_renko.dart' show RenkoCapacityException;
import 'preview34_ui.dart';
import 'preview34_event_axis_pinch.dart';
import 'preview34_event_witness_navigation.dart';

enum Preview34BinanceTradeKind { range, renko, footprint, volumeCandles }

/// An explicitly selected market print and its preferred synthetic display
/// level. Never carries old source ordinals or authorizes a market read.
typedef Preview34TradeChartPin = ({
  int id,
  int utcMs,
  int priceUnits,
  int? displayClose
});

/// Mounted workspace preferences only. Tick sizes are timeframe-independent.
/// Point inspection uses an exact raw witness scoped to the chart timeframe;
/// trade windows, event addresses and axis positions are not retained.
class Preview34TradeChartPresets {
  static const _limit = 16;
  final _ticks = <(Preview34BinanceTradeKind, String, int), int>{};

  final _pins = <(Preview34BinanceTradeKind, String, int, String),
      Preview34TradeChartPin>{};

  Preview34TradeChartPin? readPin(Preview34BinanceTradeKind kind,
          BinanceTradeRange snapshot, String interval) =>
      _pins[(kind, snapshot.symbol, snapshot.tickUnits, interval)];

  void commitPin(Preview34BinanceTradeKind kind, BinanceTradeRange snapshot,
      String interval, Preview34TradeChartPin value) {
    if (snapshot.ordinalOfExactTrade(
            id: value.id, utcMs: value.utcMs, priceUnits: value.priceUnits) ==
        null) return;
    final key = (kind, snapshot.symbol, snapshot.tickUnits, interval);
    _pins.remove(key);
    _pins[key] = value;
    if (_pins.length > _limit) _pins.remove(_pins.keys.first);
  }

  int? read(Preview34BinanceTradeKind kind, BinanceTradeRange snapshot) =>
      _ticks[(kind, snapshot.symbol, snapshot.tickUnits)];

  void commit(
      Preview34BinanceTradeKind kind, BinanceTradeRange snapshot, int ticks) {
    final key = (kind, snapshot.symbol, snapshot.tickUnits);
    _ticks.remove(key);
    _ticks[key] = ticks;
    if (_ticks.length > _limit) _ticks.remove(_ticks.keys.first);
  }
}

class Preview34BinanceTradeChart extends StatefulWidget {
  const Preview34BinanceTradeChart({
    super.key,
    required this.snapshot,
    required this.kind,
    this.inlineExit,
    this.savedTicks,
    this.onTicksCommitted,
    this.savedPin,
    this.onPinCommitted,
  });
  final BinanceTradeRange snapshot;
  final VoidCallback? inlineExit;
  final int? savedTicks;
  final ValueChanged<int>? onTicksCommitted;
  final Preview34TradeChartPin? savedPin;
  final ValueChanged<Preview34TradeChartPin>? onPinCommitted;
  final Preview34BinanceTradeKind kind;

  @override
  State<Preview34BinanceTradeChart> createState() => _RangeState();
}

class _RangeState extends State<Preview34BinanceTradeChart> {
  static const _chartBudget = 240;
  static const _steps = [12.0, 20.0, 36.0, 55.0];
  static const _defaultTicks = 100;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _tradeInput = TextEditingController();
  bool _showLookup = false, _lookupMiss = false;
  var _zoom = 1, _offset = 0, _ticks = _defaultTicks;
  var _invalid = false, _capacity = false;
  int? _unavailablePreset;
  bool get _renko => widget.kind == Preview34BinanceTradeKind.renko;
  double _pixels = 0;
  late CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar> _model;
  MarketEventAddress? _selected;
  Preview34TradeChartPin? _inspected;
  bool _showTradeReceipt = false;
  List<BinanceRangeTrade>? _rangePrints;
  int _generation = 0;
  List<BinanceTradeRangeBar> _bars = const [];

  @override
  void initState() {
    super.initState();
    _model = widget.snapshot.project(1, revealedSourceCount: 0);
    _loadPreset();
    _scroll.addListener(_scrollChanged);
  }

  @override
  void didUpdateWidget(covariant Preview34BinanceTradeChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.snapshot, widget.snapshot) ||
        oldWidget.kind != widget.kind) {
      _selected = null;
      _inspected = null;
      _showTradeReceipt = false;
      _rangePrints = null;
      _showLookup = _lookupMiss = false;
      _tradeInput.clear();
      _bars = const [];
      _model = widget.snapshot.project(1, revealedSourceCount: 0);
      _loadPreset();
    }
  }

  void _loadPreset() {
    final saved = widget.savedTicks;
    _inspected = widget.savedPin;
    _unavailablePreset = null;
    _ticks = _defaultTicks;
    if (!_project(saved ?? _defaultTicks) &&
        saved != null &&
        saved != _defaultTicks) {
      _unavailablePreset = saved;
      _project(_defaultTicks);
    }
    _input.text = '$_ticks';
  }

  void _scrollChanged() {
    final pixels = _scroll.offset;
    if (mounted && (_pixels - pixels).abs() >= .5) {
      setState(() => _pixels = pixels);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _tradeInput.dispose();
    _scroll.removeListener(_scrollChanged);
    _scroll.dispose();
    super.dispose();
  }

  bool _project(int n) {
    final snapshot = widget.snapshot;
    try {
      final model = _renko ? snapshot.projectRenko(n) : snapshot.project(n);
      final first = math.max(0, model.events.length - _chartBudget);
      _model = model;
      _rangePrints = null;
      _offset = first;
      _bars = model.events.sublist(first);
      _generation++;
      final pin = _inspected;
      final ordinal = pin == null
          ? null
          : snapshot.ordinalOfExactTrade(
              id: pin.id, utcMs: pin.utcMs, priceUnits: pin.priceUnits);
      final show = pin == null
          ? model.events.length - 1
          : ordinal == null
              ? -1
              : _eventForTrade(ordinal, displayClose: pin.displayClose);
      _selected =
          model.addressAt(show, revealedSourceCount: model.source.length);
      _invalid = false;
      _capacity = false;
      _ticks = n;
      if (_selected != null) _center(show - first);
      return true;
    } on RenkoCapacityException {
      _invalid = false;
      _capacity = true;
    } on RangeError {
      _capacity = false;
      _invalid = true;
    }
    return false;
  }

  int _eventForTrade(int ordinal, {int? displayClose}) {
    final events = _model.events;
    var lo = _offset, hi = events.length;
    while (lo < hi) {
      final middle = lo + ((hi - lo) >> 1);
      if (events[middle].sourceOrdinal <= ordinal) {
        lo = middle + 1;
      } else {
        hi = middle;
      }
    }
    final last = lo - 1;
    if (last < _offset || events[last].sourceOrdinal != ordinal) return -1;
    if (displayClose != null) {
      for (var i = last; i >= _offset && events[i].sourceOrdinal == ordinal; i--) {
        if (events[i].close == displayClose) return i;
      }
    }
    return last;
  }

  void _locateTrade() {
    final digits = String.fromCharCodes(_tradeInput.text.trim().runes.map((r) {
      if (r >= 0x0660 && r <= 0x0669) return r - 0x0660 + 48;
      if (r >= 0x06f0 && r <= 0x06f9) return r - 0x06f0 + 48;
      return r;
    }));
    final id = RegExp(r'^\d{1,16}$').hasMatch(digits)
        ? int.tryParse(digits)
        : null;
    final snapshot = widget.snapshot;
    final ordinal = id == null ? null : snapshot.ordinalOfTradeId(id);
    if (ordinal == null) {
      setState(() => _lookupMiss = true);
      return;
    }
    final trade = snapshot.trades[ordinal];
    final event = _eventForTrade(ordinal);
    final pin = (
      id: trade.id,
      utcMs: trade.utcMs,
      priceUnits: trade.priceUnits,
      displayClose: event < 0 ? null : _model.events[event].close,
    );
    setState(() {
      _lookupMiss = false;
      _tradeInput.text = '${trade.id}';
      _selected = _model.addressAt(event,
          revealedSourceCount: _model.source.length);
      _inspected = pin;
      _showTradeReceipt = true;
      _rangePrints = null;
    });
    widget.onPinCommitted?.call(pin);
    if (event >= 0) _center(event - _offset);
  }

  void _center(int selectedIndex) {
    final zoom = _zoom, generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _zoom != zoom ||
          _generation != generation ||
          _bars.isEmpty) return;
      final viewport = _scroll.position.viewportDimension;
      final step = math.max(_steps[zoom], viewport / _bars.length);
      _scroll.jumpTo(((_bars.length - selectedIndex - .5) * step - viewport / 2)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  void _inspect(int visible, {bool focus = false}) {
    if (visible < 0 || visible >= _bars.length) return;
    final address = _model.addressAt(_offset + visible,
        revealedSourceCount: _model.source.length);
    if (address == null) return;
    final trade = _model.source[address.sourceOrdinal];
    final pin = (
      id: trade.id,
      utcMs: trade.utcMs,
      priceUnits: trade.priceUnits,
      displayClose: _bars[visible].close,
    );
    setState(() {
      _selected = address;
      _inspected = pin;
      _rangePrints = null;
    });
    widget.onPinCommitted?.call(pin);
    if (focus) _center(visible);
  }

  (int first, int last) _retainedWitness(int index) {
    final ordinal = _bars[index].sourceOrdinal;
    var first = index, last = index;
    while (first > 0 && _bars[first - 1].sourceOrdinal == ordinal) {
      first--;
    }
    while (
        last + 1 < _bars.length && _bars[last + 1].sourceOrdinal == ordinal) {
      last++;
    }
    return (first, last);
  }

  /// Navigate distinct witnesses, not equal-ms timestamps or synthetic bricks.
  /// For a Renko jump, pick the final retained brick attributed to that print.
  int? _adjacentWitness(int i, int direction) {
    if (i < 0 || i >= _bars.length) return null;
    final current = _bars[i].sourceOrdinal;
    var next = i + direction;
    while (next >= 0 &&
        next < _bars.length &&
        _bars[next].sourceOrdinal == current) {
      next += direction;
    }
    if (next < 0 || next >= _bars.length) return null;
    final target = _bars[next].sourceOrdinal;
    while (next + 1 < _bars.length && _bars[next + 1].sourceOrdinal == target) {
      next++;
    }
    return next;
  }

  void _scale(int n, int selectedIndex) {
    setState(() => _zoom = n);
    _center(selectedIndex);
  }

  int? _inputNumber() =>
      int.tryParse(String.fromCharCodes(_input.text.trim().runes.map((rune) {
        if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 48;
        if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 48;
        return rune;
      })));

  void _applyTicks() {
    final n = _inputNumber();
    setState(() {
      if (n == null) {
        _capacity = false;
        _invalid = true;
      } else if (_project(n)) {
        _input.text = '$n';
        _unavailablePreset = null;
        widget.onTicksCommitted?.call(n);
      }
    });
    FocusScope.of(context).unfocus();
  }

  Widget _tradeReceipt(BuildContext context, String prefix,
      BinanceRangeTrade trade, int? selected, ValueChanged<int> inspect) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final units = widget.snapshot.assets;
    final amount = BinanceSpotBaseQuantity.fromAdmittedDecimal(trade.quantity);
    final notional =
        BinanceSpotQuoteNotional.label(BigInt.from(trade.priceUnits) * amount);
    final bounds = selected == null ? null : _retainedWitness(selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l('كمية الأصل: ${trade.quantity}${units == null ? '' : ' ${units.base}'}',
              'Base quantity: ${trade.quantity}${units == null ? '' : ' ${units.base}'}'),
          key: Key('$prefix-receipt-quantity'),
        ),
        if (units != null)
          Text(
            l('قيمة الصفقة: $notional ${units.quote}',
                'Trade notional: $notional ${units.quote}'),
            key: Key('$prefix-receipt-notional'),
          ),
        Text(
          trade.buyerMaker
              ? l('بيع مبادر', 'Aggressor sell')
              : l('شراء مبادر', 'Aggressor buy'),
          key: Key('$prefix-receipt-side'),
        ),
        if (_renko && bounds != null && selected != null)
          Row(children: [
            for (final (direction, label, glyph) in [
              (
                -1,
                l('لبنة سابقة من هذه الصفقة فقط',
                    'Previous brick of this trade'),
                '‹'
              ),
              (
                1,
                l('لبنة تالية من هذه الصفقة فقط', 'Next brick of this trade'),
                '›'
              ),
            ])
              SizedBox(
                  width: 44,
                  child: PreviewAction(
                    key: Key('$prefix-receipt-brick-$direction'),
                    label: label,
                    visibleLabel: glyph,
                    showLabel: true,
                    onPressed: selected + direction < bounds.$1 ||
                            selected + direction > bounds.$2
                        ? null
                        : () => inspect(selected + direction),
                  )),
            Expanded(
                child: Text(
                    l('لبنة ${selected - bounds.$1 + 1} من ${bounds.$2 - bounds.$1 + 1} لبنة معروضة للصفقة نفسها',
                        'Brick ${selected - bounds.$1 + 1} of ${bounds.$2 - bounds.$1 + 1} retained for this trade'),
                    key: Key('$prefix-receipt-brick-count'))),
          ]),
      ],
    );
  }

  Widget _rangeSource(BuildContext context, String prefix,
      List<BinanceRangeTrade> prints) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final snapshot = widget.snapshot;
    final base = snapshot.assets?.base;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(l('${prints.length} صفقة أصلية · افتتاح وإغلاق المدى مشمولان',
          '${prints.length} original trades · includes opening and closing prints'),
          key: Key('$prefix-source-count')),
      Text(l('صفقة الإغلاق تبدأ النطاق التالي أيضًا؛ لا تجمع القوائم كحجم.',
          'The closing print also opens the next range; do not sum lists as volume.')),
      SizedBox(
        height: 168,
        child: ListView.builder(
          key: Key('$prefix-source-list'),
          primary: false,
          itemCount: prints.length,
          itemBuilder: (_, i) {
            final trade = prints[i];
            final side = trade.buyerMaker
                ? l('بيع مبادر', 'Aggressor sell')
                : l('شراء مبادر', 'Aggressor buy');
            final time = DateTime.fromMillisecondsSinceEpoch(trade.utcMs,
                isUtc: true).toIso8601String();
            final amount = base == null ? trade.quantity : '${trade.quantity} $base';
            return Padding(
              key: Key('$prefix-source-trade-${trade.id}'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('#${trade.id} · ${trade.price}',
                      textDirection: TextDirection.ltr),
                  Text(time, textDirection: TextDirection.ltr),
                  Text('$amount · $side'),
                ]),
            );
          },
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final prefix = 'preview34-binance-${widget.kind.name}';
    final p = PreviewPalette.of(context);
    final snapshot = widget.snapshot;
    final observedTape = _model;
    final address = _selected;
    final selection = address == null
        ? null
        : _model.resolve(address, revealedSourceCount: _model.source.length);
    // A valid new box size can remove a shape, but not the witnessed trade.
    // The fallback is exact current-window identity, never a nearest print.
    final pin = _inspected;
    final admittedOrdinal = pin == null || selection != null
        ? null
        : snapshot.ordinalOfExactTrade(
            id: pin.id, utcMs: pin.utcMs, priceUnits: pin.priceUnits);
    final rawTrade = selection?.market ??
        (admittedOrdinal == null ? null : snapshot.trades[admittedOrdinal]);
    final selected = selection == null ? -1 : selection.eventIndex - _offset;
    final observedOffset = _offset;
    final observedZoom = _zoom;
    final last = _bars.length - 1;
    void inspectObserved(int index, {bool focus = false, bool plot = false}) {
      if (!mounted || !identical(snapshot, widget.snapshot) ||
          !identical(observedTape, _model) || address != _selected ||
          observedOffset != _offset || (plot && observedZoom != _zoom)) return;
      _inspect(index, focus: focus);
    }
    final previous = _adjacentWitness(selected, -1);
    final next = _adjacentWitness(selected, 1);
    return Scaffold(
        body: SafeArea(child: LayoutBuilder(builder: (context, box) {
      final height = math.max(210.0, box.maxHeight - 386);
      return Column(children: [
        Row(children: [
          SizedBox(
              width: 52,
              child: PreviewAction(
                  key: Key('$prefix-exit'),
                  label: l('عودة للشارت', 'Back to chart'),
                  icon: Icons.arrow_back,
                  onPressed:
                      widget.inlineExit ?? () => Navigator.pop(context))),
          Expanded(
              child: Text(
                  _renko
                      ? l('رينكو التقليدي', 'Traditional Renko')
                      : l('شموع المدى', 'Range Bars'),
                  key: Key('$prefix-mode'),
                  style: TextStyle(
                      color: p.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 17))),
          SizedBox(
            width: 52,
            child: PreviewAction(
              key: Key('$prefix-toggle-lookup'),
              icon: Icons.manage_search,
              label: l('ابحث برقم الصفقة', 'Find by trade ID'),
              selected: _showLookup,
              onPressed: () => setState(() => _showLookup = !_showLookup),
            ),
          ),
        ]),
        Expanded(
            child: SingleChildScrollView(
                child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('BINANCE:${snapshot.symbol}',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
            Text(
                _renko
                    ? l('${snapshot.trades.length} صفقة فعلية · شبكة تبدأ بأول صفقة.',
                        '${snapshot.trades.length} Spot trades · first trade anchors the grid.')
                    : l('${snapshot.trades.length} صفقة فعلية متتالية · لا شموع افتراضية بين الأسعار.',
                        '${snapshot.trades.length} consecutive Spot trades · no phantom bars.'),
                key: Key('$prefix-count'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            Text(
                l('أقل حركة سعرية: ${snapshot.formatPrice(snapshot.tickUnits)}',
                    'Exchange tick size: ${snapshot.formatPrice(snapshot.tickUnits)}'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextField(
                key: Key('$prefix-ticks'),
                controller: _input,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _applyTicks(),
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                    isDense: true,
                    labelText: _renko
                        ? l('حجم لبنة رينكو بعدد الحركات', 'Box size in ticks')
                        : l('المدى بعدد حركات السعر', 'Range in ticks')),
              )),
              PreviewAction(
                  key: Key('$prefix-apply'),
                  label: l('تطبيق', 'Apply'),
                  showLabel: true,
                  onPressed: _applyTicks),
            ]),
            if (_showLookup) ...[
              Row(children: [
                Expanded(child: TextField(
                  key: Key('$prefix-lookup-id'),
                  controller: _tradeInput,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l('رقم الصفقة في هذه اللقطة',
                        'Trade ID in this snapshot'),
                  ),
                  onSubmitted: (_) => _locateTrade(),
                )),
                PreviewAction(
                  key: Key('$prefix-lookup-submit'),
                  label: l('اعثر عليها', 'Find'),
                  showLabel: true,
                  onPressed: () {
                    _locateTrade();
                    FocusScope.of(context).unfocus();
                  },
                ),
              ]),
              if (_lookupMiss)
                Text(
                  l('لا توجد صفقة مطابقة في هذه اللقطة. بقي الاختيار السابق.',
                      'No matching trade in this snapshot. Selection unchanged.'),
                  key: Key('$prefix-lookup-miss'),
                ),
            ],
            if (_unavailablePreset case final saved?)
              Text(
                  l('تعذّر استخدام الإعداد المحفوظ ($saved) في هذه النافذة. جُرّب الإعداد الافتراضي ($_defaultTicks) دون تغيير المحفوظ.',
                      'Saved size ($saved ticks) is unavailable for this window. Tried the default ($_defaultTicks ticks) without changing your saved setting.'),
                  key: Key('$prefix-saved-size-unavailable'),
                  style: TextStyle(color: p.muted, fontSize: 12)),
            if (_invalid)
              Text(
                  _renko
                      ? l('حجم اللبنة خارج النطاق المدعوم.',
                          'Box size is outside the supported bounds.')
                      : l('المدى خارج النطاق المدعوم.',
                          'Range is outside the supported bounds.'),
                  key: Key('$prefix-invalid'),
                  style: TextStyle(color: p.muted)),
            if (_capacity)
              Text(
                  l('تجاوزت النتيجة 4096 لبنة. اختر حجمًا أكبر.',
                      'More than 4,096 bricks. Choose a larger box size.'),
                  key: Key('$prefix-capacity'),
                  style: TextStyle(color: p.muted)),
            if (_bars.isEmpty && !_capacity)
              Text(_renko
                  ? l('لم تكتمل أي لبنة في هذه النافذة.',
                      'No completed bricks in this window.')
                  : l('لم يكتمل المدى ضمن هذه النافذة.',
                      'No completed range in this trade window.')),
            if (_bars.isNotEmpty) ...[
              Row(children: [
                for (final (delta, glyph, ar, en) in const [
                  (-1, '-', 'تصغير', 'Zoom out'),
                  (1, '+', 'تكبير', 'Zoom in'),
                ])
                  SizedBox(
                      width: 44,
                      child: PreviewAction(
                          key: Key('$prefix-zoom-$delta'),
                          label: l(ar, en),
                          showLabel: true,
                          visibleLabel: glyph,
                          onPressed: _zoom + delta >= 0 &&
                                  _zoom + delta < _steps.length
                              ? () => _scale(_zoom + delta,
                                  selected < 0 ? _bars.length - 1 : selected)
                              : null)),
                Expanded(
                    child: Text(
                        _renko
                            ? l('$_ticks حركة · ${_bars.length} من ${_model.events.length} لبنة',
                                '$_ticks ticks · ${_bars.length} of ${_model.events.length} bricks')
                            : l('$_ticks حركة · ${_bars.length} من ${_model.events.length} شمعة',
                                '$_ticks ticks · ${_bars.length} of ${_model.events.length} bars'),
                        key: Key('$prefix-summary'),
                        style: TextStyle(color: p.muted, fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis)),
                Preview34EventWitnessNavigation(
                  prefix: prefix,
                  tradeSource: true,
                  compact: true,
                  previous: previous == null
                      ? null
                      : () => inspectObserved(previous, focus: true),
                  next: next == null ? null : () => inspectObserved(next, focus: true),
                  latest: selected < 0
                      ? () => inspectObserved(last, focus: true)
                      : null,
                ),
              ]),
              SizedBox(
                  height: height,
                  child: LayoutBuilder(builder: (context, bounds) {
                    final viewport = math.max(1.0, bounds.maxWidth - 62);
                    final step =
                        math.max(_steps[_zoom], viewport / _bars.length);
                    final total = step * _bars.length;
                    final left = (total - viewport - _pixels)
                        .clamp(0.0, math.max(0.0, total - viewport));
                    final first =
                        (left / step).floor().clamp(0, _bars.length - 1);
                    final end = ((left + viewport) / step)
                        .ceil()
                        .clamp(first + 1, _bars.length);
                    var high = _bars[first].high, low = _bars[first].low;
                    for (var i = first + 1; i < end; i++) {
                      high = math.max(high, _bars[i].high);
                      low = math.min(low, _bars[i].low);
                    }
                    double y(int price) =>
                        15 + (height - 50) * (high - price) / (high - low);
                    return Row(children: [
                      Expanded(
                          child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Preview34EventAxisPinch(
                                controller: _scroll,
                                eventCount: _bars.length,
                                projection: _model,
                                zoom: _zoom,
                                steps: _steps,
                                onZoom: (value) =>
                                    setState(() => _zoom = value),
                                builder: (_, physics, suppressTap) =>
                                    SingleChildScrollView(
                                  physics: physics,
                                  key: Key('$prefix-scroll'),
                                  reverse: true,
                                  scrollDirection: Axis.horizontal,
                                  controller: _scroll,
                                  child: GestureDetector(
                                      onTapUp: (tap) {
                                        if (suppressTap()) return;
                                        final i = (tap.localPosition.dx / step)
                                            .floor();
                                        inspectObserved(i, plot: true);
                                      },
                                      child: CustomPaint(
                                        key: Key('$prefix-plot'),
                                        size: Size(step * _bars.length, height),
                                        painter: _RangePainter(
                                            _bars,
                                            selected,
                                            step,
                                            y,
                                            p.accent,
                                            p.line,
                                            p.muted,
                                            first,
                                            end,
                                            _renko),
                                      )),
                                ),
                              ))),
                      SizedBox(
                          height: height,
                          width: 62,
                          child: Stack(children: [
                            for (final price in [high, (low + high) ~/ 2, low])
                              Positioned(
                                  top: y(price) - 7,
                                  left: 5,
                                  right: 0,
                                  child: Text(snapshot.formatPrice(price),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textDirection: TextDirection.ltr,
                                      style: TextStyle(
                                          color: p.muted, fontSize: 10))),
                          ])),
                    ]);
                  })),
            ],
            if (_inspected != null &&
                selection == null &&
                !_invalid &&
                !_capacity)
              Text(
                rawTrade == null
                    ? l('الصفقة المحددة غير موجودة في نافذة الصفقات المثبتة الحالية.',
                        'The selected trade is not in this verified trade window.')
                    : _renko
                        ? l('الصفقة المحددة لا تقابل لبنة معروضة بهذا الحجم.',
                            'The selected trade has no displayed brick at this size.')
                        : l('الصفقة المحددة لا تقابل شمعة مدى معروضة بهذا الإعداد.',
                            'The selected trade has no displayed range bar at this setting.'),
                key: Key('$prefix-inspection-unavailable'),
              ),
            if (selection != null) ...[
              Text(
                  _renko
                      ? l('إغلاق اللبنة المحسوب: ${snapshot.formatPrice(selection.display.close)}',
                          'Synthetic brick close: ${snapshot.formatPrice(selection.display.close)}')
                      : l('إغلاق شمعة المدى: ${snapshot.formatPrice(selection.display.close)}',
                          'Range bar close: ${snapshot.formatPrice(selection.display.close)}'),
                  key: Key('$prefix-close')),
              if (_renko)
                Text(
                    l('لبنة ${(address?.intraSourceOrdinal ?? 0) + 1} من الصفقة نفسها · ليست سعر تنفيذ',
                        'Brick ${(address?.intraSourceOrdinal ?? 0) + 1} from this trade · not an execution price'),
                    key: Key('$prefix-brick'),
                    style: TextStyle(color: p.muted, fontSize: 12)),
            ],
            if (!_renko && selection != null && address != null) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: PreviewAction(
                  key: Key('$prefix-source-toggle'),
                  label: l('الصفقات التي كوّنت النطاق',
                      'Trades forming this range'),
                  showLabel: true,
                  selected: _rangePrints != null,
                  onPressed: () {
                    if (_selected != address ||
                        !identical(observedTape, _model) ||
                        !identical(snapshot, widget.snapshot)) return;
                    final prints = _rangePrints == null
                        ? snapshot.rangeBarTrades(observedTape, address,
                            revealedSourceCount: observedTape.source.length)
                        : null;
                    setState(() => _rangePrints = prints);
                  },
                ),
              ),
              if (_rangePrints case final prints?)
                _rangeSource(context, prefix, prints),
            ],
            if (rawTrade != null) ...[
              Text(
                  l('صفقة السوق #${rawTrade.id}: ${snapshot.formatPrice(rawTrade.priceUnits)}',
                      'Market trade #${rawTrade.id}: ${snapshot.formatPrice(rawTrade.priceUnits)}'),
                  key: Key('$prefix-trade')),
              Text(
                  DateTime.fromMillisecondsSinceEpoch(rawTrade.utcMs,
                          isUtc: true)
                      .toIso8601String(),
                  textDirection: TextDirection.ltr,
                  key: Key('$prefix-time'),
                  style: TextStyle(color: p.muted, fontSize: 12)),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: PreviewAction(
                  key: Key('$prefix-toggle-receipt'),
                  label: l('تفاصيل صفقة السوق المثبتة',
                      'Verified market trade details'),
                  visibleLabel: l('تفاصيل الصفقة', 'Trade details'),
                  showLabel: true,
                  selected: _showTradeReceipt,
                  onPressed: () =>
                      setState(() => _showTradeReceipt = !_showTradeReceipt),
                ),
              ),
              if (_showTradeReceipt)
                _tradeReceipt(
                    context, prefix, rawTrade, selected < 0 ? null : selected,
                    (index) => inspectObserved(index, focus: true)),
            ],
            const SizedBox(height: 8),
            Text(
                l('لقطة للعرض فقط. لا تتوفر أوامر التداول أو Pine أو Replay.',
                    'Read-only snapshot. Orders, Pine and Replay are unavailable.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
          ]),
        ))),
      ]);
    })));
  }
}

/// Samples timestamps only from the bars in this painted window. A source
/// trade can yield several synthetic bricks; one instant gets one axis label,
/// while brick inspection still exposes the original exact market trade.
Iterable<(int, String)> preview34ObservedTradeAxisTicks({
  required int barCount,
  required int first,
  required int end,
  required double step,
  required int Function(int) timeAt,
}) sync* {
  if (first < 0 || end <= first || end > barCount ||
      !step.isFinite || step <= 0) return;
  final firstMs = timeAt(first), lastMs = timeAt(end - 1);
  final crossesDay = firstMs ~/ 86400000 != lastMs ~/ 86400000;
  final subsecond = firstMs != lastMs && firstMs ~/ 1000 == lastMs ~/ 1000;
  final spacing = crossesDay ? 100.0 : subsecond ? 85.0 : 69.0;
  final stride = (spacing / step).clamp(1, barCount).ceil();
  final seen = <int>{};
  for (var i = first; i < end; i++) {
    if ((barCount - i - 1) % stride != 0 && i != end - 1) continue;
    final ms = timeAt(i);
    if (!seen.add(subsecond ? ms : ms ~/ 1000)) continue;
    final iso = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
        .toIso8601String();
    final clock = iso.substring(11, subsecond ? 23 : 19);
    yield (i, crossesDay ? '${iso.substring(5, 10)} $clock' : clock);
  }
}

class _RangePainter extends CustomPainter {
  const _RangePainter(this.bars, this.selected, this.step, this.y, this.accent,
      this.grid, this.labels, this.first, this.end, this.renko);
  final List<BinanceTradeRangeBar> bars;
  final int selected, first, end;
  final bool renko;
  final double step;
  final double Function(int) y;
  final Color accent, grid, labels;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = grid;
    for (final level in [15.0, (size.height - 20) / 2, size.height - 35]) {
      canvas.drawLine(Offset(0, level), Offset(size.width, level), paint);
    }
    if (selected >= first && selected < end) {
      final x = (selected + .5) * step;
      final priceY = y(bars[selected].close);
      paint.color = accent.withValues(alpha: .55);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height - 20), paint);
      canvas.drawLine(Offset(0, priceY), Offset(size.width, priceY), paint);
    }
    for (var i = first; i < end; i++) {
      final bar = bars[i];
      final x = (i + .5) * step;
      final a = y(bar.open), b = y(bar.close);
      final top = math.min(a, b), bottom = math.max(a, b);
      final width = step * (renko ? .96 : .56);
      paint.color = bar.close >= bar.open
          ? const Color(0xff089981)
          : const Color(0xfff23645);
      canvas.drawLine(Offset(x, y(bar.high)), Offset(x, y(bar.low)), paint);
      canvas.drawRect(
          Rect.fromLTRB(
              x - width / 2, top, x + width / 2, math.max(top + 1, bottom)),
          paint);
    }
    var lastRight = -double.infinity;
    for (final (index, text) in preview34ObservedTradeAxisTicks(
        barCount: bars.length, first: first, end: end, step: step,
        timeAt: (i) => bars[i].utcMs)) {
      final x = (index + .5) * step;
      final label = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(text: text, style: TextStyle(
              color: labels, fontSize: 10, fontFamily: 'sans-serif')))
        ..layout();
      final left = (x - label.width / 2)
          .clamp(0.0, math.max(0, size.width - label.width)).toDouble();
      if (label.width <= size.width && left >= lastRight + 6) {
        label.paint(canvas, Offset(left, size.height - 17));
        lastRight = left + label.width;
      }
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _RangePainter old) =>
      bars != old.bars ||
      renko != old.renko ||
      first != old.first ||
      end != old.end ||
      selected != old.selected ||
      step != old.step ||
      y != old.y ||
      accent != old.accent ||
      grid != old.grid ||
      labels != old.labels;
}
