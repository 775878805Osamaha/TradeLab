import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pine_chart_adapter.dart';
import 'pine_chart_session.dart';
import 'pine_models.dart';
import 'pine_runtime_service.dart';

enum PineLaneKind { indicator, strategy }

/// Local editor data only; never persists market data, orders or credentials.
final class PineWorkspaceScript {
  PineWorkspaceScript({
    required this.id,
    required this.title,
    required this.kind,
    required this.source,
    this.enabled = true,
    Map<String, Object> inputs = const {},
  }) : inputs = Map.unmodifiable(inputs) {
    if (!idPattern.hasMatch(id) ||
        title.trim().isEmpty ||
        title.length > 120 ||
        utf8.encode(source).length > 65536 ||
        this.inputs.length > 128 ||
        this.inputs.entries.any((entry) {
          final value = entry.value;
          return entry.key.isEmpty ||
              entry.key.length > 256 ||
              !(value is bool ||
                  value is num && value.isFinite ||
                  value is String && utf8.encode(value).length <= 4096);
        })) {
      throw ArgumentError('Invalid local Pine script');
    }
  }

  static final idPattern = RegExp(r'^[a-zA-Z0-9_-]{1,48}$');
  final String id, title, source;
  final PineLaneKind kind;
  final bool enabled;
  final Map<String, Object> inputs;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'source': source,
    'enabled': enabled,
    'inputs': inputs,
  };

  factory PineWorkspaceScript.fromJson(Object? raw) {
    if (raw is! Map<String, Object?> || raw.length != 6) {
      throw const FormatException('Invalid local Pine script record');
    }
    return PineWorkspaceScript(
      id: raw['id'] as String,
      title: raw['title'] as String,
      kind: PineLaneKind.values.byName(raw['kind'] as String),
      source: raw['source'] as String,
      enabled: raw['enabled'] as bool,
      inputs: Map<String, Object>.from(raw['inputs'] as Map),
    );
  }
}

final class PineWorkspaceSnapshot {
  PineWorkspaceSnapshot(Iterable<PineWorkspaceScript> scripts)
    : scripts = List.unmodifiable(scripts.take(maxScripts + 1)) {
    if (this.scripts.length > maxScripts ||
        this.scripts.map((script) => script.id).toSet().length !=
            this.scripts.length ||
        enabled.length > maxEnabled) {
      throw ArgumentError(
        'Local Pine workspace capacity or identity violation',
      );
    }
  }

  static const maxScripts = 16;
  static const maxEnabled = 4;
  final List<PineWorkspaceScript> scripts;

  List<PineWorkspaceScript> get enabled =>
      scripts.where((script) => script.enabled).toList(growable: false);

  PineWorkspaceSnapshot upsert(PineWorkspaceScript script) {
    final exists = scripts.any((old) => old.id == script.id);
    return PineWorkspaceSnapshot([
      for (final old in scripts) old.id == script.id ? script : old,
      if (!exists) script,
    ]);
  }

  PineWorkspaceSnapshot remove(String id) =>
      PineWorkspaceSnapshot(scripts.where((script) => script.id != id));
}

/// Use one store owner per application-owned local file. Writes are serialized
/// for that owner, and replacement is atomic on Android/Linux. An invalid
/// existing file is reported, not silently replaced during restore.
final class PineWorkspaceStore {
  PineWorkspaceStore(this._destination);
  final File _destination;
  static const maxBytes = 2 * 1024 * 1024;
  Future<void> _tail = Future.value();

  Future<PineWorkspaceSnapshot> load() => _serial(() async {
    if (!await _destination.exists()) return PineWorkspaceSnapshot([]);
    final bytes = <int>[];
    await for (final chunk in _destination.openRead(0, maxBytes + 1)) {
      bytes.addAll(chunk);
    }
    if (bytes.length > maxBytes) {
      throw const FormatException('Local Pine workspace exceeds limit');
    }
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map<String, Object?> ||
          raw.length != 2 ||
          raw['version'] is! int ||
          raw['version'] != 1 ||
          raw['scripts'] is! List<Object?>) {
        throw const FormatException('Unknown local Pine workspace format');
      }
      return PineWorkspaceSnapshot(
        (raw['scripts'] as List<Object?>).map(PineWorkspaceScript.fromJson),
      );
    } on TypeError {
      throw const FormatException('Invalid local Pine workspace data');
    } on ArgumentError {
      throw const FormatException('Invalid local Pine workspace data');
    }
  });

  Future<void> save(PineWorkspaceSnapshot workspace) => _serial(() async {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 1,
        'scripts': workspace.scripts.map((script) => script.toJson()).toList(),
      }),
    );
    if (bytes.length > maxBytes) throw ArgumentError('Workspace too large');
    final directory = await _destination.parent.create(recursive: true);
    final staging = await directory.createTemp('.pine-write-');
    try {
      final temp = await File(
        '${staging.path}${Platform.pathSeparator}scripts.json',
      ).writeAsBytes(bytes, flush: true);
      await temp.rename(_destination.path);
    } finally {
      await staging.delete(recursive: true);
    }
  });

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace trace) {},
    );
    return result;
  }
}

