import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'pine_models.dart';

typedef PineRunLog = ({
  int openUtcMs,
  int barIndex,
  bool confirmed,
  String text
});

/// Display-only selection from the existing event receipt. No fresh worker
/// request, new wire fields, persisted script output, or inferred severity.
final class PineRunLogTail {
  const PineRunLogTail._(this.entries, this.omitted);

  static const maxRows = 64;
  static const maxUtf8Bytes = 16 * 1024;
  static const _latestDateMs = 253402300799999;
  static final _displayControls = RegExp(
    r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]',
  );

  final List<PineRunLog> entries;
  final bool omitted;

  /// A summary has no events and returns null, unlike an event run with
  /// positively verified zero messages.
  static PineRunLogTail? fromRun(PineResult run) {
    final events = run.events;
    if (events.isEmpty) return null;
    var bytes = 0;
    var omitted = false;
    final newestFirst = <PineRunLog>[];
    scan:
    for (final event in events.reversed) {
      final tick = event['tick'];
      final open = event['time'];
      if (tick is! Map ||
          open is! int ||
          open < 0 ||
          open > _latestDateMs ||
          tick['confirmed'] is! bool ||
          tick['bar_index'] is! int ||
          (tick['bar_index'] as int) < 0 ||
          tick['logs'] is! List) {
        return null;
      }
      final logs = tick['logs'] as List;
      for (final message in logs.reversed) {
        if (message is! String) return null;
        if (newestFirst.length == maxRows) {
          omitted = true;
          break scan;
        }
        final clean = message.replaceAll(_displayControls, '');
        final size = utf8.encode(clean).length;
        if (size > maxUtf8Bytes - bytes) {
          omitted = true;
          break scan;
        }
        bytes += size;
        newestFirst.add((
          openUtcMs: open,
          barIndex: tick['bar_index'] as int,
          confirmed: tick['confirmed'] as bool,
          text: clean,
        ));
      }
    }
    return PineRunLogTail._(List.unmodifiable(newestFirst.reversed), omitted);
  }
}

/// An editor may only observe the retained run of its unchanged chart lane.
/// Retirement takes effect synchronously even when notification must wait for
/// a chart rebuild or lifecycle callback to finish.
final class PineRunLogLease extends ChangeNotifier {
  PineRunLogLease(this._read);

  final PineRunLogTail? Function() _read;
  bool _retired = false;
  bool _closed = false;

  PineRunLogTail? read() => _retired || _closed ? null : _read();

  void retire() {
    if (_retired || _closed) return;
    _retired = true;
    scheduleMicrotask(() {
      if (!_closed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
