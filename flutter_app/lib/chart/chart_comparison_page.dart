import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/market_api.dart';
import '../data/market_controller.dart';
import '../data/tradelab_data.dart';
import 'chart_comparison.dart';

/// Independent comparison workspace: no mutation of the parent chart,
/// source selection, replay cutoff, drawings or trading journal.
class ChartComparisonPage extends StatefulWidget {
  const ChartComparisonPage({required this.controller, required this.primary,
    required this.timeframe, required this.primaryBars, super.key});
  final MarketController controller;
  final TradeSymbol primary;
  final String timeframe;
  final List<MarketBar> primaryBars;

  @override
  State<ChartComparisonPage> createState() => _ChartComparisonPageState();
}

class _ChartComparisonPageState extends State<ChartComparisonPage> {
  static const palette = [Color(0xFF2962FF), Color(0xFFEF5350),
    Color(0xFF26A69A), Color(0xFFF59E0B)];
  final _selected = <String>{};
  final _cache = <String, List<MarketBar>>{};
  ChartComparison? _comparison;
  String? _error;
  bool _busy = false;
  int _revision = 0;
  int? _cursor;
  RangeValues _range = const RangeValues(0, 1);
  late final String? _account = widget.controller.accountId;

  @override
  void initState() {
    super.initState();
    _cache[widget.primary.code] = List.unmodifiable(widget.primaryBars);
    widget.controller.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (!mounted || _account == widget.controller.accountId) return;
    _revision++;
    setState(() {
      _cache.clear();
      _comparison = null;
      _busy = false;
      _error = 'تغير حساب cTrader. أغلق المقارنة وافتحها مجددًا.';
    });
  }

  @override
  void dispose() {
    _revision++;
    widget.controller.removeListener(_accountChanged);
    super.dispose();
  }

  bool get _valid => _account == widget.controller.accountId &&
    _cache.containsKey(widget.primary.code);

  Future<void> _toggle(TradeSymbol symbol, bool enabled) async {
    if (!_valid) return;
    if (enabled && _selected.length >= 3) return;
    final revision = ++_revision;
    setState(() {
      if (enabled) {
        _selected.add(symbol.code);
      } else {
        _selected.remove(symbol.code);
      }
      _comparison = null;
      _cursor = null;
      _range = const RangeValues(0, 1);
      _error = null;
      _busy = _selected.isNotEmpty;
    });
    try {
      final chosen = tradeSymbols.where((s) => _selected.contains(s.code)).toList();
      final primary = _cache[widget.primary.code]!;
      if (primary.isEmpty || chosen.isEmpty) return;
      // Bound the requested history to the last loaded source timestamp.
      // Use the latest verified historical page and intersect exact opens.
      final last = DateTime.fromMillisecondsSinceEpoch(primary.last.timestamp, isUtc: true);
      final end = DateTime.now().toUtc();
      final before = last.isBefore(end) ? end : last;
      final fetched = await Future.wait(chosen.map((s) async {
        final bars = _cache[s.code] ?? await widget.controller.history(
          s, widget.timeframe, before: before);
        return MapEntry(s.code, bars);
      }));
      if (!mounted || revision != _revision || !_valid) return;
      final result = ChartComparison.align({
        widget.primary.code: primary,
        for (final entry in fetched) entry.key: entry.value,
      });
      setState(() {
        _cache.addEntries(fetched);
        _comparison = result;
        if (result.timestamps.length < 2) {
          _error = 'لا توجد شمعتان متطابقتان زمنيًا بين جميع الرموز المختارة.';
        }
      });
    } on MarketDataException catch (error) {
      if (mounted && revision == _revision) setState(() => _error = error.message);
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _error = 'تعذر مقارنة بيانات السوق الموثقة.');
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  String _date(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
      .toIso8601String().substring(0, 16).replaceFirst('T', ' ');

  @override
  Widget build(BuildContext context) {
    final data = _comparison;
    final n = data?.timestamps.length ?? 0;
    final start = n < 2 ? 0 : (_range.start * (n - 1)).floor();
    final end = n < 2 ? 0 : math.max(start + 1, (_range.end * (n - 1)).ceil()).clamp(1, n - 1).toInt();
    final at = (_cursor ?? end).clamp(start, end).toInt();
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('مقارنة الرموز'), actions: [
        IconButton(tooltip: 'إعادة نطاق المقارنة', icon: const Icon(Icons.refresh),
          onPressed: () => setState(() {
            _range = const RangeValues(0, 1); _cursor = null;
          })),
      ]),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('${widget.primary.code} · ${widget.timeframe}',
          textDirection: TextDirection.ltr, style: Theme.of(context).textTheme.titleLarge),
        const Text('الأداء النسبي (%) من بداية الفترة المعروضة، على الشموع المغلقة ذات التوقيت المشترك فقط.'),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in tradeSymbols.where((s) => s.code != widget.primary.code))
            FilterChip(key: Key('compare-symbol-${s.code}'),
              label: Text(s.code, textDirection: TextDirection.ltr),
              selected: _selected.contains(s.code),
              onSelected: !_valid || (!_selected.contains(s.code) && _selected.length >= 3) ||
                (s.source == TradeSource.ctrader && !widget.controller.ctraderConnected)
                ? null : (value) => _toggle(s, value)),
        ]),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Padding(padding: const EdgeInsets.all(12),
          child: Text(_error!, key: const Key('compare-error'), style: TextStyle(color: colors.error))),
        if (_selected.isEmpty) const Padding(padding: EdgeInsets.all(24),
          child: Center(child: Text('اختر حتى ثلاثة رموز للمقارنة.'))),
        if (data != null && n >= 2) ...[
          const SizedBox(height: 16),
          Text('${_date(data.timestamps[start])} — ${_date(data.timestamps[end])} UTC',
            textDirection: TextDirection.ltr, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 8),
          LayoutBuilder(builder: (_, constraints) => GestureDetector(
            key: const Key('compare-chart-gesture'),
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => setState(() => _cursor = data.closestIndex(
              d.localPosition.dx / math.max(1, constraints.maxWidth - 52), start, end)),
            onHorizontalDragUpdate: (d) => setState(() => _cursor = data.closestIndex(
              d.localPosition.dx / math.max(1, constraints.maxWidth - 52), start, end)),
            child: SizedBox(height: 280, width: double.infinity,
              child: CustomPaint(painter: _ComparisonPainter(data, start, end, at,
                colors.outlineVariant, colors.onSurface, palette))))),
          RangeSlider(key: const Key('compare-range'), values: _range,
            onChanged: (range) {
              if (range.end - range.start < 1 / (n - 1)) return;
              setState(() { _range = range; _cursor = null; });
            }),
          Text('${_date(data.timestamps[at])} UTC', textDirection: TextDirection.ltr),
          for (final (index, symbol) in data.values.keys.indexed)
            ListTile(dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.circle, color: palette[index], size: 12),
              title: Text(symbol, textDirection: TextDirection.ltr),
              trailing: Text('${data.relative(symbol, at, start).toStringAsFixed(2)}%',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: palette[index], fontWeight: FontWeight.bold))),
          Text('${end - start + 1} شمعة مشتركة · ليست مقارنة أسعار مطلقة'),
        ],
      ])),
    );
  }
}

