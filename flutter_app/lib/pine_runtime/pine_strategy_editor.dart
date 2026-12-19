import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pine_code_editor.dart';
import 'pine_editor_diagnostic_lease.dart';
import '../engineering_preview/preview34_ui.dart';
import '../widgets/trade_design_system.dart';
import 'pine_literal_inputs.dart';
import 'pine_models.dart';
import 'pine_run_logs.dart';
import 'pine_source_files.dart';
import 'pine_workspace.dart';

/// Opens the editor only from its opt-in owner. The caller persists and
/// evaluates the returned immutable script using its existing worker policy.
/// Null means the user left without applying changes.
Future<PineWorkspaceScript?> showPineStrategyEditor(
  BuildContext context, {
  required PineWorkspaceSnapshot workspace,
  PineWorkspaceScript? script,
  PineDiagnostic? diagnostic,
  PineEditorDiagnosticLease? diagnosticLease,
  PineRunLogLease? logLease,
}) =>
    Navigator.of(context).push<PineWorkspaceScript>(
      MaterialPageRoute<PineWorkspaceScript>(
        fullscreenDialog: true,
        builder: (_) => _PineStrategyEditorPage(
          workspace: workspace,
          initial: script,
          diagnostic: diagnostic,
          diagnosticLease: diagnosticLease,
          logLease: logLease,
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

enum _PineSourceTransfer { paste, copy, openFile, createFile }

enum _PineDraftExit { save, discard }

enum _PineEditorTool { name, inputs, starters, transfer, logs }

enum _PineStarter { ema, emaCross, atrChannel, rangeBreakout }

/// Local examples, not private strategies or parity-qualified presets.
const _indicatorStarter = '//@version=6\n'
    'indicator("EMA starter", overlay=true)\n'
    'length = input.int(20, "Length", minval=1)\n'
    'plot(ta.ema(close, length), "EMA", color=color.blue)\n';
const _strategyStarter = '//@version=6\n'
    'strategy("EMA crossover demo", overlay=true)\n'
    'fast = ta.ema(close, 9)\n'
    'slow = ta.ema(close, 21)\n'
    'plot(fast, "Fast EMA", color=color.blue)\n'
    'plot(slow, "Slow EMA", color=color.red)\n'
    'if ta.crossover(fast, slow)\n'
    '    strategy.entry("Demo long", strategy.long, qty=1)\n'
    'if ta.crossunder(fast, slow)\n'
    '    strategy.close("Demo long")\n';

const _atrChannelStarter = '//@version=5\n'
    'indicator("ATR channel study", overlay=true)\n'
    'period = input.int(20, "Period", minval=1, maxval=250)\n'
    'factor = input.float(2.0, "Multiplier", minval=0.1, maxval=20.0)\n'
    'basis = ta.ema(close, period)\n'
    'spread = factor * ta.atr(period)\n'
    'plot(basis, "Basis", color=color.blue)\n'
    'plot(basis + spread, "Upper", color=color.orange)\n'
    'plot(basis - spread, "Lower", color=color.orange)\n';
const _rangeBreakoutStarter = '//@version=6\n'
    'strategy("Closed-range breakout demo", overlay=true)\n'
    'period = input.int(20, "Lookback", minval=2, maxval=250)\n'
    'upper = ta.highest(high, period)[1]\n'
    'lower = ta.lowest(low, period)[1]\n'
    'plot(upper, "Previous upper", color=color.blue)\n'
    'plot(lower, "Previous lower", color=color.orange)\n'
    'if barstate.isconfirmed and close > upper and strategy.position_size == 0\n'
    '    strategy.entry("Demo long", strategy.long, qty=1)\n'
    'if barstate.isconfirmed and close < lower and strategy.position_size > 0\n'
    '    strategy.close("Demo long")\n';

class _PineStrategyEditorPage extends StatefulWidget {
  const _PineStrategyEditorPage({
    required this.workspace,
    this.initial,
    this.diagnostic,
    this.diagnosticLease,
    this.logLease,
  });

  final PineWorkspaceSnapshot workspace;
  final PineWorkspaceScript? initial;
  final PineDiagnostic? diagnostic;
  final PineEditorDiagnosticLease? diagnosticLease;
  final PineRunLogLease? logLease;

  @override
  State<_PineStrategyEditorPage> createState() =>
      _PineStrategyEditorPageState();
}

class _PineStrategyEditorPageState extends State<_PineStrategyEditorPage> {
  late final _title = TextEditingController(text: widget.initial?.title ?? '');
  late final _source = PineSourceController(text: widget.initial?.source ?? '');
  final _nameFocus = FocusNode();
  late final _draftSignals = Listenable.merge([_title, _source]);
  bool _revealName = false;
  late PineLaneKind _kind = widget.initial?.kind ?? PineLaneKind.indicator;
  late bool _enabled = widget.initial?.enabled ?? false;
  late Map<String, Object> _inputs = widget.initial?.inputs ?? {};
  final _editedInputSites = <String, PineLiteralInput>{};
  late PineDiagnostic? _diagnostic = widget.diagnostic;
  String? _error;
  bool _transferringSource = false;
  bool _exitPanelOpen = false;

  bool get _dirty {
    final initial = widget.initial;
    return _title.text != (initial?.title ?? '') ||
        _source.text != (initial?.source ?? '') ||
        _kind != (initial?.kind ?? PineLaneKind.indicator) ||
        _enabled != (initial?.enabled ?? false) ||
        !_sameInputs(_inputs, initial?.inputs ?? const <String, Object>{});
  }

  bool _sameInputs(Map<String, Object> left, Map<String, Object> right) {
    return left.length == right.length &&
        left.entries.every((entry) {
          final old = right[entry.key];
          return old.runtimeType == entry.value.runtimeType &&
              old == entry.value;
        });
  }

  @override
  void initState() {
    super.initState();
    _source.addListener(_onDraftChanged);
    _nameFocus.addListener(_nameFocusChanged);
  }

  void _onDraftChanged() {
    final changedSource = _source.text != widget.initial?.source;
    if (changedSource) {
      widget.logLease?.retire();
      widget.diagnosticLease?.retire();
    }
    final staleDiagnostic = _diagnostic != null && changedSource;
    // The editor owns repainting each keystroke. The exit guard reads
    // live controller values and never waits for a scheduled frame.
    if (staleDiagnostic) setState(() => _diagnostic = null);
  }

  Future<void> _confirmExit() async {
    if (_exitPanelOpen || !mounted || ModalRoute.of(context)?.isCurrent != true)
      return;
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    _exitPanelOpen = true;
    try {
      final action = await showPreviewPanel<_PineDraftExit>(
        context,
        previewLabel(context, 'تعديلات غير محفوظة', 'Unsaved changes'),
        Builder(
          builder: (panel) {
            String l(String ar, String en) => previewLabel(panel, ar, en);
            return Column(
              children: [
                PreviewRow(
                  key: const ValueKey('pine-editor-draft-keep'),
                  title: l('متابعة التحرير', 'Keep editing'),
                  onTap: () => Navigator.pop(panel),
                ),
                PreviewRow(
                  key: const ValueKey('pine-editor-draft-save'),
                  title: l('حفظ وإغلاق', 'Save and close'),
                  subtitle: l(
                    'يحفظ التعديلات ويحتفظ بخيار العرض على الشارت.',
                    'Saves changes and keeps the selected chart visibility.',
                  ),
                  onTap: () => Navigator.pop(panel, _PineDraftExit.save),
                ),
                PreviewRow(
                  key: const ValueKey('pine-editor-draft-discard'),
                  title: l('تجاهل التعديلات', 'Discard edits'),
                  subtitle: l(
                    'يبقى السكربت المحفوظ دون تغيير.',
                    'The saved script stays unchanged.',
                  ),
                  onTap: () => Navigator.pop(panel, _PineDraftExit.discard),
                ),
              ],
            );
          },
        ),
      );
      if (!mounted) return;
      switch (action) {
        case _PineDraftExit.save:
          _apply();
        case _PineDraftExit.discard:
          Navigator.of(context).pop();
        case null:
          break;
      }
    } finally {
      _exitPanelOpen = false;
    }
  }

  Future<void> _editInputs() async {
    final source = _source.text;
    // A title override can affect another declaration with a computed title.
    // Keep legacy title overrides in the manual editor; guided edits target
    // precisely the site's compiler key.
    final definitions = discoverPineLiteralInputs(source)
        .where((input) =>
            !_inputs.containsKey(input.title) &&
            (!_inputs.containsKey(input.site) ||
                input.accepts(_inputs[input.site])))
        .toList(growable: false);
    final result = await showPreviewPanel<_PineInputsResult>(
      context,
      previewLabel(context, 'مدخلات السكربت', 'Script inputs'),
      _PineGuidedOptions(
        inputs: _inputs,
        definitions: definitions,
        enabled: _enabled,
      ),
    );
    if (result != null && mounted && _source.text == source) {
      final changed = !_sameInputs(_inputs, result.inputs) ||
          _enabled != result.enabled;
      if (changed) {
        widget.logLease?.retire();
        widget.diagnosticLease?.retire();
      }
      setState(() {
        if (changed) _diagnostic = null;
        _enabled = result.enabled;
        _inputs = result.inputs;
        for (final input in definitions) {
          if (_inputs.containsKey(input.site))
            _editedInputSites[input.site] = input;
        }
      });
    }
  }

  // The existing workspace stores sources by UTF-8 bytes, not graphemes.
  // Avoid allocating UTF-8 output for an already oversized clipboard value.
  bool _validTransferSource(String text) =>
      text.length <= PineSourceController.maxSourceLength &&
      !text.contains('\u0000') &&
      text.trim().isNotEmpty &&
      utf8.encode(text).length <= PineSourceController.maxSourceLength;

  Future<void> _transferSource(_PineSourceTransfer action) async {
    if (_transferringSource) return;
    final current = _source.text;
    final clipboard = action == _PineSourceTransfer.paste ||
        action == _PineSourceTransfer.copy;
    final importing = action == _PineSourceTransfer.paste ||
        action == _PineSourceTransfer.openFile;
    setState(() => _transferringSource = true);
    try {
      if (!importing) {
        if (!_validTransferSource(current)) {
          if (mounted) {
            _transferError(
              'لا يوجد كود صالح للنسخ.',
              'There is no valid source to copy.',
            );
          }
          return;
        }
        if (clipboard) {
          await Clipboard.setData(ClipboardData(text: current));
        } else if (!await const PineSourceFiles().create(current)) {
          return;
        }
        if (mounted) {
          setState(() => _error = null);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                previewLabel(
                  context,
                  clipboard
                      ? 'نُسخ الكود فقط إلى حافظة النظام.'
                      : 'حُفظ الكود فقط في ملف Pine جديد.',
                  clipboard
                      ? 'Only the source was copied to the system clipboard.'
                      : 'Only the source was saved to a new Pine file.',
                ),
              ),
            ),
          );
        }
        return;
      }
      final text = clipboard
          ? (await Clipboard.getData(Clipboard.kTextPlain))?.text
          : await const PineSourceFiles().open();
      if (!mounted || _source.text != current || (!clipboard && text == null)) {
        return;
      }
      if (text == null || !_validTransferSource(text)) {
        _transferError(
          'الحافظة فارغة أو الكود يتجاوز 64 KiB أو ليس نصًا صالحًا.',
          'The clipboard is empty, is not valid text, or exceeds 64 KiB.',
        );
        return;
      }
      if (text == current) return;
      if (current.isNotEmpty || _inputs.isNotEmpty) {
        final approved = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(
              previewLabel(dialog, 'استبدال الكود؟', 'Replace source?'),
            ),
            content: Text(
              previewLabel(
                dialog,
                'سيُستبدل نص المسودة وتُمسح تجاوزات المدخلات. لن يُحفظ شيء حتى تضغط حفظ.',
                'This replaces the draft source and clears input overrides. Nothing is saved until you press Save.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: Text(previewLabel(dialog, 'إلغاء', 'Cancel')),
              ),
              FilledButton(
                key: const ValueKey('pine-source-replace-confirm'),
                onPressed: () => Navigator.of(dialog).pop(true),
                child: Text(previewLabel(dialog, 'استبدال', 'Replace')),
              ),
            ],
          ),
        );
        if (!mounted || approved != true || _source.text != current) return;
      }
      widget.diagnosticLease?.retire();
      setState(() {
        _inputs = {};
        _editedInputSites.clear();
        _diagnostic = null;
        _error = null;
        _source.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        if (_declaration() case final declaration?) _kind = declaration.$1;
      });
    } on PlatformException catch (error) {
      if (mounted) {
        if (clipboard) {
          _transferError('تعذّر الوصول إلى حافظة النظام.',
              'Could not access the system clipboard.');
        } else {
          final message = switch (error.code) {
            'PINE_TOO_LARGE' => (
                'يتجاوز كود Pine حد 64 KiB.',
                'Pine source exceeds 64 KiB.'
              ),
            'PINE_FILE_PROTOCOL' => (
                'لم يرجع منتقي الملفات نتيجة صالحة.',
                'The file picker returned an invalid result.'
              ),
            'PINE_FILE_PERMISSION' => (
                'لم يسمح مزوّد الملفات بقراءة الملف. اختر ملفًا آخر.',
                'The document provider denied reading this file. Choose another file.'
              ),
            'PINE_EXPORT_NOT_VERIFIED' => (
                'تعذّر التحقق من الملف بعد الحفظ. قد يوجد ملف ناقص في الموقع المحدد.',
                'The new file could not be verified. An incomplete file may remain in the selected location.'
              ),
            'PINE_FILE_TYPE' => (
                'اختر اسم ملف ينتهي بـ \u2066.pine\u2069.',
                'Choose a file name ending in .pine.'
              ),
            'PINE_INVALID_SOURCE' => (
                'الملف ليس نص Pine صالحًا بترميز UTF-8.',
                'The file is not valid UTF-8 Pine text.'
              ),
            'PINE_PICKER_BUSY' => (
                'أغلق نافذة اختيار الملف الحالية أولًا.',
                'Close the current file picker first.'
              ),
            _ => (
                'تعذّر الوصول إلى ملف Pine المحدد.',
                'Could not access the selected Pine file.'
              ),
          };
          _transferError(message.$1, message.$2);
        }
      }
    } on FormatException {
      if (mounted) {
        _transferError('الملف ليس نص Pine صالحًا بترميز UTF-8.',
            'The file is not valid UTF-8 Pine text.');
      }
    } on MissingPluginException {
      if (mounted) {
        _transferError(
          clipboard
              ? 'حافظة النظام غير متاحة.'
              : 'منتقي ملفات Android غير متاح هنا.',
          clipboard
              ? 'The system clipboard is unavailable.'
              : 'The Android file picker is unavailable here.',
        );
      }
    } finally {
      if (mounted) setState(() => _transferringSource = false);
    }
  }

  void _transferError(String ar, String en) {
    setState(() => _error = previewLabel(context, ar, en));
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

  void _apply({bool run = false}) {
    final declaration = _declaration();
    final title =
        _title.text.trim().isNotEmpty ? _title.text.trim() : declaration?.$2;
    if (title == null || title.isEmpty || _source.text.trim().isEmpty) {
      _transferError('أدخل اسم السكربت والكود قبل الحفظ.',
          'Enter the script name and source before saving.');
      return;
    }
    // Never silently retarget a positional override when source edits move
    // a previously recognized declaration. Explicit manual removal repairs it.
    final oldSites = {
      for (final input
          in discoverPineLiteralInputs(widget.initial?.source ?? ''))
        input.site: input,
      ..._editedInputSites,
    };
    final newSites = {
      for (final input in discoverPineLiteralInputs(_source.text))
        input.site: input,
    };
    for (final entry in oldSites.entries) {
      if (!_inputs.containsKey(entry.key)) continue;
      final replacement = newSites[entry.key];
      if (replacement?.title != entry.value.title ||
          replacement?.kind != entry.value.kind) {
        _transferError(
          'تغيّر موضع مدخل مخصّص. راجع تجاوزه اليدوي قبل الحفظ.',
          'A customized input moved. Review its manual override before saving.',
        );
        return;
      }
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
        enabled: run || _enabled,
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

  Future<void> _sourceTransferMenu() async {
    final action = await showPreviewPanel<_PineSourceTransfer>(
      context,
      previewLabel(context, 'نقل كود Pine', 'Transfer Pine source'),
      Builder(builder: (panel) {
        Widget row(Key key, String ar, String en, _PineSourceTransfer action) =>
            PreviewRow(
                key: key,
                title: previewLabel(panel, ar, en),
                onTap: () => Navigator.pop(panel, action));
        return Column(children: [
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
            row(
                const ValueKey('pine-source-open-file'),
                'استيراد ملف \u2066.pine\u2069',
                'Import .pine file',
                _PineSourceTransfer.openFile),
            row(
                const ValueKey('pine-source-create-file'),
                'حفظ كملف \u2066.pine\u2069 جديد',
                'Save as new .pine file',
                _PineSourceTransfer.createFile),
          ],
          row(const ValueKey('pine-source-paste'), 'استيراد من الحافظة',
              'Import from clipboard', _PineSourceTransfer.paste),
          row(const ValueKey('pine-source-copy'), 'تصدير إلى الحافظة',
              'Export to clipboard', _PineSourceTransfer.copy),
        ]);
      }),
    );
    if (mounted && action != null) await _transferSource(action);
  }

  Future<void> _chooseStarter() async {
    final source = _source.text;
    final title = _title.text;
    final inputs = _inputs;
    final choice = await showPreviewPanel<_PineStarter>(
      context,
      previewLabel(context, 'قوالب البدء', 'Starter templates'),
      Builder(
        builder: (panel) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          return Column(
            children: [
              if (source.trim().isNotEmpty ||
                  title.isNotEmpty ||
                  inputs.isNotEmpty)
                PreviewRow(
                  title: l('استبدال المسودة', 'Replace draft'),
                  subtitle: l(
                    'اختيار قالب يستبدل الكود والاسم والمدخلات في المحرر فقط.',
                    'Choosing a starter replaces code, name and inputs in the editor only.',
                  ),
                ),
              PreviewRow(
                key: const ValueKey('pine-starter-indicator'),
                title: l('مؤشر EMA', 'EMA indicator'),
                subtitle: l(
                  'متوسط أسي مع مدخل للطول',
                  'EMA with an editable length',
                ),
                onTap: () => Navigator.pop(panel, _PineStarter.ema),
              ),
              PreviewRow(
                key: const ValueKey('pine-starter-strategy'),
                title: l('تقاطع EMA', 'EMA crossover'),
                subtitle: l(
                  'محاكاة ورقية، لا أوامر حقيقية',
                  'Paper simulation, no broker orders',
                ),
                onTap: () => Navigator.pop(panel, _PineStarter.emaCross),
              ),
              PreviewRow(
                key: const ValueKey('pine-starter-atr-channel'),
                title: l('قناة ATR', 'ATR channel'),
                subtitle: l(
                  'Pine v5، فترة ومضاعف قابلان للتعديل',
                  'Pine v5, editable period and multiplier',
                ),
                onTap: () => Navigator.pop(panel, _PineStarter.atrChannel),
              ),
              PreviewRow(
                key: const ValueKey('pine-starter-range-breakout'),
                title: l('اختراق نطاق سابق', 'Previous range breakout'),
                subtitle: l(
                  'Pine v6، محاكاة ورقية للشموع المغلقة',
                  'Pine v6, closed-bar paper simulation',
                ),
                onTap: () => Navigator.pop(panel, _PineStarter.rangeBreakout),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        choice == null ||
        _source.text != source ||
        _title.text != title ||
        _inputs != inputs) {
      return;
    }
    final (kind, next) = switch (choice) {
      _PineStarter.ema => (PineLaneKind.indicator, _indicatorStarter),
      _PineStarter.emaCross => (PineLaneKind.strategy, _strategyStarter),
      _PineStarter.atrChannel => (PineLaneKind.indicator, _atrChannelStarter),
      _PineStarter.rangeBreakout => (
          PineLaneKind.strategy,
          _rangeBreakoutStarter,
        ),
    };
    widget.diagnosticLease?.retire();
    setState(() {
      _inputs = {};
      _editedInputSites.clear();
      _diagnostic = null;
      _error = null;
      _kind = kind;
      _source.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _title.text = _declaration()?.$2 ?? '';
    });
  }

  Future<void> _chooseKind() async {
    final kind = await showPreviewPanel<PineLaneKind>(
      context,
      previewLabel(context, 'نوع السكربت', 'Script type'),
      Builder(
          builder: (panel) => Column(children: [
                PreviewRow(
                    title: previewLabel(panel, 'مؤشر', 'Indicator'),
                    onTap: () => Navigator.pop(panel, PineLaneKind.indicator)),
                PreviewRow(
                    title:
                        previewLabel(panel, 'محاكاة ورقية', 'Paper strategy'),
                    onTap: () => Navigator.pop(panel, PineLaneKind.strategy)),
              ])),
    );
    if (mounted && kind != null && kind != _kind) {
      widget.logLease?.retire();
      widget.diagnosticLease?.retire();
      setState(() {
        _diagnostic = null;
        _kind = kind;
      });
    }
  }

  void _nameFocusChanged() {
    if (mounted) setState(() => _revealName = false);
  }

  void _focusName() {
    if (!mounted) return;
    setState(() => _revealName = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  static final _logStrong = RegExp(r'[A-Za-z֐-ࣿ]');
  TextDirection? _logDirection(String text) {
    final first = _logStrong.firstMatch(text)?.group(0)?.codeUnitAt(0);
    if (first == null) return null;
    return first >= 0x0590 ? TextDirection.rtl : TextDirection.ltr;
  }

  Future<void> _showRunLogs() async {
    final lease = widget.logLease;
    if (lease == null || !mounted) return;
    FocusScope.of(context).unfocus();
    await showPreviewPanel<void>(
      context,
      previewLabel(context, 'سجل هذا التشغيل', 'Logs from this run'),
      ListenableBuilder(
        listenable: lease,
        builder: (panel, _) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          final tail = lease.read();
          if (tail == null) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l('سجل التشغيل غير متاح لهذا السياق.', 'Run logs are unavailable in this context.'),
                key: const ValueKey('pine-run-logs-unavailable'),
              ),
            );
          }
          if (tail.entries.isEmpty && !tail.omitted) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l('لم يكتب هذا التشغيل أي رسائل.', 'This run did not write any messages.'),
                key: const ValueKey('pine-run-logs-empty'),
              ),
            );
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (tail.omitted)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(l('يُعرض أحدث جزء من السجل فقط.', 'Only the latest part of the log is shown.')),
              ),
            for (final (index, row) in tail.entries.indexed)
              Padding(
                key: ValueKey('pine-run-log-$index'),
                padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(
                    DateTime.fromMillisecondsSinceEpoch(row.openUtcMs, isUtc: true)
                        .toIso8601String(),
                    textDirection: TextDirection.ltr,
                    style: Theme.of(panel).textTheme.labelSmall,
                  ),
                  Text(row.confirmed
                      ? l('شمعة مغلقة', 'Confirmed candle')
                      : l('تحديث غير مغلق', 'Unconfirmed update'),
                      style: Theme.of(panel).textTheme.labelSmall),
                  Text(row.text,
                      textDirection: _logDirection(row.text)),
                ]),
              ),
          ]);
        },
      ),
    );
  }

  Future<void> _editorTools() async {
    final action = await showPreviewPanel<_PineEditorTool>(
      context,
      previewLabel(context, 'أدوات المحرر', 'Editor tools'),
      Builder(builder: (panel) {
        Widget row(_PineEditorTool tool, String ar, String en) => PreviewRow(
              key: ValueKey('pine-editor-tool-${tool.name}'),
              title: previewLabel(panel, ar, en),
              onTap: () => Navigator.pop(panel, tool),
            );
        return Column(children: [
          row(_PineEditorTool.name, 'اسم السكربت', 'Script name'),
          row(_PineEditorTool.inputs, 'مدخلات السكربت', 'Script inputs'),
          row(_PineEditorTool.starters, 'قوالب البدء', 'Starter templates'),
          row(_PineEditorTool.transfer, 'نقل كود Pine', 'Transfer Pine source'),
          if (widget.logLease != null)
            row(_PineEditorTool.logs, 'سجل هذا التشغيل', 'Logs from this run'),
        ]);
      }),
    );
    if (!mounted ||
        _transferringSource ||
        ModalRoute.of(context)?.isCurrent != true) return;
    switch (action) {
      case _PineEditorTool.name:
        _focusName();
      case _PineEditorTool.inputs:
        await _editInputs();
      case _PineEditorTool.starters:
        await _chooseStarter();
      case _PineEditorTool.transfer:
        await _sourceTransferMenu();
      case _PineEditorTool.logs:
        await _showRunLogs();
      case null:
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final preview = PreviewPalette.of(context);
    final media = MediaQuery.of(context);
    final editingSpace = media.size.height - media.viewInsets.bottom;
    // Do not remove a focused name field. During code/Find IME work, recover
    // the duplicate metadata/footer without re-creating the code editor.
    final focusLayout = media.viewInsets.bottom > 0 &&
        editingSpace < 360 &&
        !_nameFocus.hasFocus &&
        !_revealName;
    final compactHeader = focusLayout ||
        media.size.width < (widget.logLease == null ? 300 : 370) ||
        (media.size.width < 380 && media.textScaler.scale(14) > 19.6);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final run = PreviewAction(
      key: const ValueKey('pine-editor-run'),
      icon: Icons.play_arrow,
      label: l('شغّل وأضف للشارت', 'Run and add to chart'),
      visibleLabel: compactHeader ? l('تشغيل', 'Run') : null,
      selected: true,
      showLabel: !focusLayout,
      onPressed: _transferringSource ? null : () => _apply(run: true),
    );
    final page = Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(52),
        child: SafeArea(
          bottom: false,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(bottom: BorderSide(color: preview.line)),
            ),
            child: Row(children: [
              PreviewAction(
                label: l('رجوع', 'Back'),
                icon: Icons.close,
                onPressed: _confirmExit,
              ),
              Expanded(
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _title,
                  builder: (context, value, _) {
                    final name = value.text.trim();
                    return PreviewHeading(
                      title: name.isEmpty ? l('محرر Pine', 'Pine Editor') : name,
                      size: PreviewHeadingSize.compact,
                    );
                  },
                ),
              ),
              if (compactHeader)
                PreviewAction(
                  key: const ValueKey('pine-editor-more'),
                  label: l('أدوات المحرر', 'Editor tools'),
                  icon: Icons.more_horiz,
                  onPressed: _transferringSource ? null : _editorTools,
                )
              else ...[
                if (widget.logLease != null)
                  PreviewAction(
                    key: const ValueKey('pine-run-logs-open'),
                    label: l('سجل هذا التشغيل', 'Logs from this run'),
                    icon: Icons.receipt_long_outlined,
                    onPressed: _transferringSource ? null : _showRunLogs,
                  ),
                PreviewAction(
                  key: const ValueKey('pine-source-transfer'),
                  label: l('نقل كود Pine', 'Transfer Pine source'),
                  icon: Icons.swap_vert,
                  onPressed: _transferringSource ? null : _sourceTransferMenu,
                ),
                PreviewAction(
                  key: const ValueKey('pine-inputs-open'),
                  label: l('مدخلات السكربت', 'Script inputs'),
                  icon: Icons.tune,
                  onPressed: _transferringSource ? null : _editInputs,
                ),
                PreviewAction(
                  key: const ValueKey('pine-editor-starters'),
                  label: l('قوالب البدء', 'Starter templates'),
                  icon: Icons.add,
                  onPressed: _transferringSource ? null : _chooseStarter,
                ),
              ],
              PreviewAction(
                key: const ValueKey('pine-editor-apply'),
                label: l('حفظ', 'Save'),
                icon: compactHeader ? Icons.save_outlined : null,
                showLabel: !compactHeader,
                onPressed: _transferringSource ? null : () => _apply(),
              ),
              if (focusLayout) run,
            ]),
          ),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(0, focusLayout ? 0 : 8, 0, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Fixed child slots preserve EditableText, IME and undo state
              // across inset changes and title focus restoration.
              if (!focusLayout)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('pine-editor-title'),
                          controller: _title,
                          focusNode: _nameFocus,
                          maxLength: 120,
                          decoration: previewFieldDecoration(
                            context,
                            label: l('اسم السكربت', 'Script name'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      PreviewAction(
                        label: _kind == PineLaneKind.indicator
                            ? l('مؤشر', 'Indicator')
                            : l('محاكاة ورقية', 'Paper strategy'),
                        icon: _kind == PineLaneKind.indicator
                            ? Icons.show_chart
                            : Icons.insights_outlined,
                        showLabel: !compactHeader,
                        flatSelection: true,
                        onPressed: _transferringSource ? null : _chooseKind,
                      ),
                    ],
                  ),
                ),
              if (_error case final reason?)
                Text(reason,
                    maxLines: focusLayout ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.error)),
              if (!focusLayout) const SizedBox(height: 8),
              Expanded(
                key: const ValueKey('pine-editor-code-slot'),
                child: PineCodeEditor(
                  controller: _source,
                  diagnostic: _diagnostic,
                  diagnosticLease: widget.diagnosticLease,
                  localizePreviewTools: true,
                  // Scaffold consumes the bottom inset before building its body.
                  compactForKeyboard: media.viewInsets.bottom > 0 &&
                      editingSpace < 400,
                ),
              ),
              if (!focusLayout)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: preview.surface,
                    border: Border(top: BorderSide(color: preview.line)),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 2, 10, 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: ListenableBuilder(
                            listenable: _draftSignals,
                            builder: (context, _) {
                              final dirty = _dirty;
                              final pristine = widget.initial == null
                                  ? l('مسودة جديدة', 'New draft')
                                  : l('بلا تعديلات', 'No changes');
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      dirty
                                          ? l('تعديلات غير محفوظة', 'Unsaved changes')
                                          : pristine,
                                      key: const ValueKey('pine-editor-draft-status'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: dirty ? palette.primary : preview.ink,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      _kind == PineLaneKind.strategy
                                          ? l('تشغيل محاكاة محلية', 'Local simulation')
                                          : l('يُضاف المؤشر إلى الشارت', 'Apply to chart'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: preview.muted, fontSize: 12),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: WorkbenchSpace.gap),
                        Flexible(child: run),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return PopScope<PineWorkspaceScript>(
      // Android Back can arrive in the same turn as an IME edit. Reading
      // a value captured by build() can discard unsaved text in that gap.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _confirmExit();
      },
      child: page,
    );
  }

  @override
  void dispose() {
    _source.removeListener(_onDraftChanged);
    _source.dispose();
    _title.dispose();
    _nameFocus.removeListener(_nameFocusChanged);
    _nameFocus.dispose();
    super.dispose();
  }
}

