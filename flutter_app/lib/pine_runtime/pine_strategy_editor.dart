import 'dart:math';

import 'package:flutter/material.dart';

import 'pine_code_editor.dart';
import '../engineering_preview/preview34_ui.dart';
import 'pine_models.dart';
import 'pine_workspace.dart';

/// Opens the editor only from its opt-in owner. The caller persists and
/// evaluates the returned immutable script using its existing worker policy.
/// Null means the user left without applying changes.
Future<PineWorkspaceScript?> showPineStrategyEditor(
  BuildContext context, {
  required PineWorkspaceSnapshot workspace,
  PineWorkspaceScript? script,
  PineDiagnostic? diagnostic,
}) =>
    Navigator.of(context).push<PineWorkspaceScript>(
      MaterialPageRoute<PineWorkspaceScript>(
        fullscreenDialog: true,
        builder: (_) => _PineStrategyEditorPage(
          workspace: workspace,
          initial: script,
          diagnostic: diagnostic,
        ),
      ),
    );

/// A new local identity is opaque, valid for the existing store, and does not
/// include the strategy's name, code, instrument or a device identifier.
String allocateLocalPineScriptId(Iterable<String> occupied) {
  final existing = occupied.toSet();
  final random = Random.secure();
  for (var attempt = 0; attempt < 16; attempt++) {
    final candidate = 'pine_' +
        List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          growable: false,
        ).join();
    if (!existing.contains(candidate)) return candidate;
  }
  throw StateError('Local Pine identity allocation failed');
}

class _PineStrategyEditorPage extends StatefulWidget {
  const _PineStrategyEditorPage({
    required this.workspace,
    this.initial,
    this.diagnostic,
  });

  final PineWorkspaceSnapshot workspace;
  final PineWorkspaceScript? initial;
  final PineDiagnostic? diagnostic;

  @override
  State<_PineStrategyEditorPage> createState() =>
      _PineStrategyEditorPageState();
}

class _PineStrategyEditorPageState extends State<_PineStrategyEditorPage> {
  late final _title = TextEditingController(text: widget.initial?.title ?? '');
  late final _source = PineSourceController(text: widget.initial?.source ?? '');
  late PineLaneKind _kind = widget.initial?.kind ?? PineLaneKind.indicator;
  late bool _enabled = widget.initial?.enabled ?? true;
  late Map<String, Object> _inputs = widget.initial?.inputs ?? {};
  late PineDiagnostic? _diagnostic = widget.diagnostic;
  String? _error;

  @override
  void initState() {
    super.initState();
    _source.addListener(_clearStaleDiagnostic);
  }

  void _clearStaleDiagnostic() {
    if (_diagnostic != null && _source.text != widget.initial?.source) {
      setState(() => _diagnostic = null);
    }
  }

  Future<void> _editInputs() async {
    final result =
        await showDialog<({Map<String, Object> inputs, bool enabled})>(
      context: context,
      builder: (_) => _PineAdvancedOptions(inputs: _inputs, enabled: _enabled),
    );
    if (result != null && mounted) {
      setState(() {
        _enabled = result.enabled;
        _inputs = result.inputs;
      });
    }
  }

  // Suggest metadata only for an unmistakable, first top-level declaration.
  // The compiler still owns Pine syntax and validates the actual source.
  (PineLaneKind, String)? _declaration() {
    for (final line in _source.text.split('\n').take(128)) {
      final text = line.trim();
      if (text.isEmpty || text.startsWith('//')) continue;
      final match = RegExp(
              r"""^(indicator|strategy)\s*\(\s*(?:title\s*=\s*)?(?:"([^"\\]{1,120})"|'([^'\\]{1,120})')\s*[,)]""")
          .firstMatch(text);
      if (match == null) return null;
      return (
        match[1] == 'strategy' ? PineLaneKind.strategy : PineLaneKind.indicator,
        (match[2] ?? match[3]!).trim()
      );
    }
    return null;
  }

