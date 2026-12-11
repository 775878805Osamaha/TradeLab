import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_preview_diagnostics.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_workspace.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import '../pine_runtime/pine_strategy_editor.dart';
import 'main_preview33.dart' show PreviewFixture;
import 'preview34_session.dart';
import 'preview34_strategy_results.dart';
import 'preview_operation_metrics.dart';
import 'preview_strategy_library.dart';

typedef PreviewMarketLoader = Future<PreviewFixture> Function(
  TradeSymbol,
  String,
);
typedef PreviewStrategyEditor = Future<PineWorkspaceScript?> Function(
  BuildContext,
  PineWorkspaceSnapshot,
  PineWorkspaceScript?,
  PineDiagnostic?,
);

/// One chart tab for candles, Pine overlays and causal Replay. Tools open
/// sheets on top of this same tab rather than another editor/chart stack.
class Preview34ChartScreen extends StatefulWidget {
  const Preview34ChartScreen({
    super.key,
    required this.active,
    required this.symbols,
    required this.onAccount,
    required this.onImmersive,
    this.loadMarket,
    this.openPine,
    this.editScript,
    this.importLocal,
  });

  final bool active;
  final ValueNotifier<TradeSymbol?> symbols;
  final VoidCallback onAccount;
  final ValueChanged<bool> onImmersive;

  // Injected for deterministic host acceptance, never by the Android entrypoint.
  final PreviewMarketLoader? loadMarket;
  final Future<Preview34PineSession> Function()? openPine;
  final PreviewStrategyEditor? editScript;
  final Future<PreviewFixture?> Function(PreviewPrivateStrategy)? importLocal;

  @override
  State<Preview34ChartScreen> createState() => _Preview34ChartState();
}

class _Preview34ChartState extends State<Preview34ChartScreen> {
  final _api = MarketApi();
  final _metrics = PreviewOperationMetrics();
  TradeSymbol _symbol = tradeSymbols.firstWhere(
    (item) => item.code == 'BTCUSDT',
  );
  String _interval = '5m';
  PreviewFixture? _fixture;
  Preview34PineSession? _native;
  Future<Preview34PineSession>? _starting;
  PineWorkspaceSnapshot? _workspace;
  List<PineWorkspaceLane> _lanes = const [];
  PineReplayPlayback? _replay;
  Completer<void>? _indexCancel;
  int _context = 0;
  int _calculation = 0;
  bool _loading = false;
  bool _calculating = false;
  bool _saving = false;
  bool _immersive = false;
  bool _advancedRecording = false;
  double? _scrub;
  String? _status;
  String? _marketError;

  @override
  void initState() {
    super.initState();
    widget.symbols.addListener(_chooseFromMarkets);
    if (widget.active) unawaited(_market());
  }

