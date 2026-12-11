import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'pine_code_editor.dart';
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
}) => Navigator.of(context).push<PineWorkspaceScript>(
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
    final candidate =
        'pine_' +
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

  Future<void> _advanced() async {
    final result =
        await showDialog<({Map<String, Object> inputs, bool enabled})>(
          context: context,
          builder: (_) =>
              _PineAdvancedOptions(inputs: _inputs, enabled: _enabled),
        );
    if (result != null && mounted) {
      setState(() {
        _enabled = result.enabled;
        _inputs = result.inputs;
      });
    }
  }

  void _apply() {
    if (_title.text.trim().isEmpty || _source.text.trim().isEmpty) {
      setState(() => _error = 'أدخل اسم السكربت والكود قبل الحفظ.');
      return;
    }
    try {
      final result = PineWorkspaceScript(
        id:
            widget.initial?.id ??
            allocateLocalPineScriptId(
              widget.workspace.scripts.map((item) => item.id),
            ),
        title: _title.text.trim(),
        kind: _kind,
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
        title: const Text('محرر Pine'),
        actions: [
          IconButton(
            tooltip: 'الإعدادات المتقدمة',
            onPressed: _advanced,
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

class _PineAdvancedOptionsState extends State<_PineAdvancedOptions> {
  late final _inputs = TextEditingController(
    text: const JsonEncoder.withIndent('  ').convert(widget.inputs),
  );
  late bool _enabled = widget.enabled;
  String? _error;

  void _apply() {
    try {
      final decoded = jsonDecode(_inputs.text);
      if (decoded is! Map<String, Object?> ||
          decoded.length > 128 ||
          decoded.entries.any((e) {
            final value = e.value;
            return e.key.isEmpty ||
                e.key.length > 256 ||
                !(value is bool ||
                    value is num && value.isFinite ||
                    value is String && utf8.encode(value).length <= 4096);
          }))
        throw const FormatException('Invalid Pine inputs');
      Navigator.of(context)
          .pop((inputs: Map<String, Object>.from(decoded), enabled: _enabled));
    } on FormatException {
      setState(
        () => _error =
            'المدخلات غير صالحة. استخدم قيمًا رقمية أو نصية أو منطقية.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('خيارات متقدمة'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('إظهار السكربت على الشارت'),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          TextField(
            controller: _inputs,
            maxLines: 8,
            minLines: 3,
            maxLength: PineSourceController.maxSourceLength,
            textDirection: TextDirection.ltr,
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'المدخلات (JSON)',
              errorText: _error,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('إلغاء'),
      ),
      TextButton(onPressed: _apply, child: const Text('تم')),
    ],
  );

  @override
  void dispose() {
    _inputs.dispose();
    super.dispose();
  }
}