final class PineWorkspaceLane {
  const PineWorkspaceLane(this.script, {this.run, this.error});
  final PineWorkspaceScript script;
  final PineChartRun? run;
  final Object? error;
}

/// Worked against the real worker pool, but explicitly mounted and fail closed.
/// One generation publishes as a unit, and one script's error does not suppress
/// sibling indicators or paper strategies.
final class PineWorkspaceManager {
  PineWorkspaceManager(this._service);
  final PineRuntimeService _service;
  final _running = <PineChartSession>[];
  int _generation = 0;
  bool _closed = false;

  Future<List<PineWorkspaceLane>> evaluate({
    required PineWorkspaceSnapshot workspace,
    required String symbol,
    required String timeframe,
    required List<PineChartCandle> candles,
    PineMode mode = PineMode.historical,
    int? cursorExclusive,
    List<PineFeed> feeds = const [],
    PineRunCoverage? ownerCoverage,
  }) async {
    if (_closed) throw StateError('Local Pine manager is closed');
    invalidate();
    final generation = _generation;
    if (mode == PineMode.replay && cursorExclusive == null) {
      throw ArgumentError('Replay workspace requires an explicit visible prefix');
    }
    final edge = cursorExclusive ?? candles.length;
    if (edge < 1 ||
        edge > candles.length ||
        edge > 256 ||
        (cursorExclusive != null && mode != PineMode.replay)) {
      throw ArgumentError('Invalid local Pine event prefix');
    }
    final owned = List<PineChartCandle>.unmodifiable(candles.take(edge));
    final ownedFeeds = List<PineFeed>.unmodifiable(feeds);
    final lanes = [
      for (final script in workspace.enabled)
        (script: script, session: PineChartSession(_service, script.source)),
    ];
    _running.addAll(lanes.map((lane) => lane.session));
    try {
      final result = <PineWorkspaceLane>[];
      final slots = _service.workerSlots;
      // The workspace can allow four visible scripts while the production
      // pool has one worker and only two queued requests. Start at most one
      // wave per installed slot; publish all results atomically as before.
      for (var offset = 0; offset < lanes.length; offset += slots) {
        if (_closed || generation != _generation) throw const PineCancelled();
        result.addAll(await Future.wait([
          for (final lane in lanes.skip(offset).take(slots))
            _run(
              lane.session,
              lane.script,
              symbol: symbol,
              timeframe: timeframe,
              owned: owned,
              mode: mode,
              cursorExclusive: cursorExclusive,
              feeds: ownedFeeds,
              ownerCoverage: ownerCoverage,
            ),
        ]));
      }
      if (_closed || generation != _generation) throw const PineCancelled();
      return List.unmodifiable(result);
    } finally {
      for (final lane in lanes) {
        lane.session.close();
        _running.remove(lane.session);
      }
    }
  }

  Future<PineWorkspaceLane> _run(
    PineChartSession session,
    PineWorkspaceScript script, {
    required String symbol,
    required String timeframe,
    required List<PineChartCandle> owned,
    required PineMode mode,
    required int? cursorExclusive,
    required List<PineFeed> feeds,
    required PineRunCoverage? ownerCoverage,
  }) async {
    try {
      final run = await session.evaluate(
        symbol: symbol,
        timeframe: timeframe,
        supplied: owned,
        mode: mode,
        cursorExclusive: cursorExclusive,
        inputs: script.inputs,
        feeds: feeds,
        ownerCoverage: ownerCoverage,
      );
      final hasStrategy = run.result.events.any(
        (event) => event['strategy'] != null,
      );
      final hasConfirmedEvent = run.result.events.any((event) {
        final tick = event['tick'];
        return tick is Map && tick['confirmed'] == true;
      });
      if (hasConfirmedEvent &&
          hasStrategy != (script.kind == PineLaneKind.strategy)) {
        throw const PineDiagnostic(
          'validation',
          'Script declaration does not match lane kind',
        );
      }
      return PineWorkspaceLane(script, run: run);
    } on PineCancelled {
      rethrow;
    } catch (error) {
      return PineWorkspaceLane(script, error: error);
    }
  }

  void invalidate() {
    _generation++;
    for (final session in _running) {
      session.close();
    }
    _running.clear();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    invalidate();
  }
}
