import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/causal_market_event_tape.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_close_kagi.dart';
import 'preview34_ui.dart';

class Preview34KagiPanel extends StatefulWidget {
  const Preview34KagiPanel(
      {super.key,
      required this.symbol,
      required this.source,
      required this.height});
  final String symbol;
  final List<PineChartCandle> source;
  final double height;

  @override
  State<Preview34KagiPanel> createState() => _KagiState();
}

typedef _Leg = ({KagiEvent tip, int index});

class _KagiState extends State<Preview34KagiPanel> {
  static const _steps = [18.0, 30.0, 52.0, 76.0];
  final _scroll = ScrollController();
  final _input = TextEditingController(text: '1');
  double _reversal = 1;
  var _zoom = 1;
  PineCloseKagi? _projection;
  MarketEventAddress? _selected;
  List<_Leg> _legs = const [];
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _apply(1);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  bool _apply(double reversal) {
    try {
      final view = PineCloseKagi.fromRevealed(
          widget.source, widget.source.length,
          reversal: reversal);
      final tape = view.tape;
      final legs = <_Leg>[];
      // Only one x-axis slot per directional leg; the selectable tip retains
      // the exact market identity of the last causal extension.
      int? prior;
      for (var i = tape.events.length - 1; i >= 0; i--) {
        final tip = tape.events[i];
        if (tip.leg == prior) continue;
        legs.add((tip: tip, index: i));
        prior = tip.leg;
        if (legs.length == 480) break;
      }
      _legs = legs.reversed.toList(growable: false);
      _selected = tape.addressAt(tape.events.length - 1,
          revealedSourceCount: tape.source.length);
      _projection = view;
      _reversal = reversal;
      _invalid = false;
      return true;
    } on FormatException {
      _invalid = true;
      return false;
    } on RangeError {
      _invalid = true;
      return false;
    }
  }

  double? _enteredReversal() {
    final localized = String.fromCharCodes(_input.text.trim().runes.map((rune) {
      if (rune >= 0x0660 && rune <= 0x0669) return rune - 0x0660 + 0x30;
      if (rune >= 0x06f0 && rune <= 0x06f9) return rune - 0x06f0 + 0x30;
      return rune == 0x066b ? 0x2e : rune;
    }));
    return double.tryParse(localized);
  }

  void _changeZoom(int n, int selected) {
    setState(() => _zoom = n);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _zoom != n) return;
      final viewport = _scroll.position.viewportDimension;
      _scroll.jumpTo(((_legs.length - selected - .5) * _steps[n] - viewport / 2)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final data = _projection;
    final address = _selected;
    final selection = data == null || address == null
        ? null
        : data.tape
            .resolve(address, revealedSourceCount: data.tape.source.length);
    final selected = selection == null
        ? -1
        : _legs.indexWhere((leg) => leg.index == selection.eventIndex);
    final high = _legs.fold(-double.infinity,
        (a, leg) => math.max(a, math.max(leg.tip.origin, leg.tip.tip)));
    final low = _legs.fold(double.infinity,
        (a, leg) => math.min(a, math.min(leg.tip.origin, leg.tip.tip)));
    double y(double value) =>
        18 + (widget.height - 54) * (high - value) / (high - low);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.symbol,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
        Text(
            l('كاغي التقليدي · إغلاقات مؤكدة فقط، والفجوات تقطع الخط.',
                'Traditional Kagi · confirmed closes only. Gaps break the path.'),
            style: TextStyle(color: p.muted, fontSize: 12)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: TextField(
            key: const Key('preview34-kagi-reversal'),
            controller: _input,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                isDense: true,
                labelText: l('مقدار الانعكاس السعري', 'Absolute reversal')),
          )),
          PreviewAction(
            key: const Key('preview34-kagi-apply'),
            label: l('تطبيق', 'Apply'),
            showLabel: true,
            onPressed: () {
              final value = _enteredReversal();
              setState(() {
                if (value == null) {
                  _invalid = true;
                  return;
                }
                if (_apply(value)) {
                  final standard = value.toString();
                  _input.value = TextEditingValue(text: standard,
                    selection: TextSelection.collapsed(offset:standard.length));
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                }
              });
              FocusScope.of(context).unfocus();
            },
          ),
        ]),
        if (_invalid)
          Text(
              l('السعر غير صالح أو تعذر التحقق من النافذة التاريخية.',
                  'Invalid price precision or unverifiable historical window.'),
              key: const Key('preview34-kagi-invalid')),
        if (_legs.isEmpty && data != null)
          Text(l('لم يكتمل أي ضلع ضمن النافذة.',
              'No qualifying leg in this window.')),
        if (selection != null && selected >= 0) ...[
          Row(children: [
            for (final (delta, glyph, ar, en) in const [
              (-1, '-', 'تصغير', 'Zoom out'),
              (1, '+', 'تكبير', 'Zoom in'),
            ])
              SizedBox(
                  width: 45,
                  child: PreviewAction(
                    key: Key('preview34-kagi-zoom-$delta'),
                    label: l(ar, en),
                    visibleLabel: glyph,
                    showLabel: true,
                    onPressed:
                        _zoom + delta >= 0 && _zoom + delta < _steps.length
                            ? () => _changeZoom(_zoom + delta, selected)
                            : null,
                  )),
            Expanded(
                child: Text(
                    l('انعكاس $_reversal · ${_legs.length} ضلع',
                        'Reversal $_reversal · ${_legs.length} legs'),
                    key: const Key('preview34-kagi-leg-count'),
                    style: TextStyle(color: p.muted, fontSize: 12))),
          ]),
          SizedBox(
              height: widget.height,
              child: Row(children: [
                Expanded(child: LayoutBuilder(builder: (context, box) {
                  final step =
                      math.max(_steps[_zoom], box.maxWidth / _legs.length);
                  return Directionality(
                    textDirection: TextDirection.ltr,
                    child: SingleChildScrollView(
                      reverse: true,
                      scrollDirection: Axis.horizontal,
                      controller: _scroll,
                      child: GestureDetector(
                        onTapUp: (tap) {
                          final i = (tap.localPosition.dx / step).floor();
                          if (i < 0 || i >= _legs.length) return;
                          setState(() => _selected = data!.tape.addressAt(
                              _legs[i].index,
                              revealedSourceCount: data.tape.source.length));
                        },
                        child: CustomPaint(
                          key: const Key('preview34-kagi-plot'),
                          size: Size(step * _legs.length, widget.height),
                          painter: _KagiPainter(_legs, selected, step, y,
                              p.accent, p.line, p.muted),
                        ),
                      ),
                    ),
                  );
                })),
                SizedBox(
                    height: widget.height,
                    width: 58,
                    child: Stack(children: [
                      for (final value in [high, (high + low) / 2, low])
                        Positioned(
                            top: y(value) - 7,
                            left: 4,
                            right: 0,
                            child: Text(value.toStringAsPrecision(6),
                                maxLines: 1,
                                textDirection: TextDirection.ltr,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    TextStyle(color: p.muted, fontSize: 10))),
                    ])),
              ])),
          const SizedBox(height: 6),
          Text(l(
              'الضلع المحسوب: ${selection.display.origin} ← ${selection.display.tip}',
              'Synthetic leg: ${selection.display.origin} to ${selection.display.tip}')),
          Text(
              l('إغلاق السوق الأصلي: ${selection.market.candle.close}',
                  'Original market close: ${selection.market.candle.close}'),
              key: const Key('preview34-kagi-market')),
          Text(
              DateTime.fromMillisecondsSinceEpoch(selection.market.closeUtcMs,
                      isUtc: true)
                  .toIso8601String(),
              textDirection: TextDirection.ltr,
              key: const Key('preview34-kagi-source-time'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        ],
      ]),
    );
  }
}