typedef _PineInputsResult = ({Map<String, Object> inputs, bool enabled});

class _PineGuidedOptions extends StatefulWidget {
  const _PineGuidedOptions({
    required this.inputs,
    required this.definitions,
    required this.enabled,
  });

  final Map<String, Object> inputs;
  final List<PineLiteralInput> definitions;
  final bool enabled;

  @override
  State<_PineGuidedOptions> createState() => _PineGuidedOptionsState();
}

class _PineGuidedOptionsState extends State<_PineGuidedOptions> {
  late Map<String, Object> _inputs = Map.of(widget.inputs);
  late bool _enabled = widget.enabled;
  late final _controllers = {
    for (final input in widget.definitions)
      if (input.kind != PineLiteralInputKind.flag &&
          input.kind != PineLiteralInputKind.priceSource)
        input.title: TextEditingController(
          text: (_inputs[input.site] ?? input.defaultValue).toString(),
        ),
  };
  String? _invalidTitle;

  void _finish() {
    final result = Map<String, Object>.of(_inputs);
    for (final input in widget.definitions) {
      if (!result.containsKey(input.site) ||
          input.kind == PineLiteralInputKind.flag ||
          input.kind == PineLiteralInputKind.priceSource) {
        continue;
      }
      final parsed = input.parseField(_controllers[input.title]!.text);
      if (parsed == null ||
          (parsed is String && utf8.encode(parsed).length > 4096)) {
        setState(() => _invalidTitle = input.title);
        return;
      }
      result[input.site] = parsed;
    }
    Navigator.pop(context, (inputs: result, enabled: _enabled));
  }

