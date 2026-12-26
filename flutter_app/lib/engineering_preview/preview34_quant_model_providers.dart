import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_ui.dart';

/// This surface checks local availability without invoking inference. Remote
/// adapters remain in the owner-managed Python lane; Flutter has no remote
/// credential storage, cost authority or arbitrary network target here.
enum QuantModelProvider {
  openai('OpenAI'),
  grok('Grok'),
  claude('Claude'),
  gemini('Gemini'),
  deepseek('DeepSeek'),
  qwen('Qwen'),
  ollama('Ollama');

  const QuantModelProvider(this.label);
  final String label;
}

/// A capability check against the same worker as Quant Desk. Success proves
/// nothing about model execution, credentials, server identity or billing.
final class QuantProviderWorkerPolicy {
  const QuantProviderWorkerPolicy._(this.admitted);
  final Set<QuantModelProvider> admitted;

  static QuantProviderWorkerPolicy decode(Map<String, dynamic> reply) {
    final rows = reply['providers'];
    if (reply.length != 5 ||
        reply['schema'] != 'tradelab.quant.provider-policy.v1' ||
        reply['inference_allowed'] != false ||
        reply['credential_inputs_allowed'] != false ||
        reply['request_token_limit'] is! int ||
        reply['request_token_limit'] != 0 ||
        rows is! Map<String, dynamic> ||
        rows.length != QuantModelProvider.values.length) {
      throw const FormatException('Invalid provider policy');
    }
    for (final provider in QuantModelProvider.values) {
      final expected = provider == QuantModelProvider.ollama
          ? 'local_unverified'
          : 'remote_disabled';
      if (rows[provider.name] != expected) {
        throw const FormatException('Invalid provider capability');
      }
    }
    return QuantProviderWorkerPolicy._(
      Set.unmodifiable(QuantModelProvider.values),
    );
  }

  static Future<QuantProviderWorkerPolicy> check() async {
    final worker = await PreviewQuantResearchTransport.launch();
    try {
      return decode(await worker.request('provider_status'));
    } finally {
      await worker.close();
    }
  }
}

enum QuantOllamaProbeStatus {
  available,
  noModels,
  unavailable,
  rejected,
  invalid,
  timeout,
}

class QuantOllamaProbeResult {
  const QuantOllamaProbeResult(
    this.status,
    this.elapsed,
    this.observedAt, {
    this.models = const [],
  });

  final QuantOllamaProbeStatus status;
  final Duration elapsed;
  final DateTime observedAt;
  final List<String> models;
}

/// Read-only discovery through the configured desktop worker only. It never
/// configures credentials, enables inference, or sends a model request.
class QuantOllamaProbe {
  const QuantOllamaProbe();

  static const int _maxModels = 128;
  static final _modelName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$');

  static List<String> parseModelIndex(String source) {
    final object = jsonDecode(source);
    if (object is! Map<String, dynamic> || object['models'] is! List) {
      throw const FormatException('Expected a model index');
    }
    final rows = object['models'] as List;
    if (rows.length > _maxModels) {
      throw const FormatException('Model index exceeds its limit');
    }
    final names = <String>{};
    for (final row in rows) {
      final name = row is Map ? row['name'] : null;
      if (name is! String ||
          _modelName.matchAsPrefix(name)?.end != name.length) {
        throw const FormatException('Invalid model ID');
      }
      names.add(name);
    }
    return List.unmodifiable(names.toList()..sort());
  }

  // Android must not probe a cleartext debug endpoint, even at loopback.
  static bool get enabled =>
      Platform.isLinux && PreviewQuantResearchTransport.enabled;