class _KagiPainter extends CustomPainter {
  const _KagiPainter(this.legs, this.selected, this.step, this.y, this.accent,
      this.grid, this.labels);
  final List<_Leg> legs;
  final int selected;
  final double step;
  final double Function(double) y;
  final Color accent, grid, labels;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = grid;
    for (final mark in [18.0, (size.height - 18) / 2, size.height - 36]) {
      canvas.drawLine(Offset(0, mark), Offset(size.width, mark), paint);
    }
    final xx = (selected + .5) * step;
    final yy = y(legs[selected].tip.tip);
    paint.color = accent.withValues(alpha: .55);
    canvas.drawLine(Offset(xx, 0), Offset(xx, size.height - 23), paint);
    canvas.drawLine(Offset(0, yy), Offset(size.width, yy), paint);
    for (final (i, leg) in legs.indexed) {
      final x = (i + .5) * step;
      final tip = leg.tip;
      final color = tip.tip > tip.origin
          ? const Color(0xff089981)
          : const Color(0xfff23645);
      paint
        ..strokeWidth = 2.5
        ..color = color;
      if (i > 0 && legs[i - 1].tip.segment == tip.segment) {
        canvas.drawLine(
            Offset(x - step, y(tip.origin)), Offset(x, y(tip.origin)), paint);
      } else if (i > 0) {
        paint
          ..color = labels
          ..strokeWidth = 1;
        for (var dash = 18.0; dash < size.height - 36; dash += 8) {
          canvas.drawLine(Offset(x - step / 2, dash),
              Offset(x - step / 2, dash + 3), paint);
        }
        paint
          ..strokeWidth = 2.5
          ..color = color;
      }
      canvas.drawLine(Offset(x, y(tip.origin)), Offset(x, y(tip.tip)), paint);
      if ((legs.length - i - 1) % (58 / step).ceil() == 0) {
        final time =
            DateTime.fromMillisecondsSinceEpoch(tip.sourceUtcMs, isUtc: true);
        String two(int v) => v.toString().padLeft(2, '0');
        final label = TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
                text: '${two(time.hour)}:${two(time.minute)}',
                style: TextStyle(
                    color: labels, fontSize: 10, fontFamily: 'sans-serif')))
          ..layout();
        label.paint(
            canvas,
            Offset(
                (x - label.width / 2)
                    .clamp(0.0, math.max(0, size.width - label.width)),
                size.height - 19));
        label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KagiPainter old) =>
      legs != old.legs ||
      selected != old.selected ||
      step != old.step ||
      y != old.y ||
      accent != old.accent ||
      grid != old.grid ||
      labels != old.labels;
}
