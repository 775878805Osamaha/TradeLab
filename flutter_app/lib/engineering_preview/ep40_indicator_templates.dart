import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/secure_record_queue.dart';
import '../pine_runtime/pine_workspace.dart';
import 'preview34_indicator_controls.dart';
import 'preview34_indicator_library.dart';
import 'preview34_ui.dart';

/// Named presets are independent of symbols. They contain catalog settings
/// only. Never serialize Pine text, chart data or a strategy into this record.
final class Ep40IndicatorTemplate {
  Ep40IndicatorTemplate._(this.name, this.height, this.studies);

  static const capacity = 8;
  static const storageKey = 'tradelab-indicator-templates-v1';
  static const _invalid = FormatException('Invalid indicator template');
  final String name;
  final Preview34StudyHeight height;
  final PineWorkspaceSnapshot studies;

  static final _catalog = {
    for (final item in preview34Indicators)
      if (item.attachable) item.workspaceId: item,
  };

  static bool validName(String value) => value.isNotEmpty && value.length <= 40 &&
      value == value.trim() &&
      !RegExp(r'[\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069]').hasMatch(value);

  static PineWorkspaceScript _bind(String id, StudyPrice price, bool visible,
      Map<Object?, Object?> inputs) {
    final item = _catalog[id];
    if (item == null || inputs.length != item.inputs.length) throw _invalid;
    final parameters = <String, num>{};
    for (final field in item.inputs) {
      final value = inputs[field.name];
      if (value is! num) throw _invalid;
      parameters[field.name] = value;
    }
    try {
      final script = item.bind(parameters, price: price);
      if (visible) return script;
      return PineWorkspaceScript(id: script.id, title: script.title,
          kind: script.kind, source: script.source, inputs: script.inputs,
          enabled: false);
    } on ArgumentError {
      throw _invalid;
    }
  }

  /// Edited, renamed, legacy and unrecognised lanes are always protected.
  static bool _managed(PineWorkspaceScript lane) {
    final item = _catalog[lane.id];
    if (item == null || lane.kind != PineLaneKind.indicator ||
        lane.title != item.name) {
      return false;
    }
    final price = item.priceOf(lane.source);
    if (price == null) return false;
    try {
      _bind(lane.id, price, lane.enabled, lane.inputs);
      return true;
    } on FormatException {
      return false;
    }
  }

  static Ep40IndicatorTemplate? capture(String name, PineWorkspaceSnapshot draft,
      Preview34StudyHeight height) {
    final available = PineWorkspaceSnapshot(draft.scripts.where(_managed));
    if (available.scripts.isEmpty || !validName(name)) return null;
    return Ep40IndicatorTemplate._(name, height, available);
  }

  /// Replace managed slots only. Preserve custom lanes and strategies in
  /// relative order. Never disable a conflicting lane to stay under capacity.
  PineWorkspaceSnapshot? apply(PineWorkspaceSnapshot draft) {
    final chosen = studies.scripts;
    var index = 0;
    try {
      return PineWorkspaceSnapshot([
        for (final lane in draft.scripts)
          if (!_managed(lane)) lane else if (index < chosen.length) chosen[index++],
        ...chosen.skip(index),
      ]);
    } on ArgumentError {
      return null;
    }
  }

  static String encode(List<Ep40IndicatorTemplate> items) {
    final raw = jsonEncode({
      'v': 1,
      'items': [
        for (final template in items) {
          'name': template.name, 'height': template.height.name,
          'studies': [
            for (final lane in template.studies.scripts) {
              'id': lane.id, 'enabled': lane.enabled, 'inputs': lane.inputs,
              'price': _catalog[lane.id]!.priceOf(lane.source)!.name,
            }
          ],
        }
      ],
    });
    decode(raw);
    return raw;
  }