class _ComparisonPainter extends CustomPainter {
  _ComparisonPainter(this.data, this.start, this.end, this.cursor,
    this.grid, this.ink, this.palette);
  final ChartComparison data;
  final int start, end, cursor;
  final Color grid, ink;
  final List<Color> palette;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 52;
    final height = size.height - 12;
    if (width <= 1 || height <= 1 || end <= start) return;
    var low = 0.0, high = 0.0;
    for (final symbol in data.values.keys) {
      for (var i = start; i <= end; i++) {
        final v = data.relative(symbol, i, start);
        low = math.min(low, v); high = math.max(high, v);
      }
    }
    final pad = math.max((high - low) * .08, .01);
    low -= pad; high += pad;
    double y(double v) => (high - v) / (high - low) * height;
    double x(int i) => (i - start) / (end - start) * width;
    final line = Paint()..color = grid..strokeWidth = .7;
    for (var i = 0; i <= 4; i++) {
      final value = high - (high - low) * i / 4;
      final py = y(value);
      canvas.drawLine(Offset(0, py), Offset(width, py), line);
      final text = TextPainter(text: TextSpan(text: '${value.toStringAsFixed(2)}%',
        style: TextStyle(color: ink, fontSize: 9)), textDirection: TextDirection.ltr,
        maxLines: 1)..layout(maxWidth: 51);
      text.paint(canvas, Offset(width + 2, py.clamp(0.0, height - 10).toDouble()));
      text.dispose();
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, width, height));
    canvas.drawLine(Offset(0, y(0)), Offset(width, y(0)), line);
    for (final (index, symbol) in data.values.keys.indexed) {
      final path = Path();
      for (var i = start; i <= end; i++) {
        final py = y(data.relative(symbol, i, start));
        if (i == start) { path.moveTo(x(i), py); } else { path.lineTo(x(i), py); }
      }
      canvas.drawPath(path, Paint()..color = palette[index]
        ..strokeWidth = 1.6..style = PaintingStyle.stroke);
      canvas.drawCircle(Offset(x(cursor), y(data.relative(symbol, cursor, start))),
        3, Paint()..color = palette[index]);
    }
    canvas.drawLine(Offset(x(cursor), 0), Offset(x(cursor), height), Paint()
      ..color = ink.withValues(alpha: .5)..strokeWidth = .7);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ComparisonPainter old) => old.data != data ||
    old.start != start || old.end != end || old.cursor != cursor ||
    old.grid != grid || old.ink != ink;
}
