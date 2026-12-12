import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pine_runtime/pine_workspace.dart';
import 'preview34_ui.dart';

enum Preview34IndicatorCategory { trend, momentum, volatility, volume }

final class Preview34IndicatorInput {
  const Preview34IndicatorInput(this.name, this.arabic, this.initial, this.max,
      {this.min = 1, this.integer = true});
  final String name, arabic;
  final num initial, min, max;
  final bool integer;

  num? parse(String raw) {
    final normalized = raw.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹٫]'), (m) {
      final code = m[0]!.codeUnitAt(0);
      return code == 0x66b
          ? '.'
          : (code >= 0x6f0 ? code - 0x6f0 : code - 0x660).toString();
    });
    if (!RegExp(r'^[0-9]+(?:\.[0-9]+)?$').hasMatch(normalized)) return null;
    final value =
        integer ? int.tryParse(normalized) : double.tryParse(normalized);
    return value != null && value.isFinite && value >= min && value <= max
        ? value
        : null;
  }
}

final class Preview34Indicator {
  const Preview34Indicator(
    this.id,
    this.name,
    this.arabic,
    this.category, {
    this.body,
    this.panelPlots = const [],
    this.inputs = const [],
  });
  final String id, name, arabic;
  final Preview34IndicatorCategory category;
  final String? body;

  /// Ordered native plot receipt titles for renderable study series.
  final List<String> panelPlots;
  bool get panelOnly => panelPlots.isNotEmpty;
  final List<Preview34IndicatorInput> inputs;

  String get workspaceId => 'preview_builtin_$id';
  bool get attachable => body != null;

  /// Immutable public Pine; user settings are scalar bindings, never code.
  String? get source => body == null
      ? null
      : '//@version=6\n'
          'indicator("$name", overlay=${!panelOnly})\n$body';

  /// Editing a catalog instance only changes its settings; visibility is
  /// managed separately. New instances start visible, as before.
  PineWorkspaceScript bind(Map<String, num> values,
      {PineWorkspaceScript? existing}) {
    if (!attachable ||
        (existing != null &&
            (existing.id != workspaceId ||
                existing.kind != PineLaneKind.indicator ||
                existing.source != source)) ||
        values.length != inputs.length ||
        inputs.any((spec) {
          final value = values[spec.name];
          return value == null ||
              !value.isFinite ||
              value < spec.min ||
              value > spec.max ||
              (spec.integer && value is! int);
        })) {
      throw ArgumentError('Invalid Preview indicator settings');
    }
    return PineWorkspaceScript(
      id: workspaceId,
      title: existing?.title ?? name,
      kind: PineLaneKind.indicator,
      source: source!,
      inputs: values,
      enabled: existing?.enabled ?? true,
    );
  }
}

const _length20 = Preview34IndicatorInput('Length', 'الطول', 20, 250);
const _length14 = Preview34IndicatorInput('Length', 'الطول', 14, 250);
const _smoothing = Preview34IndicatorInput('Smoothing', 'التنعيم', 14, 250);

