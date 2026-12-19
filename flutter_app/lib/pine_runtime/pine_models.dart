import 'dart:convert';

enum PineMode { historical, replay, realtime }

enum PineResponseMode { summary, events }

final class PineBar {
  const PineBar({
    required this.openUtcMs,
    required this.closeUtcMs,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
    this.confirmed = true,
  });

  final int openUtcMs;
  final int closeUtcMs;
  final num open, high, low, close, volume;
  final bool confirmed;

  List<Object> wire() => [
    openUtcMs,
    closeUtcMs,
    open,
    high,
    low,
    close,
    volume,
    confirmed,
  ];
}

final class PineFeed {
  PineFeed({
    required this.symbol,
    required this.timeframe,
    required Iterable<PineBar> bars,
  }) : bars = List.unmodifiable(bars.take(100001)) {
    if (this.bars.isEmpty ||
        this.bars.length > 100000 ||
        this.bars.any((bar) => !bar.confirmed)) {
      throw ArgumentError(
        'Supplemental feeds contain bounded sealed bars only',
      );
    }
  }

  final String symbol, timeframe;
  final List<PineBar> bars;

  Map<String, Object> wire() => {
    'symbol': symbol,
    'timeframe': timeframe,
    'rows': bars.map((bar) => bar.wire().sublist(0, 7)).toList(growable: false),
  };
}

final class PineRequest {
  PineRequest({
    required this.script,
    required this.symbol,
    required this.timeframe,
    required Iterable<PineBar> bars,
    this.mode = PineMode.historical,
    this.response = PineResponseMode.events,
    this.statementBudget = 10000,
    Map<String, Object> inputs = const {},
    Iterable<PineFeed> feeds = const [],
  }) : bars = List.unmodifiable(bars.take(100001)),
       inputs = Map.unmodifiable(inputs),
       feeds = List.unmodifiable(feeds.take(9)) {
    if (script.isEmpty || utf8.encode(script).length > 65536) {
      throw ArgumentError('Invalid Pine source size');
    }
    if (symbol.isEmpty ||
        symbol.length > 64 ||
        timeframe.isEmpty ||
        timeframe.length > 8 ||
        statementBudget < 1000 ||
        statementBudget > 10000) {
      throw ArgumentError('Invalid execution context');
    }
    if (this.inputs.length > 128 ||
        this.inputs.entries.any(
          (e) =>
              e.key.isEmpty ||
              e.key.length > 256 ||
              !(e.value is String ||
                  e.value is bool ||
                  e.value is num && (e.value as num).isFinite),
        )) {
      throw ArgumentError('Unexpected Pine inputs');
    }
    final cap = response == PineResponseMode.events ? 256 : 100000;
    if (this.bars.isEmpty || this.bars.length > cap) {
      throw ArgumentError('Pine batch outside wire limits ($cap)');
    }
    if (this.feeds.length > 8 ||
        this.feeds.fold<int>(0, (n, feed) => n + feed.bars.length) > 100000) {
      throw ArgumentError('Too many supplemental bars');
    }
    if (this.feeds.isNotEmpty && mode == PineMode.realtime) {
      throw ArgumentError('Supplemental feeds need a closed batch');
    }
    final lastClose = this.bars.last.closeUtcMs;
    if (this.feeds.any(
      (feed) => feed.bars.any((bar) => bar.closeUtcMs > lastClose),
    )) {
      throw ArgumentError(
        'A supplemental frame cannot exceed the chart prefix',
      );
    }
  }

  final String script, symbol, timeframe;
  final List<PineBar> bars;
  final PineMode mode;
  final PineResponseMode response;
  final int statementBudget;
  final Map<String, Object> inputs;
  final List<PineFeed> feeds;
  int get wireVersion => feeds.isEmpty ? 1 : 2;

  Map<String, Object> wire() => {
    'version': wireVersion,
    if (feeds.isNotEmpty)
      'feeds': feeds.map((feed) => feed.wire()).toList(growable: false),
    'script': script,
    'inputs': inputs,
    'context': {
      'symbol': symbol,
      'timeframe': timeframe,
      'mode': mode.name,
      'statement_budget': statementBudget,
    },
    'updates': bars.map((b) => b.wire()).toList(growable: false),
    'response': response.name,
  };
}

Map<String, Object?> _map(Object? x) {
  if (x is! Map<String, Object?>)
    throw const FormatException('Expected Pine object');
  return x;
}

Object? _freeze(Object? x) {
  if (x is Map<String, Object?>) {
    return Map<String, Object?>.unmodifiable(
      x.map((k, v) => MapEntry(k, _freeze(v))),
    );
  }
  if (x is List<Object?>) return List<Object?>.unmodifiable(x.map(_freeze));
  return x;
}

