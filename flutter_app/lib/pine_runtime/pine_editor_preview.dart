import 'package:flutter/material.dart';

import 'pine_runtime.dart';

/// Isolated Pine editor preview. No route or chart is registered automatically.
/// Mount only with trusted local engine resources and caller-supplied candles.
class PineEditorPreview extends StatefulWidget {
  const PineEditorPreview({
    super.key,
    required this.service,
    required this.source,
    required this.symbol,
    required this.timeframe,
    required this.bars,
    this.feeds = const [],
  });

  final PineRuntimeService service;
  final String source, symbol, timeframe;
  final List<PineBar> bars;
  final List<PineFeed> feeds;

  @override
  State<PineEditorPreview> createState() => _PineEditorPreviewState();
}

class _PineEditorPreviewState extends State<PineEditorPreview> {
  late final _text = TextEditingController(text: widget.source);
  late PinePreviewController _preview;
  PineMode _mode = PineMode.historical;
  PineResult? _result;
  String? _diagnostic;
  bool _pending = false;
  int _generation = 0;
  int _cursor = 1;

  @override
  void initState() {
    super.initState();
    _preview = PinePreviewController(widget.service, widget.source);
  }

  @override
  void didUpdateWidget(covariant PineEditorPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A changed market frame or service invalidates pending publication.
    if (!identical(widget.bars, oldWidget.bars) ||
        !identical(widget.feeds, oldWidget.feeds) ||
        widget.symbol != oldWidget.symbol ||
        widget.timeframe != oldWidget.timeframe ||
        widget.source != oldWidget.source ||
        widget.service != oldWidget.service) {
      _preview.close();
      if (widget.source != oldWidget.source) _text.text = widget.source;
      _preview = PinePreviewController(widget.service, _text.text);
      _reset();
    }
  }

  void _reset() {
    _generation++;
    _pending = false;
    _result = null;
    _diagnostic = null;
  }

  Future<void> _run() async {
    final generation = ++_generation;
    setState(() {
      _pending = true;
      _result = null;
      _diagnostic = null;
    });
    try {
      _preview.setSource(_text.text);
      final edge = _mode == PineMode.replay
          ? _cursor.clamp(1, widget.bars.length).toInt()
          : null;
      final count = edge ?? widget.bars.length;
      final result = await _preview.evaluate(
        symbol: widget.symbol,
        timeframe: widget.timeframe,
        supplied: widget.bars,
        feeds: widget.feeds,
        mode: _mode,
        cursorExclusive: edge,
        response: count > 256
            ? PineResponseMode.summary
            : PineResponseMode.events,
      );
      if (mounted && generation == _generation) {
        setState(() => _result = result);
      }
    } on PineCancelled {
      // The replacement generation owns UI publication.
    } catch (error) {
      if (mounted && generation == _generation) {
        final location = error is PineDiagnostic && error.line != null
            ? ' (${error.line}:${error.column ?? 0})'
            : '';
        setState(() => _diagnostic = '$error$location');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _pending = false);
      }
    }
  }

  void _invalidate() {
    _preview.close();
    _preview = PinePreviewController(widget.service, _text.text);
    _reset();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.bars.length;
    final cursor = count == 0 ? 1 : _cursor.clamp(1, count);
    final result = _result;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('معاينة Pine المحلية'),
        TextField(
          key: const ValueKey('pine-preview-editor'),
          controller: _text,
          maxLength: 65536,
          minLines: 4,
          maxLines: 12,
          textDirection: TextDirection.ltr,
          onChanged: (_) => setState(_invalidate),
          decoration: const InputDecoration(labelText: 'Pine Script'),
        ),
        DropdownButton<PineMode>(
          value: _mode,
          items: const [
            DropdownMenuItem(value: PineMode.historical, child: Text('تاريخي')),
            DropdownMenuItem(
              value: PineMode.replay,
              child: Text('إعادة التشغيل'),
            ),
            DropdownMenuItem(
              value: PineMode.realtime,
              child: Text('تحديثات سعرية'),
            ),
          ],
          onChanged: (mode) => setState(() {
            _mode = mode ?? _mode;
            _invalidate();
          }),
        ),
        if (_mode == PineMode.replay && count > 1)
          Slider(
            min: 1,
            max: count.toDouble(),
            divisions: count <= 129 ? count - 1 : null,
            value: cursor.toDouble(),
            label: 'شمعة $cursor',
            onChanged: (value) => setState(() {
              _cursor = value.round();
              _invalidate();
            }),
          ),
        FilledButton(
          onPressed: _pending || count == 0 ? null : _run,
          child: const Text('تشغيل محلي'),
        ),
        if (_pending)
          OutlinedButton(
            onPressed: () => setState(_invalidate),
            child: const Text('إلغاء'),
          ),
        if (_diagnostic case final diagnostic?) SelectableText(diagnostic),
        if (result != null) PinePreviewOutput(result: result),
      ],
    );
  }

  @override
  void dispose() {
    _preview.close();
    _text.dispose();
    super.dispose();
  }
}

/// An inspector, not a renderer for the production chart.
class PinePreviewOutput extends StatelessWidget {
  const PinePreviewOutput({super.key, required this.result});
  final PineResult result;

  @override
  Widget build(BuildContext context) {
    final events = result.events;
    final last = events.isEmpty ? null : events.last;
    final tick = last?['tick'];
    final plots = tick is Map<String, Object?> ? tick['plots'] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('التحديثات: ${result.cursor['updates']}'),
        SelectableText('SHA-256: ${result.outputSha256}'),
        if (last != null && last['strategy'] != null)
          const Text('نتائج المحاكي الورقي'),
        if (plots is List<Object?> && plots.isNotEmpty)
          SelectableText('القيم: $plots'),
        Text('الرسومات الظاهرة: ${result.drawings.visible.length}'),
        for (final drawing in result.drawings.visible.take(12))
          SelectableText(
            '${drawing.kind} · ${drawing.xloc ?? "-"} · ${drawing.values}',
          ),
      ],
    );
  }
}