  static List<Ep40IndicatorTemplate> decode(String? raw) {
    if (raw == null) return const [];
    if (raw.length > 32768) throw _invalid;
    final record = jsonDecode(raw);
    if (record is! Map || record.length != 2 || record['v'] is! int ||
        record['v'] != 1 || record['items'] is! List) {
      throw _invalid;
    }
    final items = record['items'] as List;
    if (items.length > capacity) throw _invalid;
    final results = <Ep40IndicatorTemplate>[];
    final names = <String>{};
    for (final row in items) {
      if (row is! Map || row.length != 3 || row['studies'] is! List) throw _invalid;
      final name = row['name'];
      final height = Preview34StudyHeight.values.where((h) => h.name == row['height']).firstOrNull;
      final list = row['studies'] as List;
      if (height == null || name is! String || !validName(name) ||
          !names.add(name.toLowerCase()) ||
          list.isEmpty || list.length > PineWorkspaceSnapshot.maxScripts) {
        throw _invalid;
      }
      final lanes = <PineWorkspaceScript>[];
      for (final values in list) {
        if (values is! Map || values.length != 4 || values['id'] is! String ||
            values['enabled'] is! bool || values['inputs'] is! Map) {
          throw _invalid;
        }
        final price = StudyPrice.values.where((p) => p.name == values['price']).firstOrNull;
        if (price == null) throw _invalid;
        lanes.add(_bind(values['id'] as String, price, values['enabled'] as bool,
            values['inputs'] as Map));
      }
      try {
        results.add(Ep40IndicatorTemplate._(name, height, PineWorkspaceSnapshot(lanes)));
      } on ArgumentError {
        throw _invalid;
      }
    }
    return List.unmodifiable(results);
  }
}

class Ep40IndicatorTemplates extends StatefulWidget {
  const Ep40IndicatorTemplates({super.key, required this.draft,
      required this.height});

  final PineWorkspaceSnapshot draft;
  final Preview34StudyHeight height;

  @override
  State<Ep40IndicatorTemplates> createState() => _Ep40IndicatorTemplatesState();
}

