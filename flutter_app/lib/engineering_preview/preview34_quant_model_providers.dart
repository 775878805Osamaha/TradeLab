import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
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

enum QuantOllamaProbeStatus {
  available,
  noModels,
  unavailable,
  rejected,
  invalid,
  timeout,
}

class QuantOllamaProbeResult {
  const QuantOllamaProbeResult(this.status, this.elapsed, this.observedAt,
      {this.models = const []});

  final QuantOllamaProbeStatus status;
  final Duration elapsed;
  final DateTime observedAt;
  final List<String> models;
}

/// Bounded, read-only probe of the same fixed host/port as the Python
/// Ollama adapter. GET /api/tags never generates a completion.
class QuantOllamaProbe {
  const QuantOllamaProbe();

  static const int _maxBytes = 65536;
  static const int _maxModels = 128;
  static const _deadline = Duration(seconds: 3);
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

  Future<QuantOllamaProbeResult> check() async {
    final watch = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = _deadline
      ..findProxy = (_) => 'DIRECT';
    QuantOllamaProbeResult result(QuantOllamaProbeStatus status,
            {List<String> models = const []}) =>
        QuantOllamaProbeResult(status, watch.elapsed, DateTime.now().toUtc(),
            models: models);
    try {
      return await (() async {
        final request = await client.getUrl(Uri(
            scheme: 'http', host: '127.0.0.1', port: 11434, path: '/api/tags'));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          return result(QuantOllamaProbeStatus.rejected);
        }
        if (response.contentLength > _maxBytes) {
          return result(QuantOllamaProbeStatus.invalid);
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > _maxBytes) {
            return result(QuantOllamaProbeStatus.invalid);
          }
          bytes.addAll(chunk);
        }
        final models = parseModelIndex(utf8.decode(bytes));
        return result(
            models.isEmpty
                ? QuantOllamaProbeStatus.noModels
                : QuantOllamaProbeStatus.available,
            models: models);
      })()
          .timeout(_deadline);
    } on TimeoutException {
      return result(QuantOllamaProbeStatus.timeout);
    } on FormatException {
      return result(QuantOllamaProbeStatus.invalid);
    } on Exception {
      return result(QuantOllamaProbeStatus.unavailable);
    } finally {
      client.close(force: true);
    }
  }
}

class Preview34QuantModelProviderScreen extends StatefulWidget {
  const Preview34QuantModelProviderScreen({super.key, this.checkLocal});
  final Future<QuantOllamaProbeResult> Function()? checkLocal;

  @override
  State<Preview34QuantModelProviderScreen> createState() =>
      _Preview34QuantModelProviderScreenState();
}

class _Preview34QuantModelProviderScreenState
    extends State<Preview34QuantModelProviderScreen> {
  static const _historyLimit = 12;
  final _history = <QuantOllamaProbeResult>[];
  String? _modelForInspection;
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final result =
          await (widget.checkLocal ?? const QuantOllamaProbe().check)();
      if (!mounted) return;
      setState(() {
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
            context, 'تم التحقق من قائمة النماذج', 'Model list verified'),
        QuantOllamaProbeStatus.noModels => previewLabel(context,
            'يستجيب Ollama دون نماذج مثبتة', 'Ollama reports no models'),
        QuantOllamaProbeStatus.unavailable => previewLabel(context,
            'تعذر الاتصال بـOllama المحلي', 'Local Ollama unreachable'),
        QuantOllamaProbeStatus.rejected => previewLabel(
            context, 'رفض الخادم طلب الفحص', 'Server rejected the check'),
        QuantOllamaProbeStatus.invalid => previewLabel(
            context, 'استجابة الفحص غير صالحة', 'Invalid check response'),
        QuantOllamaProbeStatus.timeout =>
          previewLabel(context, 'انتهت مهلة الفحص', 'Check timed out'),
      };

  @override
  Widget build(BuildContext context) {
    String label(String ar, String en) => previewLabel(context, ar, en);
    final latest = _history.firstOrNull;
    final selection = _modelForInspection;
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 16, 6),
            child: Row(children: [
              const WorkbenchBackButton(),
              const SizedBox(width: 8),
              Expanded(
                child: PreviewHeading(
                  size: PreviewHeadingSize.page,
                  title: label('مزودو النماذج', 'Model providers'),
                ),
              ),
            ]),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                WorkbenchSurface(
                  highlight: true,
                  child: PreviewHeading(
                    title:
                        label('البحث المحلي الحتمي', 'Deterministic research'),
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
                            ? label(
                                'فحص محلي على هذا الجهاز فقط. لم يُختبر بعد.',
                                'This device only. Not checked yet.')
                            : _status(context, latest.status),
                      ),
                      const SizedBox(height: 12),
                      PreviewAction(
                        key: const ValueKey('quant-ollama-check'),
                        label: _checking
                            ? label('جارٍ الفحص', 'Checking')
                            : label('افحص قائمة النماذج', 'Check model list'),
                        showLabel: true,
                        onPressed: _checking ? null : _check,
                      ),
                      if (latest != null && latest.models.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        PreviewAction(
                          key: const ValueKey('quant-ollama-inspect'),
                          label: label('اعرض نموذجًا مثبتًا',
                              'Inspect an installed model'),
                          showLabel: true,
                          onPressed: _checking
                              ? null
                              : () => _inspect(context, latest.models),
                        ),
                        if (selection != null)
                          Text(selection, textDirection: TextDirection.ltr),
                        Text(label(
                          'ظهور نموذج في القائمة لا يثبت تشغيله أو تفعيله للبحث.',
                          'Listing a model does not verify inference or enable it for research.',
                        )),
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
                        'Adapters exist in the Python worker. Remote connection, credentials and budget are not enabled in the app.'),
                  ),
                ),
                for (final provider in QuantModelProvider.values)
                  if (provider != QuantModelProvider.ollama)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: WorkbenchSurface(
                        child: PreviewHeading(
                          title: provider.label,
                          size: PreviewHeadingSize.compact,
                          subtitle: label(
                              'غير متاح داخل التطبيق', 'Unavailable in app'),
                        ),
                      ),
                    ),
                if (_history.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  PreviewHeading(
                    title: label('فحوص هذه الجلسة', 'Checks in this session'),
                    subtitle: label('الزمن لفحص القائمة، وليس للاستدلال.',
                        'Times measure list checks, not inference.'),
                  ),
                  for (final record in _history)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: WorkbenchSurface(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_status(context, record.status)),
                            Text(label(
                                '${record.elapsed.inMilliseconds} مللي ثانية',
                                '${record.elapsed.inMilliseconds} ms')),
                            WorkbenchUtcStamp(
                                record.observedAt.toIso8601String()),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _inspect(BuildContext context, List<String> models) async {
    final result = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'النماذج المثبتة', 'Installed models'),
      Builder(builder: (panel) {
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
      }),
      fitContent: true,
      waitForDismissal: true,
    );
    if (!mounted ||
        result == null ||
        _history.firstOrNull?.models.contains(result) != true) {
      return;
    }
    setState(() => _modelForInspection = result);
  }
}