  @override
  void didUpdateWidget(covariant Preview34ChartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.symbols != widget.symbols) {
      oldWidget.symbols.removeListener(_chooseFromMarkets);
      widget.symbols.addListener(_chooseFromMarkets);
    }
    if (oldWidget.active && !widget.active) {
      _context++;
      _invalidate();
      _loading = false;
    }
    if (!oldWidget.active && widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active || _loading) return;
        if (_fixture == null) {
          unawaited(_market());
        } else {
          unawaited(_evaluate());
        }
      });
    }
  }

  void _chooseFromMarkets() {
    final requested = widget.symbols.value;
    if (requested == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active) unawaited(_selectSymbol(requested));
    });
  }

  PineWorkspaceSnapshot? get _activeWorkspace {
    final privateScript = _fixture?.script;
    return privateScript == null
        ? _workspace
        : PineWorkspaceSnapshot([privateScript]);
  }

  bool _current(int revision) =>
      mounted && widget.active && revision == _context;

  void _invalidate() {
    _calculation++;
    _calculating = false;
    _native?.invalidate();
    _lanes = const [];
    _discardReplay();
    _cancelIndex();
  }

  void _discardReplay() {
    _replay?.dispose();
    _replay = null;
    _scrub = null;
  }

  void _cancelIndex() {
    final token = _indexCancel;
    _indexCancel = null;
    if (token != null && !token.isCompleted) token.complete();
  }

  Future<void> _selectSymbol(TradeSymbol symbol) async {
    if (symbol.source != TradeSource.binance) {
      _context++;
      setState(() {
        _invalidate();
        _fixture = null;
        _loading = false;
        _symbol = symbol;
        _marketError = 'ربط cTrader للقراءة فقط غير متاح في المعاينة.';
        _status = null;
      });
      return;
    }
    _symbol = symbol;
    await _market();
  }

  Future<void> _market() async {
    final stamp = ++_context;
    final symbol = _symbol;
    final interval = _interval;
    setState(() {
      _invalidate();
      _fixture = null;
      _loading = true;
      _marketError = null;
      _status = null;
    });
    try {
      final fixture = await _metrics.measure(
        'binance_history',
        () =>
            widget.loadMarket?.call(symbol, interval) ??
            preview34LoadMarket(symbol, interval, _api),
      );
      if (!_current(stamp)) return;
      setState(() {
        _fixture = fixture;
        _loading = false;
      });
      await _evaluate();
    } on Object {
      if (!_current(stamp)) return;
      setState(() {
        _loading = false;
        _marketError = 'تعذر تحميل شموع Binance. لم نعرض سعرًا بديلًا.';
      });
    }
  }

  Future<Preview34PineSession> _session() {
    if (_native case final ready?) return Future.value(ready);
    Future<Preview34PineSession> start() async {
      final result =
          await (widget.openPine?.call() ?? NativePreview34PineSession.start());
      try {
        final workspace = await result.load();
        if (!mounted) throw const PineCancelled();
        _native = result;
        _workspace = workspace;
        return result;
      } catch (_) {
        await result.close();
        rethrow;
      } finally {
        _starting = null;
      }
    }

    return _starting ??= start().whenComplete(() {
      _starting = null;
    });
  }

  Future<void> _evaluate() async {
    final session = _native;
    final workspace = _activeWorkspace;
    final fixture = _fixture;
    if (!mounted ||
        !widget.active ||
        session == null ||
        workspace == null ||
        fixture == null ||
        workspace.enabled.isEmpty ||
        _replay != null)
      return;
    final stamp = _context;
    final run = ++_calculation;
    setState(() => _calculating = true);
    try {
      final lanes = await _metrics.measure(
        'pine_chart_evaluate',
        () => session.evaluate(fixture, workspace),
      );
      if (!_current(stamp) || run != _calculation || _replay != null) return;
      setState(() {
        _lanes = lanes;
        _status = lanes.any((lane) => lane.error != null)
            ? 'تعذّر تشغيل بعض السكربتات. افتح Pine لعرض الخطأ.'
            : null;
      });
    } on PineCancelled {
      // A context or input change retired this generation.
    } on Object {
      if (_current(stamp) && run == _calculation) {
        setState(() {
          _lanes = const [];
          _status = 'تعذّر تشغيل Pine لهذا السياق.';
        });
      }
    } finally {
      if (_current(stamp) && run == _calculation)
        setState(() => _calculating = false);
    }
  }

  Future<void> _store(PineWorkspaceSnapshot next) async {
    final session = _native;
    if (session == null || _saving || !mounted) return;
    setState(() => _saving = true);
    try {
      await session.save(next);
      if (!mounted) return;
      setState(() {
        _invalidate();
        _workspace = next;
        _status = null;
      });
      await _evaluate();
    } on Object {
      if (mounted) setState(() => _status = 'تعذّر حفظ مكتبة Pine المحلية.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  PineDiagnostic? _errorFor(PineWorkspaceScript script) {
    for (final lane in _lanes) {
      final error = lane.error;
      if (lane.script.id == script.id && error is PineDiagnostic) return error;
    }
    return null;
  }

  Future<void> _edit(PineWorkspaceScript? script) async {
    final workspace = _workspace;
    if (workspace == null || !mounted || _saving) return;
    final diagnostic = script == null ? null : _errorFor(script);
    try {
      final edited =
          await (widget.editScript?.call(
                context,
                workspace,
                script,
                diagnostic,
              ) ??
              showPineStrategyEditor(
                context,
                workspace: workspace,
                script: script,
                diagnostic: diagnostic,
              ));
      if (!mounted || edited == null) return;
      await _store(_workspace!.upsert(edited));
    } on Object {
      if (mounted)
        setState(() => _status = 'تعذّر إضافة السكربت. راجع الحد أو البيانات.');
    }
  }

  Future<void> _openScripts() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _session();
    } on Object {
      if (mounted)
        setState(() {
          _saving = false;
          _status = 'محرك Pine المحلي غير متاح.';
        });
      return;
    }
    if (!mounted || !widget.active) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    setState(() => _saving = false);
    unawaited(_evaluate());
    final workspace = _workspace!;
    final action = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .70,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              'Pine · المؤشرات والاستراتيجيات',
              style: Theme.of(sheet).textTheme.titleLarge,
            ),
            ListTile(
              key: const Key('preview34-add-pine'),
              leading: const Icon(Icons.add),
              title: const Text('سكربت جديد'),
              onTap: () => Navigator.pop(sheet, 'new'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('الاستراتيجيات والمؤشرات الخاصة'),
              onTap: () => Navigator.pop(sheet, 'private'),
            ),
            if (_fixture?.script != null)
              const ListTile(
                title: Text('معاينة الملف الخاص لا تعدّل مكتبة السكربتات.'),
              ),
            for (final script in workspace.scripts)
              ListTile(
                leading: Icon(
                  script.kind == PineLaneKind.indicator
                      ? Icons.insights
                      : Icons.timeline,
                ),
                title: Text(
                  script.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: _errorFor(script) == null
                    ? null
                    : const Text('خطأ في السكربت، اضغط لعرض موضعه'),
                trailing: Switch(
                  value: script.enabled,
                  onChanged: (enabled) =>
                      Navigator.pop(sheet, (script, enabled)),
                ),
                onTap: () => Navigator.pop(sheet, script),
              ),
          ],
        ),
      ),
    );
    if (!mounted || !widget.active) return;
    if (action == 'new') {
      await _edit(null);
    } else if (action == 'private') {
      await _import();
    } else if (action is PineWorkspaceScript) {
      await _edit(action);
    } else if (action is (PineWorkspaceScript, bool)) {
      final (item, enabled) = action;
      try {
        await _store(
          _workspace!.upsert(
            PineWorkspaceScript(
              id: item.id,
              title: item.title,
              kind: item.kind,
              source: item.source,
              enabled: enabled,
              inputs: item.inputs,
            ),
          ),
        );
      } on ArgumentError {
        if (mounted) setState(() => _status = 'عطّل سكربتًا قبل تشغيل آخر.');
      }
    }
  }

  Future<void> _import() async {
    final selected = await choosePreviewPrivateStrategy(context);
    if (!mounted || selected == null || !widget.active) return;
    final stamp = _context;
    try {
      final fixture =
          await (widget.importLocal?.call(selected) ??
              NativePreview34PineSession.importLocal(selected));
      if (!_current(stamp) || fixture == null || fixture.script == null) return;
      // Keep this tested source/inputs separate from the local Pine library.
      // Entering or leaving a private fixture must not switch library lanes.
      _context++;
      setState(() {
        _invalidate();
        _fixture = fixture;
        _loading = false;
        _marketError = null;
        _status = null;
      });
      await _evaluate();
    } on Preview34LoadError catch (error) {
      if (_current(stamp)) setState(() => _status = error.message);
    } on Object {
      if (_current(stamp))
        setState(() => _status = 'تعذّر فتح الملف المحلي بهذا النطاق.');
    }
  }

  void _enterReplay() {
    final fixture = _fixture;
    final workspace = _activeWorkspace;
    final session = _native;
    if (fixture == null ||
        workspace == null ||
        session == null ||
        workspace.enabled.isEmpty ||
        fixture.candles.length > 4096 ||
        fixture.feeds.isNotEmpty) {
      setState(
        () => _status = 'فعّل سكربتًا على شارت صالح لـ Replay؛ التغذيات التكميلية غير مدعومة هنا.',
      );
      return;
    }
    final lane = PineReplayPlayback(
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    setState(() {
      _invalidate();
      _replay = lane;
      _status = null;
    });
    lane.setBinding(
      PineReplayPlaybackBinding(
        symbol: fixture.symbol,
        timeframe: fixture.timeframe,
        length: fixture.candles.length,
        openWorker: () async => PreviewMeasuredReplay(
          await session.openReplay(fixture, workspace),
          _metrics,
        ),
      ),
    );
    lane.seek(math.min(60, fixture.candles.length));
  }

  void _exitReplay() {
    setState(_discardReplay);
    unawaited(_evaluate());
  }

  Future<void> _advanced() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => Wrap(
        children: [
          const ListTile(title: Text('متقدم')),
          ListTile(
            title: Text(
              _advancedRecording
                  ? 'إخفاء أدوات التشخيص'
                  : 'إظهار أدوات التشخيص',
            ),
            onTap: () => Navigator.pop(sheet, 'diagnostics'),
          ),
          ListTile(
            title: const Text('بناء فهرس Replay محلي والتحقق منه'),
            enabled: _replay == null && _indexCancel == null,
            onTap: () => Navigator.pop(sheet, 'index'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'diagnostics')
      setState(() => _advancedRecording = !_advancedRecording);
    if (action == 'index') await _prepareIndex();
  }

  Future<void> _prepareIndex() async {
    final session = _native;
    final workspace = _activeWorkspace;
    final fixture = _fixture;
    if (session is! NativePreview34PineSession ||
        workspace == null ||
        fixture == null ||
        workspace.enabled.isEmpty ||
        fixture.feeds.isNotEmpty ||
        fixture.candles.length > 4096) {
      setState(
        () =>
            _status = 'الفهرسة تتطلب سكربتًا مفعّلًا وبيانات ضمن نطاق Replay.',
      );
      return;
    }
    final stamp = _context;
    final token = Completer<void>();
    setState(() {
      _indexCancel = token;
      _status = 'يجري بناء الفهرس…';
    });
    try {
      final verified = await session.preparePreviewIndex(
        fixture,
        workspace,
        _metrics,
        cancelled: token.future,
      );
      if (_current(stamp) && identical(token, _indexCancel)) {
        setState(() => _status = 'تم التحقق من الفهرس المحلي: $verified نقطة.');
      }
    } on Object {
      if (_current(stamp) && identical(token, _indexCancel)) {
        setState(() => _status = 'لم يكتمل بناء الفهرس أو التحقق منه.');
      }
    } finally {
      if (!token.isCompleted) token.complete();
      if (mounted && identical(token, _indexCancel))
        setState(() => _indexCancel = null);
    }
  }

  @override
  void dispose() {
    widget.symbols.removeListener(_chooseFromMarkets);
    _context++;
    _invalidate();
    if (_native case final native?) unawaited(native.close());
    _api.close();
    super.dispose();
  }

  Widget _toolbar() => Row(
    children: [
      PopupMenuButton<TradeSymbol>(
        key: const Key('preview34-symbol'),
        tooltip: 'اختيار الرمز',
        onSelected: (symbol) => unawaited(_selectSymbol(symbol)),
        itemBuilder: (_) => [
          for (final symbol in tradeSymbols)
            PopupMenuItem(value: symbol, child: Text(symbol.code)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 92),
            child: Text(
              _fixture?.symbol.split(':').last ?? _symbol.code,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
      PopupMenuButton<String>(
        key: const Key('preview34-interval'),
        tooltip: 'الإطار الزمني',
        onSelected: (value) {
          _interval = value;
          unawaited(_selectSymbol(_symbol));
        },
        itemBuilder: (_) => [
          for (final label in preview34Timeframes.keys)
            PopupMenuItem(value: label, child: Text(label)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Text(
            _fixture?.script != null ? _fixture!.timeframe : _interval,
          ),
        ),
      ),
      const Spacer(),
      IconButton(
        key: const Key('preview34-pine'),
        tooltip: 'محرر Pine',
        icon: const Icon(Icons.functions),
        onPressed: _saving ? null : _openScripts,
      ),
      IconButton(
        key: const Key('preview34-replay'),
        tooltip: _replay == null ? 'فتح Replay' : 'إغلاق Replay',
        icon: Icon(_replay == null ? Icons.history : Icons.close),
        onPressed: _replay == null ? _enterReplay : _exitReplay,
      ),
      IconButton(
        key: const Key('preview34-fullscreen'),
        tooltip: _immersive ? 'إظهار شريط التنقل' : 'ملء الشاشة',
        icon: Icon(_immersive ? Icons.fullscreen_exit : Icons.fullscreen),
        onPressed: () {
          setState(() => _immersive = !_immersive);
          widget.onImmersive(_immersive);
        },
      ),
      PopupMenuButton<String>(
        tooltip: 'المزيد',
        onSelected: (choice) {
          if (choice == 'advanced') unawaited(_advanced());
          if (choice == 'results')
            unawaited(showPreview34StrategyResults(context, _lanes));
          if (choice == 'refresh') unawaited(_selectSymbol(_symbol));
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'refresh', child: Text('تحديث الشموع')),
          const PopupMenuItem(value: 'advanced', child: Text('متقدم')),
          PopupMenuItem(
            value: 'results',
            enabled: _replay == null,
            child: const Text('نتائج المحاكاة'),
          ),
        ],
      ),
    ],
  );

  Widget _plot() {
    final fixture = _fixture;
    if (_marketError case final error?) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(error, textAlign: TextAlign.center),
            ),
            TextButton(
              onPressed: _symbol.source == TradeSource.binance
                  ? () => unawaited(_market())
                  : widget.onAccount,
              child: Text(
                _symbol.source == TradeSource.binance
                    ? 'إعادة المحاولة'
                    : 'الحساب',
              ),
            ),
          ],
        ),
      );
    }
    if (fixture == null) return const Center(child: Text('تحميل الشارت…'));
    final label = '${fixture.symbol} · ${fixture.timeframe}';
    final replay = _replay;
    if (replay != null) {
      final frame = replay.frame;
      // Entering Replay never paints the untruncated live/historical frame.
      if (frame == null || frame.cursor == 0)
        return const Center(child: Text('اختر موضع Replay'));
      return PineWorkspaceChart.replay(
        key: ValueKey(('replay', _context)),
        playback: frame,
        supplied: fixture.candles,
        fillAvailableSpace: true,
        navigationWitness: true,
        drawingWitness: true,
        fullWitnessLabel: label,
      );
    }
    return PineWorkspaceChart(
      key: ValueKey(('chart', _context)),
      lanes: _lanes,
      historicalCandles: fixture.previewCandles,
      fillAvailableSpace: true,
      navigationWitness: true,
      drawingWitness: true,
      fullWitnessLabel: label,
    );
  }

  Widget _replayBar(PineReplayPlayback lane, int length) {
    final cursor = lane.frame?.cursor ?? 0;
    return Row(
      children: [
        IconButton(
          tooltip: 'الشمعة السابقة',
          icon: const Icon(Icons.skip_previous),
          onPressed: cursor == 0 ? null : () => lane.seek(cursor - 1),
        ),
        Expanded(
          child: Slider(
            key: const Key('preview34-replay-slider'),
            min: 0,
            max: length.toDouble(),
            value: _scrub ?? cursor.toDouble(),
            onChanged: (value) => setState(() => _scrub = value),
            onChangeEnd: (value) {
              setState(() => _scrub = null);
              lane.seek(value.round());
            },
          ),
        ),
        Text('$cursor/$length'),
        IconButton(
          tooltip: 'الشمعة التالية',
          icon: const Icon(Icons.skip_next),
          onPressed: cursor >= length ? null : () => lane.seek(cursor + 1),
        ),
        if (lane.busy || lane.failed)
          IconButton(
            tooltip: lane.busy ? 'إلغاء الانتقال' : 'إعادة المحاولة',
            icon: Icon(lane.busy ? Icons.stop_circle_outlined : Icons.refresh),
            onPressed: lane.busy ? lane.cancel : () => lane.seek(cursor),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lane = _replay;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          _toolbar(),
          if (_loading ||
              _calculating ||
              lane?.busy == true ||
              _indexCancel != null)
            const LinearProgressIndicator(minHeight: 2),
          if (_fixture case final fixture?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  fixture.previewCandles.length < fixture.candles.length
                      ? '${fixture.label} · عرض أول ${fixture.previewCandles.length} شمعة فقط'
                      : fixture.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          Expanded(key: const Key('preview34-canvas-area'), child: _plot()),
          if (lane != null && _fixture != null)
            _replayBar(lane, _fixture!.candles.length),
          if (lane?.failed == true)
            const Text('تعذّر الانتقال؛ لم تُعرض بيانات مستقبلية.'),
          if (_status case final status?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_indexCancel != null)
                    TextButton(
                      onPressed: () => setState(() {
                        _cancelIndex();
                        _status = 'أُلغي بناء الفهرس.';
                      }),
                      child: const Text('إلغاء'),
                    ),
                ],
              ),
            ),
          if (_advancedRecording)
            PinePreviewDiagnosticsPanel(
              onRecording: _metrics.setRecording,
              operationReport: _metrics.snapshot,
            ),
        ],
      ),
    );
  }
}