class _Ep40IndicatorTemplatesState extends State<Ep40IndicatorTemplates> {
  static const _storage = FlutterSecureStorage();
  static const _key = Ep40IndicatorTemplate.storageKey;
  final _name = TextEditingController();
  late final _candidate = Ep40IndicatorTemplate.capture('draft', widget.draft, widget.height);
  List<Ep40IndicatorTemplate> _items = const [];
  bool _busy = true, _error = false;
  String? _observed;
  String _l(String ar, String en) => previewLabel(context, ar, en);
  bool get _current => mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final raw = await SecureRecordQueue.run(_key, () => _storage.read(key: _key))
          .timeout(const Duration(seconds: 3));
      final items = Ep40IndicatorTemplate.decode(raw);
      if (!mounted) return;
      _observed = raw;
      _items = items;
    } on Object {
      _error = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _replace(List<Ep40IndicatorTemplate> next) async {
    if (_error || _busy || !_current) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final raw = Ep40IndicatorTemplate.encode(next);
      await SecureRecordQueue.replace(_storage, _key, _observed, raw, () => _current);
      if (!mounted) return;
      _observed = raw;
      _items = next;
      _name.clear();
    } on Object {
      _error = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete(Ep40IndicatorTemplate item) async {
    final remove = await showDialog<bool>(context: context, builder: (dialog) =>
        AlertDialog(
          title: Text(_l('حذف القالب؟', 'Delete template?')),
          content: Text(item.name),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false),
                child: Text(_l('إلغاء', 'Cancel'))),
            TextButton(key: const Key('template-confirm-delete'),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(_l('حذف', 'Delete'))),
          ],
        ));
    if (remove == true && mounted && _items.contains(item)) {
      await _replace([..._items]..remove(item));
    }
  }

  String _summary(Ep40IndicatorTemplate template) {
    final labels = <String>[
      switch (template.height) {
        Preview34StudyHeight.compact => _l('لوحة مدمجة', 'Compact panel'),
        Preview34StudyHeight.balanced => _l('لوحة متوسطة', 'Medium panel'),
        Preview34StudyHeight.expanded => _l('لوحة موسعة', 'Expanded panel'),
      },
    ];
    for (final lane in template.studies.scripts) {
      final item = Ep40IndicatorTemplate._catalog[lane.id]!;
      final price = item.priceOf(lane.source)!;
      labels.add([
        _l(item.arabic, item.name),
        if (item.priceSelectable) _l(price.arabic, price.name),
        for (final field in item.inputs)
          '${_l(field.arabic, field.name)} ${lane.inputs[field.name]}',
        if (!lane.enabled) _l('مخفي', 'hidden'),
      ].join(' · '));
    }
    return labels.join('\n');
  }

  Widget _card(Ep40IndicatorTemplate item, int index) {
    final compatible = item.apply(widget.draft) != null;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(item.name, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(_summary(item)),
        if (!compatible)
          Text(_l('تعارض مع سكربت خاص أو تجاوز لحد مساحة العمل.',
              'Custom script conflict or workspace limit exceeded.')),
        Wrap(alignment: WrapAlignment.spaceBetween, children: [
          TextButton(key: Key('template-use-$index'),
              onPressed: !compatible || _busy || _error ? null :
                  () => Navigator.pop(context, item),
              child: Text(_l('نقل إلى المسودة', 'Load into draft'))),
          IconButton(key: Key('template-delete-$index'),
              tooltip: _l('حذف القالب', 'Delete template'),
              onPressed: _busy || _error ? null : () => _delete(item),
              icon: const Icon(Icons.delete_outline)),
        ]),
      ],
    )));
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final candidate = _candidate;
    final duplicate = _items.any((item) => item.name.toLowerCase() == name.toLowerCase());
    final full = _items.length >= Ep40IndicatorTemplate.capacity;
    final canSave = !_busy && !_error && !full && candidate != null &&
        !duplicate && Ep40IndicatorTemplate.validName(name);
    return Scaffold(
      appBar: AppBar(title: Text(_l('قوالب المؤشرات', 'Indicator templates'))),
      body: SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_l('حفظ القالب محلي وفوري. تحميله يستبدل مؤشرات المكتبة في المسودة فقط. اضغط تطبيق لتحديث الشارت. تبقى السكربتات الخاصة والاستراتيجيات دون تغيير.',
              'Saving a template is local and immediate. Loading replaces library studies in your draft. Tap Apply to update the chart. Custom scripts and strategies are preserved.')),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          if (_error)
            Text(_l('تعذّر التحقق من القوالب المحلية. أغلق الصفحة وأعد فتحها.',
                'Could not verify local templates. Reopen this page.'))
          else if (!_busy) ...[
            if (candidate == null)
              Text(_l('أضف مؤشرًا من المكتبة لحفظ قالب.',
                  'Add a library study to save a template.'))
            else if (full)
              Text(_l('حُفظت ثمانية قوالب. احذف أحدها لإضافة آخر.',
                  'Eight templates saved. Remove one to add another.'))
            else ...[
              Text(_summary(candidate), style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 10),
              TextField(key: const Key('template-name'), controller: _name,
                maxLength: 40, autocorrect: false, enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: _l('اسم القالب', 'Template name'),
                  errorText: duplicate ? _l('الاسم مستخدم', 'Name in use') :
                      name.isNotEmpty && !Ep40IndicatorTemplate.validName(name)
                          ? _l('اسم غير صالح', 'Invalid name') : null,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {})),
              FilledButton(key: const Key('template-save'),
                onPressed: !canSave ? null : () {
                  final saved = Ep40IndicatorTemplate.capture(name, widget.draft, widget.height);
                  if (saved != null) unawaited(_replace([..._items, saved]));
                }, child: Text(_l('حفظ القالب', 'Save template'))),
            ],
            const Divider(height: 32),
            Text(_l('قوالبي', 'My templates'), style: Theme.of(context).textTheme.titleMedium),
            if (_items.isEmpty) Text(_l('لا توجد قوالب محفوظة.', 'No saved templates.')),
            for (var i = 0; i < _items.length; i++) _card(_items[i], i),
          ],
        ]),
      )),
    );
  }
}
