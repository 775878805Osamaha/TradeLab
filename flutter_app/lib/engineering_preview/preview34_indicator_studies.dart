import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/secure_record_queue.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_workspace.dart';
import 'preview34_indicator_library.dart';
import 'preview34_ui.dart';

typedef Preview34StudyRow = ({int bar, List<num?> values});

Preview34Indicator? preview34ManagedStudy(PineWorkspaceScript script) {
  if (!script.enabled || script.kind != PineLaneKind.indicator) return null;
  for (final item in preview34Indicators) {
    if (item.panelOnly && item.owns(script)) {
      return item;
    }
  }
  return null;
}

final class Preview34Study {
  const Preview34Study(this.item, this.rows, {this.currentOnly = false});
  final Preview34Indicator item;
  final List<Preview34StudyRow> rows;
  final bool currentOnly;

  static Preview34StudyRow? _row(
    Preview34Indicator item,
    Object? tick,
    int bar,
  ) {
    if (tick is! Map<String, Object?> ||
        tick['bar_index'] != bar ||
        tick['confirmed'] != true ||
        tick['plots'] is! List<Object?>)
      return null;
    final plots = tick['plots'] as List<Object?>;
    final expected = item.panelPlots;
    if (expected.isEmpty ||
        expected.length > 3 ||
        plots.length != expected.length)
      return null;
    final values = <num?>[];
    for (var index = 0; index < expected.length; index++) {
      final plot = plots[index];
      if (plot is! List<Object?> ||
          plot.length != 2 ||
          plot[0] != expected[index])
        return null;
      final value = plot[1];
      if (value != null && (value is! num || !value.isFinite)) return null;
      values.add(value as num?);
    }
    return (bar: bar, values: List.unmodifiable(values));
  }

  static Preview34Study historical(
    Preview34Indicator item,
    PineWorkspaceLane lane,
    List<PineChartCandle> candles,
  ) {
    final run = lane.run;
    if (run == null ||
        lane.error != null ||
        preview34ManagedStudy(lane.script) != item ||
        candles.isEmpty ||
        run.revealed.length != candles.length) {
      return Preview34Study(item, const []);
    }
    final events = run.result.events;
    if (events.length != candles.length ||
        run.result.cursor['last_committed_open_ms'] != candles.last.openUtcMs) {
      return Preview34Study(item, const []);
    }
    final out = <Preview34StudyRow>[];
    for (
      var index = math.max(0, candles.length - 128);
      index < candles.length;
      index++
    ) {
      final candle = candles[index];
      final event = events[index];
      if (!candle.confirmed ||
          !identical(candle, run.revealed[index]) ||
          event['time'] != candle.openUtcMs ||
          event['time_close'] != candle.closeUtcMs) {
        return Preview34Study(item, const []);
      }
      final row = _row(item, event['tick'], index);
      if (row == null) return Preview34Study(item, const []);
      out.add(row);
    }
    return Preview34Study(item, List.unmodifiable(out));
  }

  static Preview34Study replay(
    Preview34Indicator item,
    PineReplayPlaybackFrame frame,
    List<PineChartCandle> candles,
  ) {
    final unavailable = Preview34Study(item, const [], currentOnly: true);
    final index = frame.cursor - 1;
    if (index < 0 ||
        index >= candles.length ||
        !candles[index].confirmed ||
        frame.frame['time_close'] != candles[index].closeUtcMs)
      return unavailable;
    final raw = frame.frame['scripts'];
    if (raw is! List || raw.length > PineWorkspaceSnapshot.maxEnabled)
      return unavailable;
    final selected = raw.whereType<List<Object?>>().where(
      (result) => result.length == 3 && result[0] == item.workspaceId,
    );
    if (selected.length != 1) return unavailable;
    final row = _row(item, selected.single[1], index);
    return row == null
        ? unavailable
        : Preview34Study(item, [row], currentOnly: true);
  }
}

List<Color> _studySeriesColors(PreviewPalette palette) => [
  palette.accent,
  const Color(0xffcf7729),
  palette.muted,
];

class Preview34StudyPane extends StatefulWidget {
  const Preview34StudyPane({
    super.key,
    required this.studies,
    this.visibilityScope,
    this.styleScope,
    this.persistStyle = true,
    this.storage = const FlutterSecureStorage(),
  });

  final List<Preview34Study> studies;

