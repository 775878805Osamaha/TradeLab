part of 'ep40_market.dart';

/// Reuses the chart's focal transform, including its right-edge hit testing.
/// Neither the selected candle nor the visible range survives a session.
class _MarketChart extends StatefulWidget {
  const _MarketChart({
    super.key,
    required this.closed,
    required this.forming,
    required this.widthMs,
    required this.arabic,
  });
  final List<Ep40Candle> closed;
  final Ep40Candle? forming;
  final int widthMs;
  final bool arabic;
  int get count => closed.length + (forming == null ? 0 : 1);

  @override
  State<_MarketChart> createState() => _MarketChartState();
}

class _MarketChartState extends State<_MarketChart> {
  static const _latest = ChartViewport(barWidth: 8);
  final _pinch = PineWitnessHorizontalScale();
  ChartViewport _view = _latest;
  ChartViewport? _start;
  int? _selected;
  double _focus = 0;

  @override
  void didUpdateWidget(_MarketChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final prior = oldWidget.closed;
    final rows = widget.closed;
    if (_selected != null && !rows.any((r) => r.timestamp == _selected)) {
      _selected = null;
    }
    if (widget.count == oldWidget.count &&
        rows.length == prior.length &&
        (rows.isEmpty || (rows.first.timestamp == prior.first.timestamp &&
            rows.last.timestamp == prior.last.timestamp &&
            identical(rows, prior))) &&
        widget.forming?.timestamp == oldWidget.forming?.timestamp) {
      return;
    }
    // Retain the same UTC candle under the user's finger after an older
    // page arrives, the provisional bucket disappears, or a new one starts.
    _start = null;
    if (_view.scrollBars <= 0 || prior.isEmpty) return;
    final pivot = (oldWidget.count - _view.scrollBars.ceil() - 1)
        .clamp(0, prior.length - 1).toInt();
    final next = rows.indexWhere((r) => r.timestamp == prior[pivot].timestamp);
    _view = next < 0 ? _latest : _view.remapHistoricalAnchor(
      oldCount: oldWidget.count, oldIndex: pivot,
      newCount: widget.count, newIndex: next,
    );
  }

  String _tr(String en, String ar) => widget.arabic ? ar : en;

  @override
  Widget build(BuildContext context) {
    final rows = [...widget.closed, if (widget.forming != null) widget.forming!];
    final count = rows.length;
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    return LayoutBuilder(builder: (context, constraints) {
      final w = constraints.maxWidth;
      if (count == 0 || !w.isFinite || w < 24) return const SizedBox.shrink();
      final view = _view.retainHistoryAfterGeometryChange(
          plotWidth: w, candleCount: count);
      final first = (count - view.scrollBars - w / view.barWidth).floor()
          .clamp(0, count - 1).toInt();
      final last = (count - view.scrollBars).ceil().clamp(first + 1, count).toInt() - 1;
      final times = [for (final r in rows) r.timestamp];
      final selected = _selected == null ? -1 : times.indexOf(_selected!);
      final bar = selected >= first && selected <= last &&
          selected < widget.closed.length ? rows[selected] : null;
      String label(int index) =>
          PineWitnessTimeAxis.inspectionLabels(times, index).first;

      void inspect(double x) {
        final index = view.indexAt(x: x, plotWidth: w, candleCount: count);
        final id = index == null || index >= widget.closed.length
            ? null : rows[index].timestamp;
        if (_selected != id) setState(() => _selected = id);
      }

      void transform(ChartViewport base, double scale, double from, double to) {
        final next = base.pinch(scale: scale, initialFocalX: from,
            currentFocalX: to, plotWidth: w, candleCount: count,
            retainLeadingHistory: true);
        setState(() {
          // Future whitespace cannot stand in for a broker observation.
          _view = next.scrollBars < 0
              ? ChartViewport(barWidth: next.barWidth)
              : next;
          _selected = null;
        });
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (count > 1)
          Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
            IconButton(
              key: const Key('ep40-chart-zoom-out'),
              tooltip: _tr('Zoom out', 'تصغير'),
              onPressed: view.barWidth <= ChartViewport.minBarWidth ? null :
                  () => transform(view, .75, w / 2, w / 2),
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              key: const Key('ep40-chart-zoom-in'),
              tooltip: _tr('Zoom in', 'تكبير'),
              onPressed: view.barWidth >= ChartViewport.maxBarWidth ? null :
                  () => transform(view, 1.5, w / 2, w / 2),
              icon: const Icon(Icons.add),
            ),
            TextButton.icon(
              key: const Key('ep40-chart-latest'),
              onPressed: () => setState(() {
                _selected = null;
                _start = null;
                _view = _latest;
              }),
              icon: const Icon(Icons.update),
              label: Text(_tr('Latest', 'الأحدث')),
            ),
            if (last < count - 1)
              Text(_tr('History', 'سجل سابق'), key: const Key('ep40-chart-past')),
          ]),
        Semantics(
          label: _tr('Closed candles and provisional Bid',
              'الشموع المغلقة وسعر البيع المبدئي'),
          child: Listener(
            onPointerDown: (d) => _pinch.track(d.pointer, d.localPosition.dx),
            onPointerMove: (d) => _pinch.track(d.pointer, d.localPosition.dx),
            onPointerUp: (d) => _pinch.release(d.pointer),
            onPointerCancel: (d) => _pinch.release(d.pointer),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => inspect(d.localPosition.dx),
              onLongPressStart: (d) => inspect(d.localPosition.dx),
              onLongPressMoveUpdate: (d) => inspect(d.localPosition.dx),
              onScaleStart: (d) {
                _start = view;
                _focus = d.localFocalPoint.dx;
                _pinch.rebase();
                _pinch.update(d.pointerCount);
              },
              onScaleUpdate: (d) {
                final base = _start;
                if (base == null) return;
                final scale = _pinch.update(d.pointerCount,
                    trackpadScale: d.horizontalScale);
                transform(base, scale, _focus, d.localFocalPoint.dx);
              },
              onScaleEnd: (_) => _start = null,
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const ValueKey('ep40-market-chart'),
                  size: const Size(double.infinity, 162),
                  painter: _Candles(rows, widget.forming, widget.widthMs,
                      colors, view, first, last, bar),
                ),
              ),
            ),
          ),
        ),
        if (count > 1)
          Text('${label(first)}  →  ${label(last)}',
              key: const Key('ep40-chart-utc'), style: style,
              textDirection: TextDirection.ltr),
        if (bar != null) ...[
          Text(_tr('Selected closed candle', 'الشمعة المغلقة المحددة')),
          Text('${label(selected)}  O ${bar.open}  H ${bar.high}  '
              'L ${bar.low}  C ${bar.close}',
              key: const Key('ep40-chart-inspection'),
              textDirection: TextDirection.ltr),
        ],
      ]);
    });
  }
}