/// Chart-ready rows are local Pine-engine candidates, not assertions of
/// TradingView equivalence. Unavailable rows never enter the price overlay.
const preview34Indicators = [
  Preview34Indicator(
      'ema', 'EMA', 'المتوسط الأسي', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.ema(close, n), "EMA", color=color.blue)\n'),
  Preview34Indicator(
      'sma', 'SMA', 'المتوسط البسيط', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.sma(close, n), "SMA", color=color.orange)\n'),
  Preview34Indicator(
      'wma', 'WMA', 'المتوسط المرجح', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.wma(close, n), "WMA", color=color.purple)\n'),
  Preview34Indicator(
      'supertrend', 'Supertrend', 'سوبر ترند', Preview34IndicatorCategory.trend,
      inputs: [
        Preview34IndicatorInput('Length', 'الطول', 10, 250),
        Preview34IndicatorInput('Factor', 'المعامل', 3.0, 20,
            min: .1, integer: false)
      ],
      body: 'n = input.int(10, "Length", minval=1, maxval=250)\n'
          'f = input.float(3.0, "Factor", minval=0.1, maxval=20.0)\n'
          '[trend, direction] = ta.supertrend(f, n)\n'
          'plot(trend, "Supertrend", color=direction < 0 ? color.green : color.red)\n'),
  Preview34Indicator('bb', 'Bollinger Bands', 'نطاقات بولينجر',
      Preview34IndicatorCategory.volatility,
      inputs: [
        _length20,
        Preview34IndicatorInput('Multiplier', 'المضاعف', 2.0, 10,
            min: .1, integer: false)
      ],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'k = input.float(2.0, "Multiplier", minval=0.1, maxval=10.0)\n'
          '[basis, upper, lower] = ta.bb(close, n, k)\n'
          'plot(basis, "Basis", color=color.blue)\n'
          'plot(upper, "Upper", color=color.red)\n'
          'plot(lower, "Lower", color=color.green)\n'),
  Preview34Indicator(
      'rsi', 'RSI', 'القوة النسبية', Preview34IndicatorCategory.momentum,
      panelPlots: ['RSI'],
      inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'plot(ta.rsi(close, n), "RSI")\n'),
  Preview34Indicator(
      'macd', 'MACD', 'ماكد', Preview34IndicatorCategory.momentum,
      panelPlots: ['MACD', 'Signal', 'Histogram'],
      body: '[macd, signal, hist] = ta.macd(close, 12, 26, 9)\n'
          'plot(macd, "MACD")\nplot(signal, "Signal")\nplot(hist, "Histogram")\n'),
  Preview34Indicator(
      'adx', 'ADX', 'قوة الاتجاه', Preview34IndicatorCategory.trend,
      panelPlots: ['ADX'],
      inputs: [_length14, _smoothing],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'a = input.int(14, "Smoothing", minval=1, maxval=250)\n'
          '[plus, minus, adx] = ta.dmi(n, a)\nplot(adx, "ADX")\n'),
  Preview34Indicator(
      'dmi', 'DMI', 'الحركة الاتجاهية', Preview34IndicatorCategory.trend,
      panelPlots: ['DI+', 'DI-', 'ADX'],
      inputs: [_length14, _smoothing],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'a = input.int(14, "Smoothing", minval=1, maxval=250)\n'
          '[plus, minus, adx] = ta.dmi(n, a)\n'
          'plot(plus, "DI+")\nplot(minus, "DI-")\nplot(adx, "ADX")\n'),
  Preview34Indicator('atr', 'ATR', 'متوسط المدى الحقيقي',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['ATR'],
      inputs: [_length14],
      body:
          'n = input.int(14, "Length", minval=1, maxval=250)\nplot(ta.atr(n), "ATR")\n'),
  Preview34Indicator('stochastic', 'Stochastic', 'ستوكاستك',
      Preview34IndicatorCategory.momentum,
      panelPlots: ['%K', '%D'],
      inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'lo = ta.lowest(low, n)\nhi = ta.highest(high, n)\n'
          'raw = hi == lo ? na : 100.0 * (close - lo) / (hi - lo)\n'
          'plot(ta.sma(raw, 3), "%K")\nplot(ta.sma(ta.sma(raw, 3), 3), "%D")\n'),
  Preview34Indicator(
      'volume', 'Volume', 'الحجم', Preview34IndicatorCategory.volume,
      panelPlots: ['Volume'], body: 'plot(volume, "Volume")\n'),
  Preview34Indicator(
      'vwap', 'VWAP', 'متوسط مرجح بالحجم', Preview34IndicatorCategory.volume),
];

class Preview34IndicatorLibrary extends StatefulWidget {
  const Preview34IndicatorLibrary(
      {super.key,
      required this.workspace,
      this.storage = const FlutterSecureStorage()});
  final PineWorkspaceSnapshot workspace;
  final FlutterSecureStorage storage;
  static const favoritesKey = 'tradelab-preview34-indicator-favorites-v1';

  @override
  State<Preview34IndicatorLibrary> createState() =>
      _Preview34IndicatorLibraryState();
}