  void _apply() {
    final declaration = _declaration();
    final title =
        _title.text.trim().isNotEmpty ? _title.text.trim() : declaration?.$2;
    if (title == null || title.isEmpty || _source.text.trim().isEmpty) {
      setState(() => _error = 'أدخل اسم السكربت والكود قبل الحفظ.');
      return;
    }
    try {
      final result = PineWorkspaceScript(
        id: widget.initial?.id ??
            allocateLocalPineScriptId(
              widget.workspace.scripts.map((item) => item.id),
            ),
        title: title,
        kind: declaration?.$1 ?? _kind,
        source: _source.text,
        inputs: _inputs,
        enabled: _enabled,
      );
      // Check policy unchanged: script count, active scripts, source bytes,
      // and input constraints before returning an editor result.
      widget.workspace.upsert(result);
      Navigator.of(context).pop(result);
    } on ArgumentError {
      setState(
        () => _error = 'تعذّر الحفظ. تحقّق من حدود السكربتات والكود والمدخلات.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: ValueListenableBuilder(
          valueListenable: _title,
          builder: (context, value, _) => Text(
            value.text.trim().isEmpty ? 'محرر Pine' : value.text.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        centerTitle: false,
        scrolledUnderElevation: 0,
        backgroundColor: palette.surfaceContainerLow,
        actions: [
          IconButton(
            tooltip: previewLabel(context, 'مدخلات السكربت', 'Script inputs'),
            onPressed: _editInputs,
            icon: const Icon(Icons.tune),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: FilledButton(
              key: const ValueKey('pine-editor-apply'),
              onPressed: _apply,
              child: const Text('حفظ'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('pine-editor-title'),
                      controller: _title,
                      maxLength: 120,
                      decoration: const InputDecoration(
                        labelText: 'اسم السكربت',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<PineLaneKind>(
                    value: _kind,
                    items: const [
                      DropdownMenuItem(
                        value: PineLaneKind.indicator,
                        child: Text('مؤشر'),
                      ),
                      DropdownMenuItem(
                        value: PineLaneKind.strategy,
                        child: Text('محاكاة ورقية'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _kind = value);
                    },
                  ),
                ],
              ),
              if (_error case final reason?)
                Text(reason, style: TextStyle(color: palette.error)),
              const SizedBox(height: 8),
              Expanded(
                child: PineCodeEditor(
                  controller: _source,
                  diagnostic: _diagnostic,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _source.removeListener(_clearStaleDiagnostic);
    _source.dispose();
    _title.dispose();
    super.dispose();
  }
}

class _PineAdvancedOptions extends StatefulWidget {
  const _PineAdvancedOptions({required this.inputs, required this.enabled});
  final Map<String, Object> inputs;
  final bool enabled;

  @override
  State<_PineAdvancedOptions> createState() => _PineAdvancedOptionsState();
}

enum _OverrideKind { number, text, flag }

class _OverrideRow {
  _OverrideRow(String key, Object value)
      : name = TextEditingController(text: key),
        value =
            TextEditingController(text: value is bool ? '' : value.toString()),
        kind = value is bool
            ? _OverrideKind.flag
            : value is num
                ? _OverrideKind.number
                : _OverrideKind.text,
        flag = value == true;

  final TextEditingController name, value;
  _OverrideKind kind;
  bool flag;

  void dispose() {
    name.dispose();
    value.dispose();
  }
}

class _PineAdvancedOptionsState extends State<_PineAdvancedOptions> {
  late final _rows = [
    for (final entry in widget.inputs.entries)
      _OverrideRow(entry.key, entry.value)
  ];
  late bool _enabled = widget.enabled;
  String? _error;

  void _apply() {
    final result = <String, Object>{};
    for (final row in _rows) {
      final key = row.name.text;
      final Object? value = switch (row.kind) {
        _OverrideKind.flag => row.flag,
        _OverrideKind.number => num.tryParse(row.value.text.trim()),
        _OverrideKind.text => row.value.text,
      };
      if (key.trim().isEmpty ||
          result.containsKey(key) ||
          value == null ||
          (value is num && !value.isFinite)) {
        setState(() => _error = previewLabel(
            context,
            'أدخل أسماء فريدة وقيمًا صالحة.',
            'Enter unique names and valid values.'));
        return;
      }
      result[key] = value;
    }
    // Save-time validation in PineWorkspaceScript is unchanged. The engine
    // validates the declared name, value type, options and ranges when run.
    Navigator.of(context).pop((inputs: result, enabled: _enabled));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return AlertDialog(
      title: Text(l('مدخلات السكربت', 'Script inputs')),
      content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PreviewRow(
                  title: l('إظهار على الشارت', 'Show on chart'),
                  trailing: PreviewAction(
                      label:
                          _enabled ? l('مفعّل', 'On') : l('غير مفعّل', 'Off'),
                      showLabel: true,
                      selected: _enabled,
                      onPressed: () => setState(() => _enabled = !_enabled))),
              const SizedBox(height: 12),
              Text(l(
                  'استخدم اسم المدخل كما أُعلن في الكود. حذف المدخل يعيد القيمة الافتراضية.',
                  'Use the input name as declared in source. Removing an entry restores its default.')),
              for (final row in _rows)
                Padding(
                    key: ObjectKey(row),
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(children: [
                      Row(children: [
                        Expanded(
                            child: TextField(
                                controller: row.name,
                                autocorrect: false,
                                decoration: InputDecoration(
                                    labelText: l('اسم المدخل', 'Input name')))),
                        PreviewAction(
                            label: l('حذف المدخل', 'Remove override'),
                            icon: Icons.close,
                            onPressed: () {
                              setState(() => _rows.remove(row));
                              WidgetsBinding.instance
                                  .addPostFrameCallback((_) => row.dispose());
                            }),
                      ]),
                      DropdownButton<_OverrideKind>(
                          value: row.kind,
                          isExpanded: true,
                          items: [
                            DropdownMenuItem(
                                value: _OverrideKind.number,
                                child: Text(l('رقم', 'Number'))),
                            DropdownMenuItem(
                                value: _OverrideKind.text,
                                child: Text(l('نص', 'Text'))),
                            DropdownMenuItem(
                                value: _OverrideKind.flag,
                                child: Text(l('صح / خطأ', 'Boolean'))),
                          ],
                          onChanged: (kind) {
                            if (kind != null) setState(() => row.kind = kind);
                          }),
                      if (row.kind == _OverrideKind.flag)
                        PreviewAction(
                            label:
                                row.flag ? l('صح', 'True') : l('خطأ', 'False'),
                            showLabel: true,
                            selected: row.flag,
                            onPressed: () =>
                                setState(() => row.flag = !row.flag))
                      else
                        TextField(
                            controller: row.value,
                            autocorrect: false,
                            keyboardType: row.kind == _OverrideKind.number
                                ? const TextInputType.numberWithOptions(
                                    decimal: true, signed: true)
                                : TextInputType.text,
                            decoration: InputDecoration(
                                labelText: l('القيمة', 'Value'))),
                    ])),
              PreviewAction(
                  label: l('إضافة مدخل', 'Add override'),
                  icon: Icons.add,
                  showLabel: true,
                  onPressed: _rows.length < 128
                      ? () => setState(() => _rows.add(_OverrideRow('', 0)))
                      : null),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ))),
      actions: [
        PreviewAction(
            label: l('إلغاء', 'Cancel'),
            showLabel: true,
            onPressed: () => Navigator.pop(context)),
        PreviewAction(
            label: l('تم', 'Apply'), showLabel: true, onPressed: _apply),
      ],
    );
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }
}