  /// Null outside the admitted chart view. This lease is for presentation
  /// only, never the stored Pine workspace, execution, or historical data.
  final int? visibilityScope;
  final ({String symbol, String interval})? styleScope;
  final bool persistStyle;
  final FlutterSecureStorage storage;

  @override
  State<Preview34StudyPane> createState() => _Preview34StudyPaneState();
}

class _Preview34StudyPaneState extends State<Preview34StudyPane> {
  static const _legacy = 'preview34.study.ink.v1';
  String? _observed;

  // A scoped record inherits v1 only when v2 is absent. Lock in this
  // direction only so a legacy edit cannot roll back an inherited style.
  Future<T> _withSnapshot<T>(String key, FlutterSecureStorage storage,
      Future<T> Function(String?) use) {
    return SecureRecordQueue.run<T>(key, () async {
      final scoped = await storage.read(key: key);
      if (scoped != null || key == _legacy) return use(scoped);
      return SecureRecordQueue.run<T>(_legacy, () async {
        return use(await storage.read(key: _legacy));
      });
    });
  }

  int _revision = 0;
  bool _readFailed = false;
  String get _key {
    final scope = widget.styleScope;
    return scope == null ? _legacy
        : 'preview34.study.ink.v2.${scope.symbol}.${scope.interval}';
  }
  static const _widths = [1.25, 2.0, 3.0];
  final _styles = <String,int>{};
  bool _saving = false;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _loaded = _restore();
  }

  late Future<void> _loaded;
  Future<void> _restore() async {
    final revision = _revision;
    final key = _key;
    try {
      final saved = await _withSnapshot<String?>(
          key, widget.storage, (raw) async => raw);
      if (!mounted || revision != _revision) return;
      final parsed = <String, int>{};
      if (saved != null) {
        for (final field in saved.split(',')) {
          final pair = field.split('=');
          if (pair.length != 2 || parsed.containsKey(pair.first) ||
              !preview34Indicators.any((i) => i.panelOnly && i.id == pair.first) ||
              !RegExp(r'^[0-8]$').hasMatch(pair.last)) {
            throw const FormatException('Unsupported study style');
          }
          parsed[pair.first] = int.parse(pair.last);
        }
      }
      setState(() {
        _observed = saved;
        _styles..clear()..addAll(parsed);
        _readFailed = false;
      });
    } catch (_) {
      // Never overwrite an unreadable store with an incomplete draft.
      if (mounted && revision == _revision) _readFailed = true;
    }
  }

  Future<void> _edit(Preview34Indicator item) async {
    final revision = _revision;
    bool current() => mounted && revision == _revision &&
        widget.studies.any((study) => study.item.id == item.id);
    await _loaded;
    if (!mounted || !current() || _saving) return;
    String l(String ar, String en) => previewLabel(context,ar,en);
    if (_readFailed && widget.persistStyle) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l('تعذر استعادة النمط','Could not restore style'))));
      _readFailed = false;
      _loaded = _restore();
      return;
    }
    var draft = _styles[item.id] ?? 0;
    final result = await showModalBottomSheet<int>(
      context:context,
      isScrollControlled:true,
      builder:(sheet)=>StatefulBuilder(builder:(ctx,update)=>SafeArea(
        child:SingleChildScrollView(padding:const EdgeInsets.all(20), child:Column(
          mainAxisSize:MainAxisSize.min, crossAxisAlignment:CrossAxisAlignment.stretch,
          children:[
            Text('${item.name} · ${l("السلسلة الأولى","Primary series")}',
                style:Theme.of(ctx).textTheme.titleMedium),
            Wrap(spacing:8,children:[
              for(final (i,name) in [l('تلقائي','Auto'),l('فيروزي','Teal'),l('بنفسجي','Violet')].indexed)
                ChoiceChip(label:Text(name),selected:draft~/3==i,
                  onSelected:(_)=>update(()=>draft=i*3+draft%3)),
            ]),
            Wrap(spacing:8,children:[
              for(final (i,width) in _widths.indexed)
                ChoiceChip(label:Text('$width px'),selected:draft%3==i,
                  onSelected:(_)=>update(()=>draft=draft~/3*3+i)),
            ]),
            FilledButton(onPressed:()=>Navigator.pop(sheet,draft),child:Text(l('حفظ','Save'))),
          ],
        )),
      )),
    );
    if (!current() || result == null || _saving) return;
    if (!widget.persistStyle) {
      setState(() => _styles[item.id] = result);
      return;
    }
    final key = _key;
    _saving = true;
    final next = {..._styles,item.id:result};
    try {
      final value = next.entries.map((e) => '${e.key}=${e.value}').join(',');
      final storage = widget.storage;
      final expected = _observed;
      await _withSnapshot<void>(key, storage, (raw) async {
        if (!current() || raw != expected) throw StateError('Style changed');
        await storage.write(key: key, value: value);
      });
      if (current()) setState(() {
        _observed = value;
        _styles[item.id] = result;
      });
    } catch (_) {
      if (!current()) return;
      _readFailed = true;
      _loaded = _restore();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content:Text(l('تعذر حفظ النمط','Could not save style'))));
    } finally {
      _saving=false;
    }
  }

  final _hidden = <String>{};

  @override
  void didUpdateWidget(covariant Preview34StudyPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.styleScope != widget.styleScope ||
        oldWidget.persistStyle != widget.persistStyle ||
        oldWidget.storage != widget.storage;
    if (changed) {
      _revision++;
      _styles.clear();
      _readFailed = false;
      _loaded = _restore();
    }
    if (changed || oldWidget.visibilityScope != widget.visibilityScope) {
      _hidden.clear();
      _selected = null;
      return;
    }
    // A removed study must not silently reclaim focus or stay invisible
    // when it is added again. Keep preferences for still-mounted lanes.
    final active = widget.studies.map((study) => study.item.id).toSet();
    _hidden.retainAll(active);
    if (!active.contains(_selected)) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    if (widget.studies.isEmpty) return const SizedBox.shrink();
    final data = widget.studies.firstWhere(
      (entry) => entry.item.id == _selected,
      orElse: () => widget.studies.first,
    );
    final valid =
        data.rows.isNotEmpty &&
        data.rows.any((r) => r.values.any((v) => v != null));
    final canToggle = widget.visibilityScope != null && !data.currentOnly;
    final hidden = canToggle && _hidden.contains(data.item.id);
    final latest = valid ? data.rows.last.values : const <num?>[];
    final style = _styles[data.item.id] ?? 0;
    final primary = [p.accent,const Color(0xff009e91),const Color(0xff9575ee)][style~/3];
    final seriesColors = _studySeriesColors(p)..first = primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final study in widget.studies)
                        PreviewAction(
                          key: ValueKey('preview34-study-select-${study.item.id}'),
                          label: study.item.name,
                          showLabel: true,
                          size: 34,
                          selected: data.item.id == study.item.id,
                          onPressed: () =>
                              setState(() => _selected = study.item.id),
                        ),
                      PreviewAction(
                        key:ValueKey('study-style-${data.item.id}'),
                        label:l('نمط المؤشر','Study style'),
                        icon:Icons.line_weight,
                        size:34,
                        onPressed:()=>_edit(data.item),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                // Keep the eye at the same touch point in both states.
                fit: canToggle ? FlexFit.tight : FlexFit.loose,
                child: hidden ? const SizedBox.shrink() : SingleChildScrollView(
                  key: const ValueKey('preview34-study-legend'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, name) in data.item.panelPlots.indexed)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 8),
                          child: Text(
                            '$name ${index < latest.length ? latest[index]?.toStringAsPrecision(6) ?? '—' : '—'}',
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            style: TextStyle(
                              color: seriesColors[index % seriesColors.length],
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (canToggle)
                PreviewAction(
                  key: ValueKey('preview34-study-visibility-${data.item.id}'),
                  label: hidden
                      ? l('إظهار: ${data.item.name}', 'Show: ${data.item.name}')
                      : l('إخفاء: ${data.item.name}', 'Hide: ${data.item.name}'),
                  icon: hidden
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  onPressed: () => setState(() {
                    if (!_hidden.remove(data.item.id)) _hidden.add(data.item.id);
                  }),
                ),
            ],
          ),
          if (hidden) const Spacer(),
          if (!hidden && !data.currentOnly && valid)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: CustomPaint(
                  key: const ValueKey('preview34-study-axis-and-series'),
                  painter: _StudyPainter(
                    data, p, primary, _widths[style%3],
                    (Theme.of(context).textTheme.bodySmall ??
                        DefaultTextStyle.of(context).style)
                        .copyWith(color: p.muted, fontSize: 10),
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 2, 10, 5),
            child: Text(
              hidden
                  ? l('مخفي من العرض فقط', 'Hidden from view only')
                  : data.currentOnly
                  ? l(
                      'آخر قيمة مؤكدة عند المؤشر فقط',
                      'Confirmed cursor value only',
                    )
                  : valid
                  ? l(
                      'آخر الشموع المغلقة · مقياس مستقل',
                      'Recent closed bars · independent scale',
                    )
                  : l(
                      'انتظار شموع كافية أو نتيجة صالحة',
                      'Waiting for valid or sufficiently warmed values',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.muted, fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }
}

/// Numeric ticks share the exact plotted domain; no price or Replay history
/// is inferred. A flat series receives one real value instead of padded ticks.
List<double> preview34StudyAxisTicks(double min, double max, double height) {
  final span = max - min;
  if (!min.isFinite ||
      !max.isFinite ||
      !span.isFinite ||
      span < 0 ||
      !height.isFinite ||
      height <= 0)
    return const [];
  if (span == 0) return [min];
  if (height < 44) return [max - span / 2];
  return [
    for (final fraction in const [.2, .5, .8]) max - span * fraction,
  ];
}

class _StudyPainter extends CustomPainter {
  const _StudyPainter(this.data, this.palette, this.primary, this.width, this.axisLabelStyle);
  final Color primary;
  final double width;
  final Preview34Study data;
  final PreviewPalette palette;
  final TextStyle axisLabelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 || size.height <= 2) return;
    final points = data.rows;
    final id = data.item.id;
    final fixed = const {'rsi', 'adx', 'dmi', 'stochastic'}.contains(id);
    final baseline = id == 'volume' || id == 'macd';
    final finite = points.expand((point) => point.values).whereType<num>();
    if (finite.isEmpty) return;
    var min = fixed || baseline ? 0.0 : finite.first.toDouble();
    var max = fixed ? 100.0 : min;
    for (final value in finite) {
      min = math.min(min, value.toDouble());
      max = math.max(max, value.toDouble());
    }
    final span = max - min;
    if (!span.isFinite) return;
    final usable = size.height - 2;
    double y(num value) =>
        span > 0 ? 1 + usable * (max - value) / span : size.height / 2;
    // Keep numerical labels and plots in separate horizontal lanes.
    // Rendering the axis is optional at narrow widths, never a reason to
    // change candle positions or compute values from another domain.
    final ticks = preview34StudyAxisTicks(min, max, size.height);
    final labels = <TextPainter>[
      if (size.width >= 112)
        for (final tick in ticks)
          TextPainter(
            text: TextSpan(
              text: tick == 0 ? '0' : tick.toStringAsPrecision(4),
              style: axisLabelStyle,
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout(maxWidth: 68),
    ];
    var gutter = 0.0;
    for (final label in labels) {
      gutter = math.max(gutter, label.width + 8);
    }
    final plotWidth = size.width - gutter;
    double x(int i) => (i + .5) * plotWidth / points.length;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final grid = Paint()..color = palette.line;
    for (var i = 0; i < ticks.length; i++) {
      final at = y(ticks[i]);
      canvas.drawLine(Offset(0, at), Offset(plotWidth, at), grid);
      if (i < labels.length) {
        final label = labels[i];
        final top = (at - label.height / 2)
            .clamp(0.0, math.max(0.0, size.height - label.height))
            .toDouble();
        label.paint(canvas, Offset(size.width - label.width, top));
        label.dispose();
      }
    }
    canvas.clipRect(Rect.fromLTWH(0, 0, plotWidth, size.height));
    final colors = _studySeriesColors(palette)..first = primary;
    for (var series = 0; series < colors.length; series++) {
      final bars = id == 'volume' || id == 'macd' && series == 2;
      final ink = Paint()
        ..color = colors[series]
        ..strokeWidth = bars
            ? math.max(series == 0 ? width / 1.25 : 1.0, plotWidth / (2 * points.length))
            : (series == 0 ? width : 1.25);
      Offset? prior;
      for (var i = 0; i < points.length; i++) {
        final values = points[i].values;
        final value = series < values.length ? values[series] : null;
        if (value == null) {
          prior = null;
          continue;
        }
        final offset = Offset(x(i), y(value));
        if (bars) {
          canvas.drawLine(Offset(offset.dx, y(0)), offset, ink);
        } else if (prior != null) {
          canvas.drawLine(prior, offset, ink);
        } else {
          canvas.drawCircle(offset, 1, ink);
        }
        prior = offset;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StudyPainter oldDelegate) =>
      oldDelegate.primary != primary || oldDelegate.width != width ||
      oldDelegate.data != data || oldDelegate.palette != palette ||
      oldDelegate.axisLabelStyle != axisLabelStyle;
}