class _Candles extends CustomPainter {
  _Candles(this.rows, this.forming, this.widthMs, this.colors, this.view,
      this.first, this.last, this.inspected);
  final List<Ep40Candle> rows;
  final Ep40Candle? forming, inspected;
  final int widthMs, first, last;
  final ColorScheme colors;
  final ChartViewport view;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows.isEmpty || size.width < 12 || size.height < 40) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    var low = rows[first].low, high = rows[first].high;
    for (var i = first + 1; i <= last; i++) {
      low = math.min(low, rows[i].low);
      high = math.max(high, rows[i].high);
    }
    double y(double price) => high == low
        ? size.height / 2
        : 19 + (high - price) / (high - low) * (size.height - 38);
    final grid = Paint()..color = colors.outlineVariant;
    for (var i = 1; i < 4; i++) {
      final h = size.height * i / 4;
      canvas.drawLine(Offset(0, h), Offset(size.width, h), grid);
    }
    final pen = Paint()..strokeWidth = 1.2;
    final step = view.barWidth;
    for (var i = first; i <= last; i++) {
      final bar = rows[i];
      final x = view.chartX(index: i, candleCount: rows.length, plotWidth: size.width);
      if (i > 0 && rows[i - 1].timestamp + widthMs != bar.timestamp) {
        final split = x - step / 2;
        canvas.drawLine(Offset(split, 0), Offset(split, size.height),
            Paint()..color = colors.tertiary);
      }
      pen.color = bar.close >= bar.open ? colors.primary : colors.error;
      canvas.drawLine(Offset(x, y(bar.high)), Offset(x, y(bar.low)), pen);
      final top = y(math.max(bar.open, bar.close));
      final bottom = y(math.min(bar.open, bar.close));
      pen.style = identical(bar, forming) ? PaintingStyle.stroke : PaintingStyle.fill;
      canvas.drawRect(Rect.fromLTRB(x - step * .3, top, x + step * .3,
          math.max(top + 1.5, bottom)), pen);
      if (identical(bar, inspected)) {
        final mark = Paint()..color = colors.onSurface;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), mark);
        canvas.drawLine(Offset(0, y(bar.close)), Offset(size.width, y(bar.close)), mark);
        canvas.drawCircle(Offset(x, y(bar.close)), 3, mark);
      }
    }
    void price(double value, double top) {
      final label = TextPainter(
        text: TextSpan(text: value.toString(),
            style: TextStyle(color: colors.onSurface, fontSize: 11)),
        maxLines: 1, ellipsis: '…', textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      label.paint(canvas, Offset(size.width - label.width, top));
      label.dispose();
    }
    price(high, 0);
    if (high != low) price(low, size.height - 16);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Candles old) => old.view != view || old.first != first ||
      old.last != last || old.inspected != inspected || old.forming != forming ||
      old.widthMs != widthMs || old.colors != colors || old.rows != rows;
}
