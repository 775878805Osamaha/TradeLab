import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../data/market_api.dart';
import '../data/market_controller.dart';
import '../main.dart' show TradeLabShell;
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_embedded_index_report.dart';
import '../pine_runtime/pine_embedded_replay.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_replay_playback_preview.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import '../pine_runtime/pine_preview_diagnostics.dart';
import '../pine_runtime/pine_runtime_service.dart';
import '../pine_runtime/pine_workspace.dart';
import '../pine_runtime/pine_workspace_preview.dart';
import '../theme/tradelab_theme.dart';
import 'preview_operation_metrics.dart';
import 'preview_fixture.dart';

export 'preview_fixture.dart' show PreviewFixture;

const _host = MethodChannel('tradelab.engineering33');
const previewTitle = 'TradeLab Engineering Preview 33';

void main() => runApp(const EngineeringPreview33());

class EngineeringPreview33 extends StatefulWidget {
  const EngineeringPreview33({super.key});

  @override
  State<EngineeringPreview33> createState() => _EngineeringPreview33State();
}

class _EngineeringPreview33State extends State<EngineeringPreview33> {
  bool _dark = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: previewTitle,
        debugShowCheckedModeBanner: false,
        theme: TradeTheme.light(),
        darkTheme: TradeTheme.dark(),
        themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: _PreviewHome(
          dark: _dark,
          setDark: (value) => setState(() => _dark = value),
        ),
      );
}

final class _PreviewMarket extends MarketController {
  @override
  Future<void> connectCTrader() async {
    error =
        'ربط cTrader غير متاح بهذه النسخة. مسار التفويض المعزول يحتاج اعتمادًا مستقلًا.';
    notifyListeners();
  }
}

class _PreviewHome extends StatefulWidget {
  const _PreviewHome({required this.dark, required this.setDark});
  final bool dark;
  final ValueChanged<bool> setDark;

  @override
  State<_PreviewHome> createState() => _PreviewHomeState();
}

class _PreviewHomeState extends State<_PreviewHome> {
  final _market = _PreviewMarket();

  @override
  void dispose() {
    _market.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text(previewTitle)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'نسخة هندسية مستقلة. لا تستبدل التطبيق الحالي ولا ترسل أوامر تداول حقيقية.',
            ),
            SwitchListTile(
              title: const Text('الوضع الداكن'),
              value: widget.dark,
              onChanged: widget.setDark,
            ),
            ListTile(
              leading: const Icon(Icons.show_chart),
              title: const Text('واجهات التطبيق والشارت'),
              subtitle: const Text(
                'Binance متاح للعملات الرقمية؛ تفويض cTrader غير متاح في المعاينة.',
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PreviewShell(
                    market: _market,
                    dark: widget.dark,
                    setDark: widget.setDark,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.science_outlined),
              title: const Text('مختبر Pine والشارت المحسّن'),
              subtitle: const Text(
                'محرك محلي حقيقي؛ استورد ملفاتك الخاصة أو اختر شموع Binance المغلقة.',
              ),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const _Lab())),
            ),
          ],
        ),
      );
}

class _PreviewShell extends StatefulWidget {
  const _PreviewShell({
    required this.market,
    required this.dark,
    required this.setDark,
  });
  final _PreviewMarket market;
  final bool dark;
  final ValueChanged<bool> setDark;

  @override
  State<_PreviewShell> createState() => _PreviewShellState();
}

class _PreviewShellState extends State<_PreviewShell> {
  late bool _dark = widget.dark;

  @override
  Widget build(BuildContext context) => TradeLabShell(
        controller: widget.market,
        darkMode: _dark,
        onDarkModeChanged: (value) {
          setState(() => _dark = value);
          widget.setDark(value);
        },
      );
}

class _Lab extends StatefulWidget {
  const _Lab();
  @override
  State<_Lab> createState() => _LabState();
}

class _LabState extends State<_Lab> {
  PineRuntimeService? _service;
  String? _work;
  Map<String, String>? _paths;
  PineJob? _summaryJob;
  final _metrics = PreviewOperationMetrics();
  PineWorkspaceStore? _workspace;
  PreviewFixture? _fixture;
  bool _busy = false;
  bool _diagnostics = false;
  String? _status;