  Future<void> _advanced() async {
    final edited = Map<String, Object>.of(_inputs);
    for (final input in widget.definitions) {
      final field = _controllers[input.title];
      if (edited.containsKey(input.site) && field != null) {
        final parsed = input.parseField(field.text);
        if (parsed == null) {
          setState(() => _invalidTitle = input.title);
          return;
        }
        edited[input.site] = parsed;
      }
    }
    final result = await showDialog<_PineInputsResult>(
      context: context,
      builder: (_) => _PineAdvancedOptions(inputs: edited, enabled: _enabled),
    );
    if (!mounted || result == null) return;
    // The advanced route already validated its explicit edits. Return these
    // directly, including site keys; never rebind them to newly guessed names.
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewRow(
            title: l('إظهار على الشارت', 'Show on chart'),
            trailing: PreviewAction(
              label: _enabled ? l('مفعّل', 'On') : l('غير مفعّل', 'Off'),
              showLabel: true,
              selected: _enabled,
              onPressed: () => setState(() => _enabled = !_enabled),
            ),
          ),
          for (final input in widget.definitions) _input(input),
          if (widget.definitions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                l(
                  'لا توجد مدخلات حرفية بسيطة قابلة للتحرير هنا.',
                  'No simple literal inputs were recognized here.',
                ),
              ),
            ),
          PreviewRow(
            title: l('تحرير يدوي متقدم', 'Advanced manual overrides'),
            subtitle: l(
              'للعبارات المركبة والمدخلات الأخرى',
              'For complex declarations and other inputs',
            ),
            onTap: _advanced,
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PreviewAction(
              key: const ValueKey('pine-guided-inputs-apply'),
              label: l('تم', 'Apply'),
              showLabel: true,
              onPressed: _finish,
            ),
          ),
        ],
      ),
    );
  }

  Widget _input(PineLiteralInput input) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final active = _inputs.containsKey(input.site);
    final flag = input.kind == PineLiteralInputKind.flag;
    final priceSource = input.kind == PineLiteralInputKind.priceSource;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PreviewRow(
          title: input.title,
          subtitle: active
              ? l('قيمة مخصّصة', 'Override')
              : l('القيمة الافتراضية', 'Default: ${input.defaultValue}'),
          trailing: PreviewAction(
            key: ValueKey(('pine-input-override', input.title)),
            label: active
                ? l('استخدام الافتراضي', 'Use default')
                : l('تعديل', 'Edit'),
            showLabel: true,
            onPressed: active || _inputs.length < 128
                ? () => setState(() {
                      _invalidTitle = null;
                      if (active) {
                        _inputs.remove(input.site);
                        _controllers[input.title]?.text =
                            input.defaultValue.toString();
                      } else {
                        _inputs[input.site] = input.defaultValue;
                      }
                    })
                : null,
          ),
        ),
        if (active && flag)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PreviewAction(
              key: ValueKey(('pine-input-value', input.title)),
              label: _inputs[input.site] == true
                  ? l('صح', 'True')
                  : l('خطأ', 'False'),
              showLabel: true,
              selected: _inputs[input.site] == true,
              onPressed: () => setState(
                () => _inputs[input.site] = _inputs[input.site] != true,
              ),
            ),
          ),
        if (active && priceSource)
          Semantics(
            label: l('اختر مصدر السعر', 'Choose a price source'),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final field in pinePriceInputChoices)
                  SizedBox(
                    width: 66,
                    child: PreviewAction(
                      key: ValueKey(('pine-input-price-source', input.title, field)),
                      label: field,
                      showLabel: true,
                      flatSelection: true,
                      tabIndicator: true,
                      selected: _inputs[input.site] == field,
                      onPressed: () => setState(() => _inputs[input.site] = field),
                    ),
                  ),
              ],
            ),
          ),
        if (active && !flag && !priceSource)
          TextField(
            key: ValueKey(('pine-input-value', input.title)),
            controller: _controllers[input.title],
            keyboardType: input.kind == PineLiteralInputKind.text
                ? TextInputType.text
                : TextInputType.numberWithOptions(
                    signed: true,
                    decimal: input.kind == PineLiteralInputKind.decimal,
                  ),
            maxLength: input.kind == PineLiteralInputKind.text ? 4096 : 80,
            autocorrect: false,
            decoration: InputDecoration(
              counterText: '',
              labelText: input.title,
              errorText: _invalidTitle == input.title
                  ? l(
                      'أدخل قيمة صالحة من النوع المُعلن.',
                      'Enter a valid value of the declared type.',
                    )
                  : null,
            ),
            onChanged: (_) {
              if (_invalidTitle == input.title)
                setState(() => _invalidTitle = null);
            },
          ),
      ],
    );
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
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