class _Preview34IndicatorLibraryState extends State<Preview34IndicatorLibrary> {
  String _query = '';
  Preview34IndicatorCategory? _category;
  bool _onlyFavorites = false;
  Set<String> _favorites = {};
  bool _favoritesReady = false;
  bool _canPersistFavorites = false;
  Future<void> _writes = Future.value();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final stored = await widget.storage
          .read(key: Preview34IndicatorLibrary.favoritesKey)
          .timeout(const Duration(seconds: 2));
      if (!mounted) return;
      if (stored == null) {
        _canPersistFavorites = true;
      } else if (stored.length <= 1024) {
        final saved = jsonDecode(stored);
        if (saved is List) {
          final ids = preview34Indicators.map((item) => item.id).toSet();
          _favorites = saved.whereType<String>().where(ids.contains).toSet();
          _canPersistFavorites = true;
        }
      }
    } on Object {
      // Favorites remain local to this view if the saved list is unknown.
    } finally {
      if (mounted) setState(() => _favoritesReady = true);
    }
  }

  void _toggle(String id) {
    if (!_favoritesReady) return;
    setState(() {
      if (!_favorites.remove(id)) _favorites.add(id);
    });
    if (!_canPersistFavorites) return;
    final value = jsonEncode(_favorites.toList()..sort());
    _writes = _writes.then((_) async {
      try {
        await widget.storage
            .write(key: Preview34IndicatorLibrary.favoritesKey, value: value);
      } on Object {
        // A setting write cannot alter indicator execution or the workspace.
      }
    });
  }

  Future<void> _open(
      Preview34Indicator item, PineWorkspaceScript? existing) async {
    final result = await showPreviewPanel<PineWorkspaceScript>(
        context, item.name, _IndicatorSettings(item: item, existing: existing));
    if (mounted && result != null) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final current = {
      for (final script in widget.workspace.scripts) script.id: script
    };
    final query = _query.trim().toLowerCase();
    final visible = preview34Indicators.where((item) =>
        (_category == null || item.category == _category) &&
        (!_onlyFavorites || _favorites.contains(item.id)) &&
        (item.name.toLowerCase().contains(query) ||
            item.arabic.contains(query)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
        child: PreviewSearch(
          label: l('ابحث عن مؤشر', 'Search indicators'),
          onChanged: (text) => setState(() => _query = text),
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          PreviewAction(
              key: const Key('preview34-indicator-favorites'),
              label: l('المفضلة', 'Favorites'),
              showLabel: true,
              icon: _onlyFavorites ? Icons.star : Icons.star_border,
              selected: _onlyFavorites,
              onPressed: _favoritesReady
                  ? () => setState(() => _onlyFavorites = !_onlyFavorites)
                  : null),
          for (final category in <Preview34IndicatorCategory?>[
            null,
            ...Preview34IndicatorCategory.values
          ])
            PreviewAction(
                key: ValueKey(
                    'preview34-indicator-category-${category?.name ?? "all"}'),
                label: switch (category) {
                  null => l('الكل', 'All'),
                  Preview34IndicatorCategory.trend => l('الاتجاه', 'Trend'),
                  Preview34IndicatorCategory.momentum => l('الزخم', 'Momentum'),
                  Preview34IndicatorCategory.volatility =>
                    l('التذبذب', 'Volatility'),
                  Preview34IndicatorCategory.volume => l('الحجم', 'Volume'),
                },
                showLabel: true,
                selected: _category == category,
                onPressed: () => setState(() => _category = category)),
        ]),
      ),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Text(
              l('تنفيذ محلي على الشموع المغلقة؛ مطابقة TradingView غير معتمدة.',
                  'Local execution on closed candles; TradingView parity not qualified.'),
              style: TextStyle(color: p.muted, fontSize: 11))),
      if (visible.isEmpty)
        PreviewRow(title: l('لا توجد مؤشرات مطابقة', 'No matching indicators')),
      for (final item in visible)
        Builder(builder: (row) {
          final existing = current[item.workspaceId];
          final customized = existing != null &&
              (existing.source != item.source ||
                  existing.kind != PineLaneKind.indicator);
          final subtitle = !item.attachable
              ? (item.panelOnly
                  ? l('بانتظار لوحة بمقياس مستقل',
                      'Needs a separate study pane')
                  : l('مرساة الجلسة غير مؤهلة', 'Session anchor not qualified'))
              : customized
                  ? l('عُدّل الكود؛ افتحه من مكتبة السكربتات',
                      'Source edited; open from the script workspace')
                  : existing?.enabled == true
                      ? l('مضاف إلى الشارت', 'On chart')
                      : existing != null
                          ? l('محفوظ · مخفي من الشارت', 'Saved · hidden on chart')
                          : item.panelOnly
                              ? l('لوحة بمقياس مستقل عن السعر',
                                  'Independently scaled study pane')
                              : l(item.arabic, 'Price overlay');
          return PreviewRow(
            key: ValueKey('preview34-indicator-${item.id}'),
            title: item.name,
            subtitle: subtitle,
            onTap: item.attachable && !customized
                ? () => unawaited(_open(item, existing))
                : null,
            trailing: PreviewAction(
              key: ValueKey('preview34-favorite-${item.id}'),
              icon:
                  _favorites.contains(item.id) ? Icons.star : Icons.star_border,
              selected: _favorites.contains(item.id),
              label: _favorites.contains(item.id)
                  ? l('إزالة من المفضلة', 'Unfavorite')
                  : l('إضافة إلى المفضلة', 'Favorite'),
              onPressed: _favoritesReady ? () => _toggle(item.id) : null,
            ),
          );
        }),
    ]);
  }
}