/// A fail-closed logical cell quota crossing, never an estimate of worker RSS.
final class PineLogicalCellLimit {
  const PineLogicalCellLimit._(
    this.limit,
    this.visitedCells,
    this.visitedReferences,
  );

  final int limit, visitedCells, visitedReferences;

  static PineLogicalCellLimit? _fromWire(Object? wire) {
    // Older workers and other resource dimensions have no typed detail here.
    if (wire is! Map<String, Object?> ||
        wire['dimension'] != 'logical_cells' ||
        wire['complete_census'] != false) {
      return null;
    }
    final limit = wire['limit'];
    final cells = wire['visited_cells_at_rejection'];
    final references = wire['visited_references_at_rejection'];
    if (limit is! int ||
        cells is! int ||
        references is! int ||
        limit <= 0 ||
        cells <= limit ||
        references <= 0) {
      return null;
    }
    return PineLogicalCellLimit._(limit, cells, references);
  }
}

final class PineDiagnostic implements Exception {
  const PineDiagnostic(
    this.phase,
    this.message, {
    this.line,
    this.column,
    this.updateIndex,
    this.logicalCellLimit,
  });

  factory PineDiagnostic.fromWire(Object? wire) {
    final map = _map(wire);
    return PineDiagnostic(
      map['phase'] as String,
      map['message'] as String,
      line: map['line'] as int?,
      column: map['column'] as int?,
      updateIndex: map['update_index'] as int?,
      logicalCellLimit: PineLogicalCellLimit._fromWire(map['resource']),
    );
  }

  final String phase, message;
  final int? line, column, updateIndex;

  /// The visited prefix when a v2 worker rejects; not a complete census.
  final PineLogicalCellLimit? logicalCellLimit;

  @override
  String toString() => 'Pine $phase: $message';
}

final class PineCancelled implements Exception {
  const PineCancelled();

  @override
  String toString() => 'Pine execution cancelled';
}

final class PineDrawing {
  PineDrawing.fromWire(Object? raw) : values = _map(_freeze(raw));
  final Map<String, Object?> values;

  String get kind => values['kind'] as String;
  String? get xloc => values['xloc'] as String?;
  int? get x1 => values['x1'] as int?;
  int? get x2 => values['x2'] as int?;
  num? get y1 => values['y1'] as num?;
  num? get y2 => values['y2'] as num?;
}

final class PineDrawingOutput {
  PineDrawingOutput.fromWire(Object? wire)
    : visible = wire == null
          ? const []
          : List.unmodifiable(
              (_map(wire)['visible'] as List<Object?>).map(
                PineDrawing.fromWire,
              ),
            ),
      retainedTrace = wire == null
          ? const []
          : List.unmodifiable(
              (_map(wire)['retained_trace'] as List<Object?>).map(
                (v) => _map(_freeze(v)),
              ),
            );

  // No chart coupling: the preview consumer decides how to map a timestamp
  // or bar index to a canvas position. Styles and text remain in values.
  final List<PineDrawing> visible;
  final List<Map<String, Object?>> retainedTrace;
}

final class PineResult {
  PineResult.fromWire(
    Object? wire, {
    required PineMode expectedMode,
    int expectedVersion = 1,
  }) {
    final map = _map(wire);
    if (map['version'] != expectedVersion || map['ok'] is! bool) {
      throw const FormatException('Unexpected Pine wire version');
    }
    if (map['ok'] == false) throw PineDiagnostic.fromWire(map['error']);
    final cursorRaw = _map(map['cursor']);
    if (cursorRaw['mode'] != expectedMode.name) {
      throw const FormatException('Unexpected Pine cursor mode');
    }
    final digest = RegExp('^[a-f0-9]{64}\$');
    outputSha256 = map['output_sha256'] as String;
    sourceSha256 = map['source_sha256'] as String;
    if (!digest.hasMatch(outputSha256) || !digest.hasMatch(sourceSha256)) {
      throw const FormatException('Invalid Pine digest');
    }
    cursor = _map(_freeze(cursorRaw));
    timing = _map(_freeze(map['timing']));
    events = List.unmodifiable(
      ((map['events'] as List<Object?>?) ?? const []).map(
        (v) => _map(_freeze(v)),
      ),
    );
    drawings = PineDrawingOutput.fromWire(map['drawings']);
  }

  late final String outputSha256, sourceSha256;
  late final Map<String, Object?> cursor, timing;
  late final List<Map<String, Object?>> events;
  late final PineDrawingOutput drawings;
}