  static QuantOllamaProbeResult decode(Map<String, dynamic> reply) {
    final status = QuantOllamaProbeStatus.values.asNameMap()[reply['status']];
    final elapsed = reply['elapsed_ms'];
    final rows = reply['models'];
    if (reply.length != 5 ||
        reply['schema'] != 'tradelab.quant.ollama-index.v1' ||
        reply['inference_allowed'] != false ||
        status == null ||
        elapsed is! int ||
        elapsed < 0 ||
        elapsed > 3000 ||
        rows is! List ||
        rows.length > _maxModels ||
        ((status == QuantOllamaProbeStatus.available) != rows.isNotEmpty)) {
      throw const FormatException('Invalid worker model index');
    }
    final names = <String>{};
    for (final name in rows) {
      if (name is! String ||
          _modelName.matchAsPrefix(name)?.end != name.length ||
          !names.add(name)) {
        throw const FormatException('Invalid worker model ID');
      }
    }
    return QuantOllamaProbeResult(
      status,
      Duration(milliseconds: elapsed),
      DateTime.now().toUtc(),
      models: List.unmodifiable(names),
    );
  }

  Future<QuantOllamaProbeResult> check() async {
    final watch = Stopwatch()..start();
    try {
      if (!enabled) throw const FormatException('Worker probe unavailable');
      final worker = await PreviewQuantResearchTransport.launch();
      try {
        return decode(await worker.request('provider_ollama_index'));
      } finally {
        await worker.close();
      }
    } on Object {
      return QuantOllamaProbeResult(
        QuantOllamaProbeStatus.unavailable,
        watch.elapsed,
        DateTime.now().toUtc(),
      );
    }
  }
}

/// Durable owner-local routing intent. It grants no network or model authority.
final class QuantProviderDraft {
  const QuantProviderDraft._(
    this.model,
    this.role,
    this.plannedTokens,
    this.revision,
  );
  final String? model, role;
  final int plannedTokens, revision;
  static const roles = ['SCOUT', 'SHILL'];
  static const tokenOptions = [0, 128, 256, 512];
  // The worker can read the final signed 32-bit revision but cannot advance it.
  bool get canAdvance => revision < 0x7fffffff;

  bool _consistentAfter(QuantProviderDraft prior) =>
      revision > prior.revision ||
      (revision == prior.revision &&
          model == prior.model &&
          role == prior.role &&
          plannedTokens == prior.plannedTokens);

  static QuantProviderDraft decode(Map<String, dynamic> reply) {
    final model = reply['model'], role = reply['role'];
    final tokens = reply['planned_tokens'], revision = reply['revision'];
    if (reply.length != 8 ||
        !reply.containsKey('model') ||
        !reply.containsKey('role') ||
        reply['schema'] != 'tradelab.quant.local-provider-draft.v1' ||
        reply['provider'] != 'ollama' ||
        reply['inference_allowed'] != false ||
        reply['request_token_limit'] is! int ||
        reply['request_token_limit'] != 0 ||
        tokens is! int ||
        !tokenOptions.contains(tokens) ||
        revision is! int ||
        revision < 0 ||
        revision >= 0x80000000 ||
        (revision == 0
            ? model != null || role != null || tokens != 0
            : model is! String ||
                  QuantOllamaProbe._modelName.matchAsPrefix(model)?.end !=
                      model.length ||
                  !roles.contains(role))) {
      throw const FormatException('Invalid provider draft');
    }
    return QuantProviderDraft._(
      model as String?,
      role as String?,
      tokens,
      revision,
    );
  }

  static Future<QuantProviderDraft> worker(
    String op,
    Map<String, Object?> args,
  ) async {
    if (op != 'provider_draft_read' && op != 'provider_draft_save') {
      throw const FormatException('Invalid provider draft operation');
    }
    final client = await PreviewQuantResearchTransport.launch();
    try {
      return decode(await client.request(op, args));
    } finally {
      await client.close();
    }
  }
}

class Preview34QuantModelProviderScreen extends StatefulWidget {
  const Preview34QuantModelProviderScreen({
    super.key,
    this.checkLocal,
    this.checkWorker,
    this.requestDraft,
  });
  final Future<QuantOllamaProbeResult> Function()? checkLocal;
  final Future<QuantProviderWorkerPolicy> Function()? checkWorker;
  final Future<QuantProviderDraft> Function(String, Map<String, Object?>)?
  requestDraft;

  @override
  State<Preview34QuantModelProviderScreen> createState() =>
      _Preview34QuantModelProviderScreenState();
}

