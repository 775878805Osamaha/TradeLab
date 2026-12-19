import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/binance_trade_range.dart';
import '../data/binance_volume_candles.dart';
import '../data/binance_witnessed_trade_intervals.dart';
import '../data/causal_market_event_tape.dart';
import 'preview34_ui.dart';
import 'preview34_event_axis_pinch.dart';
import 'preview34_event_witness_navigation.dart';

class Preview34VolumeCandles extends StatefulWidget {
  const Preview34VolumeCandles(
      {super.key, required this.snapshot, this.inlineExit});
  final BinanceTradeRange snapshot;
  final VoidCallback? inlineExit;

  @override
  State<Preview34VolumeCandles> createState() => _VolumeState();
}

class _VolumeState extends State<Preview34VolumeCandles> {
  static const _steps = [16.0, 25.0, 45.0, 68.0];
  static const _budget = 240;
  final _scroll = ScrollController();
  late BinanceVolumeCandles _data;
  MarketEventAddress? _picked;
  int? _selectedTrade;
  bool _explicitTradeAnchor = false;
  bool _previousClose = false, _fixedWidth = false;
  List<BinanceRangeTrade>? _sourceReceiptTrades;
  BigInt _admittedPeak = BigInt.zero;
  int _projection = 0;
  List<BinanceVolumeCandle> _bars = const [];
  int _duration = 1000, _zoom = 1, _first = 0;
  double _pixels = 0;

  @override
  void initState() {
    super.initState();
    _project(1000);
    for (final shorter in [500, 250]) {
      if (_bars.isNotEmpty) break;
      _project(shorter);
    }
    _scroll.addListener(_scrollChanged);
  }