class _IndicatorSettings extends StatefulWidget {
  const _IndicatorSettings({required this.item, required this.existing});
  final Preview34Indicator item;
  final PineWorkspaceScript? existing;

  @override
  State<_IndicatorSettings> createState() => _IndicatorSettingsState();
}

class _IndicatorSettingsState extends State<_IndicatorSettings> {
  late final fields = {
    for (final spec in widget.item.inputs)
      spec.name: TextEditingController(
          text:
              (widget.existing?.inputs[spec.name] ?? spec.initial).toString()),
  };
  bool _invalid = false;

  @override
  void dispose() {
    for (final field in fields.values) field.dispose();
    super.dispose();
  }

  void _submit() {
    final values = <String, num>{};
    for (final spec in widget.item.inputs) {
      final value = spec.parse(fields[spec.name]!.text);
      if (value == null) {
        setState(() => _invalid = true);
        return;
      }
      values[spec.name] = value;
    }
    Navigator.of(context).pop(
      widget.item.bind(values, existing: widget.existing),
    );
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final spec in widget.item.inputs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              key: ValueKey('preview34-indicator-input-${spec.name}'),
              controller: fields[spec.name],
              keyboardType:
                  TextInputType.numberWithOptions(decimal: !spec.integer),
              textDirection: TextDirection.ltr,
              maxLength: 8,
              decoration: InputDecoration(
                labelText: l(spec.arabic, spec.name),
                counterText: '',
                helperText: '${spec.min} – ${spec.max}',
              ),
            ),
          ),
        if (_invalid)
          Semantics(
              liveRegion: true,
              child: Text(
                l('أدخل قيمة ضمن النطاق المحدد.',
                    'Enter a value within the shown range.'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )),
        Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PreviewAction(
              key: const Key('preview34-indicator-add'),
              label: switch (widget.existing?.enabled) {
                true => l('تطبيق على الشارت', 'Apply to chart'),
                false => l('حفظ الإعدادات', 'Save settings'),
                null => l('أضف للشارت', 'Add to chart'),
              },
              showLabel: true,
              icon: Icons.add,
              selected: true,
              onPressed: _submit,
            )),
        Text(l('لا تُرسل الطلبات إلى وسيط.', 'No broker requests are sent.'),
            style: TextStyle(color: p.muted, fontSize: 11)),
      ]),
    );
  }
}