class _Preview34QuantModelProviderScreenState
    extends State<Preview34QuantModelProviderScreen> {
  static const _historyLimit = 12;
  static const _deadline = Duration(seconds: 8);
  static const _catalogLifetime = Duration(minutes: 2);
  Timer? _expiry;
  DateTime? _checkedAt;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  void _expireCatalog() {
    if (!mounted) return;
    setState(() {
      _checkedAt = null;
      _modelForInspection = null;
    });
  }

  bool get _recent {
    final stamp = _checkedAt;
    if (stamp == null) return false;
    final age = DateTime.now().toUtc().difference(stamp);
    return !age.isNegative && age < _catalogLifetime;
  }
  final _history = <QuantOllamaProbeResult>[];
  String? _modelForInspection;
  bool _checking = false;
  bool _checkingWorker = false;
  bool _workerFailed = false;
  QuantProviderWorkerPolicy? _workerPolicy;
  QuantProviderDraft? _draft;
  // Keep the last verified receipt even while a failed read or uncertain
  // save hides the editable plan. Scope is this visit to the local manager.
  QuantProviderDraft? _lastConfirmed;
  bool _draftConflict = false;
  String _draftRole = QuantProviderDraft.roles.first;
  int _draftTokens = 0;
  bool _draftPending = false, _draftFailed = false;
  bool _draftModelUnverified = false;

  Future<void> _changeDraft({required bool save}) async {
    if (_draftPending || _checking) return;
    if (save && !_recent) {
      setState(() {
        _modelForInspection = null;
        _draftModelUnverified = true;
        _history.clear();
      });
      return;
    }
    final model = _modelForInspection, revision = _draft?.revision;
    if (save &&
        (model == null ||
            revision == null ||
            _draft?.canAdvance != true ||
            _history.firstOrNull?.models.contains(model) != true))
      return;
    setState(() {
      _draftPending = true;
      _draftFailed = false;
      _draftConflict = false;
      _draftModelUnverified = false;
    });
    try {
      final reply = await (widget.requestDraft ?? QuantProviderDraft.worker)(
        save ? 'provider_draft_save' : 'provider_draft_read',
        save
            ? {
                'provider': 'ollama',
                'model': model,
                'role': _draftRole,
                'planned_tokens': _draftTokens,
                'revision': revision,
              }
            : const {},
      ).timeout(_deadline);
      if (!mounted) return;
      if (save && (reply.model != model || reply.role != _draftRole ||
          reply.plannedTokens != _draftTokens || reply.revision - 1 != revision)) {
        throw const FormatException('Mismatched draft acknowledgement');
      }
      final prior = _lastConfirmed;
      if (prior != null && !reply._consistentAfter(prior)) {
        setState(() {
          _draft = null;
          _modelForInspection = null;
          _draftConflict = true;
        });
        return;
      }
      setState(() {
        _lastConfirmed = reply;
        _draft = reply;
        _draftRole = reply.role ?? QuantProviderDraft.roles.first;
        _draftTokens = reply.plannedTokens;
      });
    } on PreviewQuantResearchError catch (error) {
      if (mounted && save && error.code == 'provider_model_unverified') {
        setState(() {
          _draftModelUnverified = true;
          _modelForInspection = null;
          _history.clear();
        });
      } else if (mounted) {
        setState(() {
          _draft = null;
          _modelForInspection = null;
          _draftFailed = true;
        });
      }
    } on Object {
      if (mounted)
        setState(() {
          _draft = null;
          _modelForInspection = null;
          _draftFailed = true;
        });
    } finally {
      if (mounted) setState(() => _draftPending = false);
    }
  }

  Widget _draftPanel(BuildContext context, String? selected) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final saved = _draft;
    return WorkbenchSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewHeading(
            title: l('خطة نماذج محلية', 'Local model plan'),
            subtitle: l(
              'إعداد محفوظ للاستشارة فقط. لا تشغيل ولا استهلاك للرموز.',
              'Saved advisory configuration only. Does not run models or spend tokens.',
            ),
          ),
          PreviewAction(
            key: const ValueKey('quant-provider-draft-read'),
            label: l('اقرأ الخطة المحفوظة', 'Load saved plan'),
            showLabel: true,
            onPressed: _draftPending || _checking ? null : () => _changeDraft(save: false),
          ),
          if (_draftModelUnverified)
            Text(
              l(
                'لم يُحفظ التغيير. افحص قائمة نماذج Ollama وأعد الاختيار.',
                'Change not saved. Check the Ollama model list and select again.',
              ),
            ),
          if (_draftFailed)
            Text(
              l(
                'لم تتغير الصلاحيات. أعد تحميل الخطة قبل الحفظ.',
                'No permissions changed. Reload the plan before saving.',
              ),
            ),
          if (_draftConflict)
            Text(
              l(
                'وصلت نسخة أقدم أو متعارضة. أعد تحميل الخطة للتحقق من النسخة المحفوظة.',
                'Older or conflicting plan received. Reload to verify the saved revision.',
              ),
              key: const ValueKey('quant-provider-draft-conflict'),
            ),
          if (saved != null) ...[
            Text(
              saved.model == null
                  ? l('لا توجد خطة محفوظة بعد.', 'No saved plan yet.')
                  : l(
                      'محفوظ: ${saved.model} · ${saved.role}',
                      'Saved: ${saved.model} · ${saved.role}',
                    ),
            ),
            Text(
              l('نسخة الخطة ${saved.revision}', 'Plan revision ${saved.revision}'),
              key: const ValueKey('quant-provider-draft-revision'),
            ),
            Text(l('حد التشغيل: 0 رمز', 'Execution limit: 0 tokens')),
            if (!saved.canAdvance)
              Text(l('بلغت الخطة حد النسخ. متاحة للقراءة فقط.',
                  'Revision limit reached. This plan is read only.')),
            if (selected != null && saved.canAdvance) ...[
              Text(l('الدور الاستشاري', 'Advisory role')),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final role in QuantProviderDraft.roles)
                    PreviewAction(
                      label: role,
                      showLabel: true,
                      selected: role == _draftRole,
                      onPressed: _draftPending
                          ? null
                          : () => setState(() => _draftRole = role),
                    ),
                ],
              ),
              Text(
                l('سقف رموز مقترح وغير مفعّل', 'Proposed token cap (inactive)'),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tokens in QuantProviderDraft.tokenOptions)
                    PreviewAction(
                      label: '$tokens',
                      showLabel: true,
                      selected: tokens == _draftTokens,
                      onPressed: _draftPending
                          ? null
                          : () => setState(() => _draftTokens = tokens),
                    ),
                ],
              ),
              PreviewAction(
                key: const ValueKey('quant-provider-draft-save'),
                label: l(
                  'احفظ الخطة دون تفعيل',
                  'Save plan without activation',
                ),
                showLabel: true,
                onPressed: _draftPending || _checking
                    ? null
                    : () => _changeDraft(save: true),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _checkWorker() async {
    if (_checkingWorker) return;
    setState(() {
      _checkingWorker = true;
      _workerFailed = false;
      _workerPolicy = null;
    });
    try {
      final outcome =
          await (widget.checkWorker ?? QuantProviderWorkerPolicy.check)().timeout(_deadline);
      if (mounted) setState(() => _workerPolicy = outcome);
    } on Object {
      if (mounted) setState(() => _workerFailed = true);
    } finally {
      if (mounted) setState(() => _checkingWorker = false);
    }
  }

  Future<void> _check() async {
    if (_checking || _draftPending) return;
    setState(() => _checking = true);
    try {
      final watch = Stopwatch()..start();
      QuantOllamaProbeResult result;
      try {
        result = await (widget.checkLocal ?? const QuantOllamaProbe().check)().timeout(_deadline);
      } on TimeoutException {
        result = QuantOllamaProbeResult(QuantOllamaProbeStatus.timeout,
            watch.elapsed, DateTime.now().toUtc());
      } on Object {
        result = QuantOllamaProbeResult(QuantOllamaProbeStatus.unavailable,
            watch.elapsed, DateTime.now().toUtc());
      }
      if (!mounted) return;
      setState(() {
        _checkedAt = result.status == QuantOllamaProbeStatus.available ? DateTime.now().toUtc() : null;
        _expiry?.cancel();
        if (_checkedAt != null) {
          _expiry = Timer(_catalogLifetime, _expireCatalog);
        }
        _history.insert(0, result);
        if (_history.length > _historyLimit) _history.removeLast();
        if (!result.models.contains(_modelForInspection)) {
          _modelForInspection = null;
        }
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String _status(BuildContext context, QuantOllamaProbeStatus status) =>
      switch (status) {
        QuantOllamaProbeStatus.available => previewLabel(
          context,
          'تم التحقق من قائمة النماذج',
          'Model list verified',
        ),
        QuantOllamaProbeStatus.noModels => previewLabel(
          context,
          'يستجيب Ollama دون نماذج مثبتة',
          'Ollama reports no models',
        ),
        QuantOllamaProbeStatus.unavailable => previewLabel(
          context,
          'تعذر الاتصال بـOllama المحلي',
          'Local Ollama unreachable',
        ),
        QuantOllamaProbeStatus.rejected => previewLabel(
          context,
          'رفض الخادم طلب الفحص',
          'Server rejected the check',
        ),
        QuantOllamaProbeStatus.invalid => previewLabel(
          context,
          'استجابة الفحص غير صالحة',
          'Invalid check response',
        ),
        QuantOllamaProbeStatus.timeout => previewLabel(
          context,
          'انتهت مهلة الفحص',
          'Check timed out',
        ),
      };

  @override
  Widget build(BuildContext context) {
    String label(String ar, String en) => previewLabel(context, ar, en);
    final latest = _history.firstOrNull;
    final current = _recent;
    final selection = current ? _modelForInspection : null;
    final localProbeReady =
        widget.checkLocal != null || QuantOllamaProbe.enabled;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 16, 6),
              child: Row(
                children: [
                  const WorkbenchBackButton(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: PreviewHeading(
                      size: PreviewHeadingSize.page,
                      title: label('مزودو النماذج', 'Model providers'),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  WorkbenchSurface(
                    highlight: true,
                    child: PreviewHeading(
                      title: label(
                        'البحث المحلي الحتمي',
                        'Deterministic research',
                      ),
                      subtitle: label(
                        'المسار الحتمي يعمل دون نموذج. هذه اللوحة لا ترسل طلبات استدلال ولا تخصم من ميزانية النماذج.',
                        'Research runs without a model. This panel sends no inference requests and consumes no model budget.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  WorkbenchSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PreviewHeading(
                          title: QuantModelProvider.ollama.label,
                          subtitle: latest == null
                              ? localProbeReady
                                    ? label(
                                        'فحص محلي على جهاز عامل البحث فقط. لم يُختبر بعد.',
                                        'Research worker host only. Not checked yet.',
                                      )
                                    : label(
                                        'الفحص متاح فقط عبر عامل البحث المحلي المهيأ على Linux.',
                                        'Discovery requires a configured local Linux research worker.',
                                      )
                              : !current && latest.status == QuantOllamaProbeStatus.available
                                  ? label('انتهت صلاحية القائمة. أعد الفحص.', 'Model list expired. Check again.')
                                  : _status(context, latest.status),
                        ),
                        const SizedBox(height: 12),
                        PreviewAction(
                          key: const ValueKey('quant-ollama-check'),
                          label: _checking
                              ? label('جارٍ الفحص', 'Checking')
                              : label('افحص قائمة النماذج', 'Check model list'),
                          showLabel: true,
                          onPressed: _checking || _draftPending || !localProbeReady
                              ? null
                              : _check,
                        ),
                        if (current && latest != null && latest.models.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          PreviewAction(
                            key: const ValueKey('quant-ollama-inspect'),
                            label: label(
                              'اعرض نموذجًا مثبتًا',
                              'Inspect an installed model',
                            ),
                            showLabel: true,
                            onPressed: _checking || _draftPending
                                ? null
                                : () => _inspect(context, latest.models),
                          ),
                          if (selection != null)
                            Text(selection, textDirection: TextDirection.ltr),
                          Text(
                            label(
                              'ظهور نموذج في القائمة لا يثبت تشغيله أو تفعيله للبحث.',
                              'Listing a model does not verify inference or enable it for research.',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  WorkbenchSurface(
                    child: PreviewHeading(
                      title: label('المزودون الخارجيون', 'External providers'),
                      subtitle: label(
                        'الموصلات متاحة لعامل Python. الاتصال والاعتماد والميزانية الخارجية غير مفعّلة في التطبيق.',
                        'Adapters exist in the Python worker. Remote connection, credentials and budget are not enabled in the app.',
                      ),
                    ),
                  ),
                  if (widget.checkWorker != null ||
                      PreviewQuantResearchTransport.enabled) ...[
                    const SizedBox(height: 12),
                    WorkbenchSurface(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PreviewHeading(
                            title: label(
                              'إعداد عامل البحث',
                              'Research worker policy',
                            ),
                            subtitle: _workerFailed
                                ? label(
                                    'تعذّر التحقق من إعداد العامل؛ لم يتغير أي تصريح.',
                                    'Worker policy unavailable; no authorization changed.',
                                  )
                                : _workerPolicy == null
                                ? label(
                                    'الفحص لا يرسل طلبًا إلى المزودين.',
                                    'Checks do not contact any model provider.',
                                  )
                                : label(
                                    'الاستدلال وإدخال الاعتماد معطلان. حد الطلب: 0 رمز.',
                                    'Inference and credential inputs disabled. Request limit: 0 tokens.',
                                  ),
                          ),
                          const SizedBox(height: 8),
                          PreviewAction(
                            key: const ValueKey('quant-provider-worker-check'),
                            label: _checkingWorker
                                ? label('جارٍ التحقق', 'Checking policy')
                                : label(
                                    'تحقق من إعداد العامل',
                                    'Check worker policy',
                                  ),
                            showLabel: true,
                            onPressed: _checkingWorker ? null : _checkWorker,
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (widget.requestDraft != null ||
                      PreviewQuantResearchTransport.enabled) ...[
                    const SizedBox(height: 12),
                    _draftPanel(context, selection),
                  ],
                  for (final provider in QuantModelProvider.values)
                    if (provider != QuantModelProvider.ollama)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: WorkbenchSurface(
                          child: PreviewHeading(
                            title: provider.label,
                            size: PreviewHeadingSize.compact,
                            subtitle:
                                _workerPolicy?.admitted.contains(provider) ==
                                    true
                                ? label(
                                    'الموصل مسجّل لدى العامل؛ الاتصال الخارجي معطّل.',
                                    'Adapter registered with worker; external connection disabled.',
                                  )
                                : label(
                                    'غير متاح داخل التطبيق',
                                    'Unavailable in app',
                                  ),
                          ),
                        ),
                      ),
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    PreviewHeading(
                      title: label('فحوص هذه الجلسة', 'Checks in this session'),
                      subtitle: label(
                        'الزمن لفحص القائمة، وليس للاستدلال.',
                        'Times measure list checks, not inference.',
                      ),
                    ),
                    for (final record in _history)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: WorkbenchSurface(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_status(context, record.status)),
                              Text(
                                label(
                                  '${record.elapsed.inMilliseconds} مللي ثانية',
                                  '${record.elapsed.inMilliseconds} ms',
                                ),
                              ),
                              WorkbenchUtcStamp(
                                record.observedAt.toIso8601String(),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _inspect(BuildContext context, List<String> models) async {
    if (!_recent || _draftPending) return;
    final result = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'النماذج المثبتة', 'Installed models'),
      Builder(
        builder: (panel) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final model in models)
                PreviewAction(
                  label: model,
                  showLabel: true,
                  onPressed: () => Navigator.of(panel).pop(model),
                ),
            ],
          );
        },
      ),
      fitContent: true,
      waitForDismissal: true,
    );
    if (!mounted ||
        !_recent || _draftPending || result == null ||
        _history.firstOrNull?.models.contains(result) != true) {
      return;
    }
    setState(() => _modelForInspection = result);
  }
}