  @override
  void didUpdateWidget(covariant Preview34VolumeCandles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.snapshot, oldWidget.snapshot)) return;
    final sameMarket = widget.snapshot.symbol == oldWidget.snapshot.symbol &&
        widget.snapshot.tickUnits == oldWidget.snapshot.tickUnits;
    _project(sameMarket ? _duration : 1000);
    if (_bars.isNotEmpty) _center(_bars.length - 1);
  }

  @override
  void dispose() {
    _scroll.removeListener(_scrollChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _scrollChanged() {
    final offset = _scroll.offset;
    if (mounted && (offset - _pixels).abs() >= .5) {
      setState(() => _pixels = offset);
    }
  }

  void _project(int intervalMs, {bool retainTrade = false}) {
    final selectedTrade = retainTrade ? _selectedTrade : null;
    if (!retainTrade) _explicitTradeAnchor = false;
    _duration = intervalMs;
    _sourceReceiptTrades = null;
    _projection++;
    _data = BinanceVolumeCandles.fromSnapshot(widget.snapshot,
        intervalMs: intervalMs);
    final tape = _data.tape;
    _first = math.max(0, tape.events.length - _budget);
    _bars = tape.events.sublist(_first);
    _admittedPeak = tape.events.fold(
        BigInt.zero, (peak, item) => item.volume > peak ? item.volume : peak);
    final index = selectedTrade == null
        ? (retainTrade ? null : tape.events.length - 1)
        : _data.eventContainingTrade(selectedTrade);
    _picked = index == null || index < _first
        ? null
        : tape.addressAt(index, revealedSourceCount: tape.source.length);
    _selectedTrade = selectedTrade ??
        (_picked == null
            ? null
            : tape.events[index!].interval.lastTradeOrdinal);
    if (retainTrade) {
      _center(
          index == null || index < _first ? _bars.length - 1 : index - _first);
    }
  }

  void _inspect(BinanceVolumeCandles observed, int index, {bool focus = false}) {
    if (!identical(observed, _data) || index < 0 || index >= _bars.length) return;
    final tape = observed.tape;
    final address =
        tape.addressAt(_first + index, revealedSourceCount: tape.source.length);
    if (address == null) return;
    setState(() {
      _sourceReceiptTrades = null;
      _explicitTradeAnchor = false;
      _picked = address;
      _selectedTrade = _bars[index].interval.lastTradeOrdinal;
    });
    if (focus) _center(index);
  }

  void _center(int selected) {
    final zoom = _zoom, projection = _projection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _zoom != zoom ||
          _projection != projection ||
          _bars.isEmpty) return;
      final viewport = _scroll.position.viewportDimension;
      final step = math.max(_steps[zoom], viewport / _bars.length);
      _scroll.jumpTo(((_bars.length - selected - .5) * step - viewport / 2)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  void _zoomTo(int index, int selected) {
    setState(() => _zoom = index);
    _center(selected);
  }

  void _returnToLatest() {
    if (!_scroll.hasClients || _scroll.offset <= .5) return;
    // The event scroll is reversed: zero is the latest admitted candle,
    // independent of the selected witness. Do not change zoom or selection.
    _scroll.jumpTo(0);
  }

  Widget _sourceReceipt(BuildContext context, List<BinanceRangeTrade> trades) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final snapshot = widget.snapshot;
    final projection = _data;
    final address = _picked;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          l('${trades.length} صفقة أصلية داخل الفترة؛ لا تشمل شاهد الإغلاق.',
              '${trades.length} original trades in the interval; excludes the closing witness.'),
          key: const Key('preview34-binance-volume-source-count'),
          style: TextStyle(fontSize: 12, color: p.muted)),
      Text(
        l('المس صفقة لتثبيتها عند تغيير المدة.',
            'Tap a trade to keep it selected when changing duration.'),
        style: TextStyle(fontSize: 12, color: p.muted),
      ),
      SizedBox(
        height: 184,
        child: ListView.builder(
          key: const Key('preview34-binance-volume-source-rows'),
          primary: false,
          itemCount: trades.length,
          itemBuilder: (_, i) {
            final trade = trades[i];
            final units = snapshot.assets;
            final side = trade.buyerMaker
                ? l('بيع مبادر', 'Aggressor sell')
                : l('شراء مبادر', 'Aggressor buy');
            final ordinal = snapshot.ordinalOfExactTrade(
                id: trade.id, utcMs: trade.utcMs, priceUnits: trade.priceUnits);
            final pinned = _explicitTradeAnchor && ordinal == _selectedTrade;
            return Semantics(
              selected: pinned,
              button: true,
              label: l('ثبّت الصفقة #${trade.id} عند تغيير المدة',
                  'Anchor duration to trade #${trade.id}'),
              child: InkWell(
                onTap: ordinal == null ? null : () {
                  if (!identical(_sourceReceiptTrades, trades) ||
                      !identical(_data, projection) || _picked != address ||
                      !identical(widget.snapshot, snapshot)) return;
                  setState(() {
                    _selectedTrade = ordinal;
                    _explicitTradeAnchor = true;
                  });
                },
                child: Padding(
                  key: Key('preview34-binance-volume-source-trade-${trade.id}'),
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            '${pinned ? '● ' : ''}#${trade.id} · ${trade.price}${units == null ? '' : ' ${units.quote}'}',
                            textDirection: TextDirection.ltr),
                        Text(
                            l('الكمية: ${trade.quantity}${units == null ? '' : ' ${units.base}'} · $side',
                                'Quantity: ${trade.quantity}${units == null ? '' : ' ${units.base}'} · $side'),
                            style: TextStyle(fontSize: 12, color: p.muted)),
                        Text(
                            DateTime.fromMillisecondsSinceEpoch(trade.utcMs,
                                    isUtc: true)
                                .toIso8601String(),
                            textDirection: TextDirection.ltr,
                            style: TextStyle(fontSize: 11, color: p.muted)),
                      ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final snapshot = widget.snapshot;
    final observed = _data;
    final tape = observed.tape;
    final address = _picked;
    final resolved = address == null
        ? null
        : tape.resolve(address, revealedSourceCount: tape.source.length);
    final selected = resolved?.display;
    final ordinal = _selectedTrade;
    final anchor = _explicitTradeAnchor && ordinal != null
        ? tape.source.elementAtOrNull(ordinal)
        : null;
    final assets = snapshot.assets;
    final gap = resolved == null
        ? null
        : _data.emptyIntervalsBefore(resolved.eventIndex);
    String utc(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    final selectedIndex = (resolved?.eventIndex ?? (_first - 1)) - _first;
    return Scaffold(
        body: SafeArea(child: LayoutBuilder(builder: (context, box) {
      final height = math.max(220.0, box.maxHeight - 440);
      return Column(children: [
        Row(children: [
          SizedBox(
              width: 52,
              child: PreviewAction(
                  key: const Key('preview34-binance-volume-exit'),
                  label: l('عودة للشارت', 'Back to chart'),
                  icon: Icons.arrow_back,
                  onPressed:
                      widget.inlineExit ?? () => Navigator.pop(context))),
          Expanded(
              child: Text(l('شموع الحجم', 'Volume Candles'),
                  key: const Key('preview34-binance-volume-mode'),
                  style: TextStyle(
                      color: p.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 17))),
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
                l('جسم أعرض يعني حجم تداول فعلي أكبر وفق المقياس المحدد.',
                    'Wider bodies mean more actual traded quantity on the selected scale.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            if (assets != null)
              Text(
                  l('العرض والحجم بوحدة ${assets.base}، والأسعار بوحدة ${assets.quote}.',
                      'Width and volume use ${assets.base}; prices use ${assets.quote}.'),
                  key: const Key('preview34-binance-volume-units'),
                  style: TextStyle(color: p.muted, fontSize: 12)),
            Wrap(children: [
              for (final duration in BinanceWitnessedTradeIntervals.supported)
                SizedBox(
                    width: 52,
                    child: PreviewAction(
                      key: Key('preview34-binance-volume-duration-$duration'),
                      label: duration < 1000
                          ? l('$duration ملث', '${duration}ms')
                          : l('${duration ~/ 1000} ث', '${duration ~/ 1000}s'),
                      showLabel: true,
                      horizontalPadding: 3,
                      selected: duration == _duration,
                      onPressed: duration == _duration
                          ? null
                          : () => setState(
                              () => _project(duration, retainTrade: true)),
                    )),
            ]),
            Text(
                l('${tape.events.length} فترة مكتملة · ${snapshot.trades.length} صفقة في اللقطة',
                    '${tape.events.length} complete intervals · ${snapshot.trades.length} snapshot trades'),
                key: const Key('preview34-binance-volume-coverage'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            Wrap(spacing: 8, children: [
              PreviewAction(
                key: const Key('preview34-binance-volume-color'),
                label: _previousClose
                    ? l('اللون: الإغلاق السابق', 'Color: previous close')
                    : l('اللون: الفتح', 'Color: open'),
                showLabel: true,
                onPressed: () =>
                    setState(() => _previousClose = !_previousClose),
              ),
              PreviewAction(
                key: const Key('preview34-binance-volume-width'),
                label: _fixedWidth
                    ? l('العرض: ذروة اللقطة', 'Width: snapshot peak')
                    : l('العرض: ذروة الشاشة', 'Width: viewport peak'),
                showLabel: true,
                onPressed: () => setState(() => _fixedWidth = !_fixedWidth),
              ),
            ]),
            if (_bars.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                      l('لا توجد فترة مكتملة ضمن نافذة الصفقات. جرّب مدة أقصر.',
                          'No complete interval in this trade window. Try a shorter interval.'),
                      key: const Key('preview34-binance-volume-empty'))),
            if (_bars.isNotEmpty) ...[
              Row(children: [
                for (final (delta, glyph, ar, en) in const [
                  (-1, '-', 'تصغير', 'Zoom out'),
                  (1, '+', 'تكبير', 'Zoom in'),
                ])
                  SizedBox(
                      width: 44,
                      child: PreviewAction(
                          key: Key('preview34-binance-volume-zoom-$delta'),
                          label: l(ar, en),
                          showLabel: true,
                          visibleLabel: glyph,
                          onPressed: _zoom + delta >= 0 &&
                                  _zoom + delta < _steps.length
                              ? () => _zoomTo(
                                  _zoom + delta,
                                  selectedIndex >= 0
                                      ? selectedIndex
                                      : _bars.length - 1)
                              : null)),
                Expanded(
                    child: Text(
                        l('فترات UTC، بدون مسافات للفترات الخالية',
                            'UTC intervals · empty time collapsed'),
                        style: TextStyle(color: p.muted, fontSize: 12))),
                PreviewAction(
                  key: const Key('preview34-binance-volume-latest'),
                  label: l('انتقل إلى أحدث فترة مثبتة دون تغيير الشمعة المحددة',
                      'Return to latest witnessed interval without changing selection'),
                  icon: Icons.last_page,
                  onPressed: _pixels > .5 ? _returnToLatest : null,
                ),
              ]),
              SizedBox(
                  height: height,
                  child: LayoutBuilder(builder: (context, bounds) {
                    final viewport = math.max(1.0, bounds.maxWidth - 61);
                    final step =
                        math.max(_steps[_zoom], viewport / _bars.length);
                    final total = step * _bars.length;
                    final position = (total - viewport - _pixels)
                        .clamp(0.0, math.max(0.0, total - viewport));
                    final first =
                        (position / step).floor().clamp(0, _bars.length - 1);
                    final end = ((position + viewport) / step)
                        .ceil()
                        .clamp(first + 1, _bars.length);
                    var low = _bars[first].low, high = _bars[first].high;
                    var max = _bars[first].volume;
                    for (var i = first + 1; i < end; i++) {
                      low = math.min(low, _bars[i].low);
                      high = math.max(high, _bars[i].high);
                      if (_bars[i].volume > max) max = _bars[i].volume;
                    }
                    double y(int units) => low == high
                        ? (height - 17) / 2
                        : 15 + (height - 52) * (high - units) / (high - low);
                    return Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(children: [
                        Expanded(
                            child: Preview34EventAxisPinch(
                                controller: _scroll,
                                eventCount: _bars.length,
                                projection: _data,
                                zoom: _zoom,
                                steps: _steps,
                                onZoom: (value) =>
                                    setState(() => _zoom = value),
                                builder: (_, physics, suppressTap) =>
                                    SingleChildScrollView(
                                      physics: physics,
                                      key: const Key(
                                          'preview34-binance-volume-scroll'),
                                      scrollDirection: Axis.horizontal,
                                      reverse: true,
                                      controller: _scroll,
                                      child: GestureDetector(
                                          onTapUp: (tap) {
                                            if (suppressTap()) return;
                                            final i =
                                                (tap.localPosition.dx / step)
                                                    .floor();
                                            _inspect(observed, i);
                                          },
                                          child: CustomPaint(
                                            key: const Key(
                                                'preview34-binance-volume-plot'),
                                            size: Size(total, height),
                                            painter: _VolumePainter(
                                                _bars,
                                                step,
                                                y,
                                                p.accent,
                                                p.line,
                                                p.muted,
                                                first,
                                                end,
                                                selectedIndex,
                                                _fixedWidth
                                                    ? _admittedPeak
                                                    : max,
                                                _duration,
                                                _previousClose,
                                                _first > 0
                                                    ? tape.events[_first - 1]
                                                    : null),
                                          )),
                                    ))),
                        SizedBox(
                            width: 61,
                            height: height,
                            child: Stack(children: [
                              for (final price in {
                                high,
                                (high + low) ~/ 2,
                                low
                              })
                                Positioned(
                                    top: y(price) - 7,
                                    left: 5,
                                    right: 0,
                                    child: Text(snapshot.formatPrice(price),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: p.muted, fontSize: 10))),
                            ])),
                      ]),
                    );
                  })),
            ],
            if (_bars.isNotEmpty && selected == null)
              Text(
                  l('الصفقة المختارة خارج الفترات الموثّقة لهذه المدة.',
                      'The selected trade is outside witnessed intervals at this duration.'),
                  key: const Key(
                      'preview34-binance-volume-selection-unavailable')),
            if (selected != null) ...[
              Preview34EventWitnessNavigation(
                prefix: 'preview34-binance-volume',
                previous: selectedIndex > 0
                    ? () => _inspect(observed, selectedIndex - 1, focus: true)
                    : null,
                next: selectedIndex + 1 < _bars.length
                    ? () => _inspect(observed, selectedIndex + 1, focus: true)
                    : null,
              ),
              Text(
                  l('حجم الأصل: ${BinanceSpotBaseQuantity.label(selected.volume)} · ${selected.trades} صفقة',
                      'Base volume: ${BinanceSpotBaseQuantity.label(selected.volume)} · ${selected.trades} trades'),
                  key: const Key('preview34-binance-volume-selected')),
              if (assets != null)
                Text(
                    l('قيمة الصفقات: ${BinanceSpotQuoteNotional.label(selected.quoteNotional)} ${assets.quote}',
                        'Quote notional: ${BinanceSpotQuoteNotional.label(selected.quoteNotional)} ${assets.quote}'),
                    key: const Key('preview34-binance-volume-quote-notional')),
              if (gap != null) ...[
                Text(
                    l('${gap.buckets} فترات خالية مثبتة قبل هذه الشمعة.',
                        '${gap.buckets} witnessed no-trade intervals before this candle.'),
                    key: const Key('preview34-binance-volume-witnessed-gap')),
                Text('[${utc(gap.startUtcMs)}, ${utc(gap.endUtcMs)})',
                    textDirection: TextDirection.ltr,
                    key: const Key('preview34-binance-volume-gap-utc'),
                    style: TextStyle(color: p.muted, fontSize: 11)),
              ],
              Text(
                DateTime.fromMillisecondsSinceEpoch(
                        selected.interval.startUtcMs,
                        isUtc: true)
                    .toIso8601String(),
                textDirection: TextDirection.ltr,
                key: const Key('preview34-binance-volume-utc'),
                style: TextStyle(color: p.muted, fontSize: 11),
              ),
              Text(
                  'O ${snapshot.formatPrice(selected.open)}  H ${snapshot.formatPrice(selected.high)}'
                  '  L ${snapshot.formatPrice(selected.low)}  C ${snapshot.formatPrice(selected.close)}',
                  textDirection: TextDirection.ltr,
                  key: const Key('preview34-binance-volume-ohlc'),
                  style: TextStyle(color: p.ink, fontSize: 11)),
              Text(
                  l('صفقات #${snapshot.trades[selected.interval.firstTradeOrdinal].id}–${snapshot.trades[selected.interval.lastTradeOrdinal].id} · شاهد الإغلاق #${resolved!.market.id}',
                      'Trades #${snapshot.trades[selected.interval.firstTradeOrdinal].id}–${snapshot.trades[selected.interval.lastTradeOrdinal].id} · right witness #${resolved.market.id}'),
                  key: const Key('preview34-binance-volume-witness'),
                  style: TextStyle(color: p.muted, fontSize: 11)),
              if (anchor != null)
                Text(
                  l('مرجع تغيير المدة: الصفقة #${anchor.id}',
                      'Duration anchor: trade #${anchor.id}'),
                  key: const Key('preview34-binance-volume-duration-anchor'),
                  style: TextStyle(color: p.ink, fontSize: 12),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: PreviewAction(
                  key: const Key('preview34-binance-volume-toggle-source'),
                  label: l('صفقات الشمعة الأصلية', 'Original candle trades'),
                  showLabel: true,
                  selected: _sourceReceiptTrades != null,
                  onPressed: () {
                    if (!identical(_data.tape, tape) || _picked != address)
                      return;
                    setState(() {
                      _sourceReceiptTrades = _sourceReceiptTrades == null
                          ? _data
                              .sourceTrades(address!,
                                  revealedSourceCount: tape.source.length)
                              .toList(growable: false)
                          : null;
                    });
                  },
                ),
              ),
              if (_sourceReceiptTrades case final prints?)
                _sourceReceipt(context, prints),
            ],
            const SizedBox(height: 8),
            Text(
                l('تُستبعد الفترات غير المكتملة والخالية من الصفقات. العرض للقراءة فقط.',
                    'Partial intervals and intervals with no trades are omitted. Read-only.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
          ]),
        ))),
      ]);
    })));
  }
}

class _VolumePainter extends CustomPainter {
  const _VolumePainter(
      this.bars,
      this.step,
      this.y,
      this.accent,
      this.grid,
      this.labels,
      this.first,
      this.end,
      this.selection,
      this.max,
      this.duration,
      this.previousClose,
      this.before);

  final List<BinanceVolumeCandle> bars;
  final double step;
  final double Function(int) y;
  final Color accent, grid, labels;
  final int first, end, selection, duration;
  final BigInt max;
  final bool previousClose;
  final BinanceVolumeCandle? before;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = grid;
    for (final level in [15.0, (size.height - 22) / 2, size.height - 37]) {
      canvas.drawLine(Offset(0, level), Offset(size.width, level), paint);
    }
    if (selection >= first && selection < end) {
      final x = (selection + .5) * step;
      final price = y(bars[selection].close);
      paint.color = accent.withValues(alpha: .55);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height - 22), paint);
      canvas.drawLine(Offset(0, price), Offset(size.width, price), paint);
    }
    for (var i = first; i < end; i++) {
      final bar = bars[i];
      final x = (i + .5) * step;
      final top = math.min(y(bar.open), y(bar.close));
      final bottom = math.max(y(bar.open), y(bar.close));
      final width =
          step * BinanceVolumeCandles.bodyWidthFraction(bar.volume, max);
      if (i > 0 && bars[i - 1].interval.endUtcMs < bar.interval.startUtcMs) {
        paint.color = labels.withValues(alpha: .55);
        for (var yy = 15.0; yy < size.height - 37; yy += 8) {
          canvas.drawLine(
              Offset(x - step / 2, yy), Offset(x - step / 2, yy + 3), paint);
        }
      }
      paint.color = BinanceVolumeCandles.rises(
              bar, i > 0 ? bars[i - 1] : before,
              previousClose: previousClose)
          ? const Color(0xff089981)
          : const Color(0xfff23645);
      canvas.drawLine(Offset(x, y(bar.high)), Offset(x, y(bar.low)), paint);
      canvas.drawRect(
          Rect.fromLTRB(
              x - width / 2, top, x + width / 2, math.max(top + 1, bottom)),
          paint);
      final labelWidth = duration >= 1000 ? 69 : 82;
      if ((bars.length - i - 1) % (labelWidth / step).ceil() == 0) {
        final utc = DateTime.fromMillisecondsSinceEpoch(bar.interval.startUtcMs,
                isUtc: true)
            .toIso8601String()
            .substring(11, duration >= 1000 ? 19 : 23);
        final caption = TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
                text: utc,
                style: TextStyle(
                    color: labels, fontSize: 10, fontFamily: 'sans-serif')))
          ..layout();
        caption.paint(
            canvas,
            Offset(
                (x - caption.width / 2)
                    .clamp(0.0, math.max(0, size.width - caption.width)),
                size.height - 18));
        caption.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _VolumePainter old) =>
      bars != old.bars ||
      y != old.y ||
      step != old.step ||
      first != old.first ||
      end != old.end ||
      selection != old.selection ||
      max != old.max ||
      duration != old.duration ||
      previousClose != old.previousClose ||
      before != old.before ||
      accent != old.accent ||
      grid != old.grid ||
      labels != old.labels;
}