  Future<void> _start() async {
    if (_service != null) return;
    final data = await _host.invokeMapMethod<String, String>('install');
    if (data == null) throw StateError('missing runtime paths');
    final service = await PineRuntimeService.start(
      bridgePath: data['bridge']!,
      pythonHome: data['python']!,
      modulesPath: data['modules']!,
      workerCount: 1,
      maxQueued: 2,
    );
    if (!mounted) {
      await service.close();
      return;
    }
    _service = service;
    _paths = data;
    _work = data['work']!;
    _workspace = PineWorkspaceStore(File('$_work/editor.json'));
  }

  Future<void> _act(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await _start();
      if (!mounted) return;
      await action();
    } catch (_) {
      if (mounted)
        _status =
            'تعذر إكمال العملية. تحقق من توافق الحزمة أو اتصال Binance أو تنسيق الملف المحلي.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() => _act(() async {
        final selected = await _host.invokeMethod<String>('localFixture');
        if (selected == null) return;
        final fixture = await Isolate.run(() async {
          final file = File(selected);
          try {
            return PreviewFixture.decode(await file.readAsString());
          } finally {
            await file.delete();
          }
        });
        final workspace = await _workspace!.load();
        final script = fixture.script!;
        await _workspace!.save(workspace.upsert(script));
        if (mounted) _fixture = fixture;
      });

  Future<void> _loadBinance(String symbol, String interval, int minutes) =>
      _act(() async {
        final api = MarketApi();
        try {
          final period = minutes * 60000;
          final bars = await _metrics.measure(
            'binance_historical_rest',
            () => api.binanceCandles(
              symbol: symbol,
              timeframe: interval,
              limit: 256,
              exactDurationMs: period,
            ),
          );
          if (bars.isEmpty) throw StateError('empty verified feed');
          final candles = List<PineChartCandle>.unmodifiable(
            bars.map(
              (bar) => PineChartCandle(
                bar.candle,
                bar.timestamp,
                bar.timestamp + period,
              ),
            ),
          );
          if (mounted) {
            _fixture = PreviewFixture(
              'Binance • شموع مغلقة، ليست أسعارًا مباشرة',
              'BINANCE:$symbol',
              '$minutes',
              candles,
              const [],
              null,
            );
          }
        } finally {
          api.close();
        }
      });

  Future<void> _summary(PreviewFixture fixture) => _act(() async {
        final script = fixture.script;
        if (script == null) return;
        final watch = Stopwatch()..start();
        final request = await Isolate.run(() {
          final edge = fixture.candles.last.closeUtcMs;
          return PineRequest(
            script: script.source,
            symbol: fixture.symbol,
            timeframe: fixture.timeframe,
            bars: fixture.candles.map((x) => x.toPineBar()),
            response: PineResponseMode.summary,
            inputs: script.inputs,
            feeds: fixture.feeds
                .map(
                  (feed) => (
                    feed: feed,
                    rows: feed.bars.where((x) => x.closeUtcMs <= edge).toList(),
                  ),
                )
                .where((x) => x.rows.isNotEmpty)
                .map(
                  (x) => PineFeed(
                    symbol: x.feed.symbol,
                    timeframe: x.feed.timeframe,
                    bars: x.rows,
                  ),
                ),
          );
        });
        if (!mounted) return;
        final job = _service!.submit(request);
        setState(() => _summaryJob = job);
        try {
          final result = await _metrics.measure(
            'strategy_summary',
            () => job.result,
          );
          if (mounted) {
            _status =
                'اكتمل ملخص المحرك المحلي: ${fixture.candles.length} شمعة، '
                '${watch.elapsedMilliseconds} ms. بصمة المخرجات: ${result.outputSha256}';
          }
        } on PineCancelled {
          if (mounted) _status = 'أُلغي التنفيذ. لم تُعرض نتائج جزئية.';
        } on PineDiagnostic catch (error) {
          if (mounted)
            _status =
                'رفض المحرك هذا التنفيذ: ${error.phase}. لم تتغير الحدود المعتمدة.';
        } finally {
          _summaryJob = null;
        }
      });

  Future<void> _replay(PreviewFixture fixture) async {
    final paths = _paths!;
    final workspace = await _workspace!.load();
    if (!mounted) return;
    if (fixture.candles.length > pineEmbeddedMaxRows ||
        workspace.enabled.isEmpty ||
        fixture.feeds.isNotEmpty) {
      setState(
        () => _status =
            'Replay التجريبي: حتى 4096 شمعة مع سكربت مفعّل، دون تغذيات تكميلية في هذه الواجهة.',
      );
      return;
    }
    Future<PineEmbeddedReplay> open() async {
      final data = await Isolate.run(
        () => {
          'symbol': fixture.symbol,
          'timeframe': fixture.timeframe,
          'rows': fixture.candles
              .map((c) => c.toPineBar().wire())
              .toList(growable: false),
        },
      );
      final worker = await PineEmbeddedReplay.start(
        bridgePath: paths['bridge']!,
        pythonHome: paths['python']!,
        modulesPath: paths['modules']!,
      );
      try {
        final result = await worker.open(
          series: data,
          scripts: [
            for (final script in workspace.enabled)
              {
                'key': script.id,
                'source': script.source,
                'inputs': script.inputs,
                'statement_budget': 10000,
              },
          ],
        );
        if (result['ok'] != true) throw StateError('Embedded Replay rejected');
        return worker;
      } catch (_) {
        await worker.dispose();
        rethrow;
      }
    }

    final metrics = PreviewOperationMetrics();
    final binding = PineReplayPlaybackBinding(
      symbol: fixture.symbol,
      timeframe: fixture.timeframe,
      length: fixture.candles.length,
      openWorker: () async => PreviewMeasuredReplay(await open(), metrics),
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _PreviewReplay(
          binding: binding,
          candles: fixture.candles,
          open: open,
          metrics: metrics,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _summaryJob?.cancel();
    if (_service case final service?) unawaited(service.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fixture = _fixture;
    final service = _service;
    return Scaffold(
      appBar: AppBar(
        title: const Text('مختبر Pine'),
        actions: [
          IconButton(
            tooltip: 'تشخيص اختياري',
            icon: const Icon(Icons.monitor_heart),
            onPressed: () => setState(() => _diagnostics = !_diagnostics),
          ),
          PopupMenuButton<String>(
            enabled: !_busy,
            onSelected: (choice) {
              switch (choice) {
                case 'private':
                  unawaited(_choose());
                case 'BTC5':
                  unawaited(_loadBinance('BTCUSDT', '5m', 5));
                case 'BTC15':
                  unawaited(_loadBinance('BTCUSDT', '15m', 15));
                case 'ETH5':
                  unawaited(_loadBinance('ETHUSDT', '5m', 5));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'private',
                child: Text('استيراد ملف اختبار خاص'),
              ),
              PopupMenuItem(value: 'BTC5', child: Text('Binance BTCUSDT • 5m')),
              PopupMenuItem(
                value: 'BTC15',
                child: Text('Binance BTCUSDT • 15m'),
              ),
              PopupMenuItem(value: 'ETH5', child: Text('Binance ETHUSDT • 5m')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_diagnostics)
            Padding(
              padding: const EdgeInsets.all(12),
              child: PinePreviewDiagnosticsPanel(
                onRecording: _metrics.setRecording,
                operationReport: _metrics.snapshot,
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_status case final message?)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
          if (fixture == null)
            const Expanded(
              child: Center(
                child: Text(
                  'اختر ملفًا محليًا أو حمّل شموع Binance من القائمة.',
                ),
              ),
            )
          else if (service != null) ...[
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(fixture.label),
            ),
            const Text('الصفقات محاكاة فقط. سقف Forever المعتمد لم يتغيّر.'),
            Wrap(
              children: [
                if (fixture.script != null)
                  TextButton(
                    onPressed:
                        _busy ? null : () => unawaited(_summary(fixture)),
                    child: const Text('ملخص كامل للملف'),
                  ),
                if (_summaryJob != null)
                  TextButton(
                    onPressed: _summaryJob!.cancel,
                    child: const Text('إلغاء التنفيذ'),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => unawaited(_replay(fixture)),
                  child: const Text('Replay التجريبي'),
                ),
              ],
            ),
            if (fixture.candles.length > 256)
              const Text(
                'رسم المحرر يستخدم أول 256 شمعة فقط. الملخص الكامل منفصل.',
              ),
            Expanded(
              child: PineWorkspacePreview(
                key: ObjectKey(fixture),
                service: service,
                store: _workspace!,
                symbol: fixture.symbol,
                timeframe: fixture.timeframe,
                candles: fixture.previewCandles,
                feeds: fixture.previewFeeds,
                navigationWitness: true,
                drawingWitness: true,
                fullChartWitness: true,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PreviewReplay extends StatefulWidget {
  const _PreviewReplay({
    required this.binding,
    required this.candles,
    required this.open,
    required this.metrics,
  });
  final PineReplayPlaybackBinding binding;
  final List<PineChartCandle> candles;
  final Future<PineEmbeddedReplay> Function() open;
  final PreviewOperationMetrics metrics;
  @override
  State<_PreviewReplay> createState() => _PreviewReplayState();
}

class _PreviewReplayState extends State<_PreviewReplay> {
  PineReplayPlaybackFrame? frame;
  PineEmbeddedReplay? _index;
  bool _working = false;
  bool _diagnostics = false;
  bool _cancelIndex = false;
  String? _result;

  Future<void> _prepare() async {
    setState(() {
      _working = true;
      _cancelIndex = false;
      _result = null;
    });
    final watch = Stopwatch()..start();
    try {
      final index = await widget.open();
      if (!mounted || _cancelIndex) {
        await index.dispose();
        return;
      }
      _index = index;
      final length = widget.candles.length;
      final targets = pineEmbeddedIndexTargets(length);
      final reply = await widget.metrics.measure(
        'replay_index_build',
        () => index.prepareIndex(targets),
      );
      if (reply['ok'] != true)
        throw StateError('Embedded Replay index rejected');
      final audit = await widget.metrics.measure(
        'replay_index_audit',
        index.verifyIndex,
      );
      final verified = validatePineEmbeddedIndexReport(
        length: length,
        expected: targets.length,
        prepare: reply,
        audit: audit,
      );
      if (_cancelIndex) throw StateError('Local index operation cancelled');
      if (mounted) {
        _result =
            'فهرس جلسة المعاينة: ${verified.prepared} نقطة في هذه العملية؛ '
            'تم تدقيق ${verified.audited} على $length شمعة. '
            '${watch.elapsedMilliseconds} ms.';
      }
    } catch (_) {
      if (mounted)
        _result = _cancelIndex
            ? 'أُلغي الفهرس بأمان.'
            : 'تعذر إتمام الفهرسة أو التحقق في هذه الجلسة.';
    } finally {
      await _index?.dispose();
      _index = null;
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  void dispose() {
    _cancelIndex = true;
    if (_index case final index?) unawaited(index.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Replay محلي تجريبي'),
          actions: [
            IconButton(
              tooltip: 'تشخيص اختياري',
              icon: const Icon(Icons.monitor_heart),
              onPressed: () => setState(() => _diagnostics = !_diagnostics),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_diagnostics)
              PinePreviewDiagnosticsPanel(
                onRecording: widget.metrics.setRecording,
                operationReport: widget.metrics.snapshot,
              ),
            Wrap(
              children: [
                TextButton(
                  onPressed: _working ? null : _prepare,
                  child: const Text('بناء فهرس خاص والتحقق منه'),
                ),
                if (_working)
                  TextButton(
                    onPressed: () {
                      _cancelIndex = true;
                      if (_index case final index?) unawaited(index.dispose());
                    },
                    child: const Text('إلغاء بناء الفهرس'),
                  ),
              ],
            ),
            if (_working) const LinearProgressIndicator(),
            if (_result case final result?) Text(result),
            PineReplayPlaybackPreview(
              binding: widget.binding,
              onFrame: (value) {
                if (mounted) setState(() => frame = value);
              },
            ),
            if (frame case final value? when value.cursor > 0)
              PineWorkspaceChart.replay(
                playback: value,
                supplied: widget.candles,
                navigationWitness: true,
                drawingWitness: true,
                fullWitnessLabel:
                    "${widget.binding.symbol} · ${widget.binding.timeframe}",
              ),
          ],
        ),
      );
}
