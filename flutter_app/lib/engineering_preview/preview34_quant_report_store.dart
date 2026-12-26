import 'dart:convert';
import '../data/secure_record_queue.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef PreviewQuantWindowId = (String, int, int);

/// Summary only. No candles, credentials, strategies or broker/account data.
@immutable
final class PreviewQuantWindow {
  const PreviewQuantWindow({
    required this.interval,
    required this.firstClose,
    required this.lastClose,
    required this.samples,
    required this.btc,
    required this.eth,
    required this.correlation,
  });

  final String interval;
  final int firstClose, lastClose, samples;
  final double btc, eth;
  final double? correlation;

  PreviewQuantWindowId get id => (interval, firstClose, lastClose);

  bool get isValid {
    final size = switch (interval) { '5m' => 300000, '15m' => 900000, _ => 0 };
    final r = correlation;
    return size > 0 &&
        firstClose > 0 &&
        lastClose <= 253402300799999 &&
        firstClose % size == 0 &&
        lastClose - firstClose == samples * size &&
        samples >= 7 &&
        samples <= 255 &&
        btc.isFinite &&
        eth.isFinite &&
        (r == null || (r.isFinite && r.abs() <= 1));
  }
}

/// An explicitly pinned historical summary. This contains no source rows.
@immutable
final class PreviewQuantReport {
  const PreviewQuantReport(this.window, this.pinnedAtUtc);
  final PreviewQuantWindow window;
  final int pinnedAtUtc;
}

enum PreviewQuantReportState { unread, loading, ready, unavailable }

enum PreviewQuantReportResult {
  saved,
  removed,
  existing,
  missing,
  full,
  busy,
  unavailable,
  invalid
}

/// Versioned local-only summary storage. An invalid record never produces UI
/// output or gets overwritten implicitly. Writes are serialized and become
/// visible only after storage accepts the complete replacement.
class PreviewQuantReportStore extends ChangeNotifier {
  PreviewQuantReportStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    DateTime Function() clock = DateTime.now,
  })  : _storage = storage,
        _clock = clock;

  static const storageKey = 'tradelab-preview-spot-quant-reports-v1';
  static const maxReports = 8;
  static const _maxPayloadChars = 8192;
  static const _maxUtc = 253402300799999;
  static const _envelope = {'version', 'source', 'reports'};
  static const _fields = {
    'interval',
    'firstClose',
    'lastClose',
    'samples',
    'btc',
    'eth',
    'correlation',
    'pinnedAtUtc',
  };
  final FlutterSecureStorage _storage;
  final DateTime Function() _clock;
  List<PreviewQuantReport> _reports = const [];
  List<PreviewQuantReport> get reports =>
      _state == PreviewQuantReportState.ready ? _reports : const [];
  var _state = PreviewQuantReportState.unread;
  PreviewQuantReportState get state => _state;
  String? _snapshot;
  bool _writing = false;
  bool get writing => _writing;
  bool _disposed = false;

  static bool _keys(Map object, Set<String> expected) =>
      object.length == expected.length && expected.every(object.containsKey);

  static List<PreviewQuantReport> _decode(String? text, int now) {
    if (text == null) return const [];
    if (now < 1 || now > _maxUtc) throw const FormatException('Report clock');
    if (text.length > _maxPayloadChars)
      throw const FormatException('Report storage size');
    final data = jsonDecode(text);
    if (data is! Map ||
        !_keys(data, _envelope) ||
        data['source'] != 'BINANCE_SPOT_BTCUSDT_ETHUSDT' ||
        data['version'] is! int ||
        data['version'] != 1) {
      throw const FormatException('Report storage version');
    }
    final rows = data['reports'];
    if (rows is! List || rows.length > maxReports) {
      throw const FormatException('Report storage count');
    }
    final out = <PreviewQuantReport>[];
    final ids = <PreviewQuantWindowId>{};
    for (final row in rows) {
      if (row is! Map || !_keys(row, _fields)) {
        throw const FormatException('Unexpected report fields');
      }
      final window = PreviewQuantWindow(
        interval: row['interval'] as String,
        firstClose: row['firstClose'] as int,
        lastClose: row['lastClose'] as int,
        samples: row['samples'] as int,
        btc: (row['btc'] as num).toDouble(),
        eth: (row['eth'] as num).toDouble(),
        correlation: (row['correlation'] as num?)?.toDouble(),
      );
      final pinned = row['pinnedAtUtc'] as int;
      if (!window.isValid ||
          !ids.add(window.id) ||
          pinned < window.lastClose ||
          pinned > now) {
        throw const FormatException('Invalid report scope or identity');
      }
      out.add(PreviewQuantReport(window, pinned));
    }
    return List.unmodifiable(out);
  }

  static String _encode(List<PreviewQuantReport> reports) => jsonEncode({
        'version': 1,
        'source': 'BINANCE_SPOT_BTCUSDT_ETHUSDT',
        'reports': [
          for (final item in reports)
            {
              'interval': item.window.interval,
              'firstClose': item.window.firstClose,
              'lastClose': item.window.lastClose,
              'samples': item.window.samples,
              'btc': item.window.btc,
              'eth': item.window.eth,
              'correlation': item.window.correlation,
              'pinnedAtUtc': item.pinnedAtUtc,
            },
        ],
      });

  Future<void> load() async {
    if (_disposed ||
        _writing ||
        _state == PreviewQuantReportState.loading ||
        _state == PreviewQuantReportState.ready) return;
    _state = PreviewQuantReportState.loading;
    notifyListeners();
    try {
      final snapshot = await SecureRecordQueue.run(storageKey,
          () => _storage.read(key: storageKey));
      final reports = _decode(snapshot,
          _clock().millisecondsSinceEpoch);
      if (_disposed) return;
      _snapshot = snapshot;
      _reports = reports;
      _state = PreviewQuantReportState.ready;
    } on Object {
      if (_disposed) return;
      _state = PreviewQuantReportState.unavailable;
    }
    notifyListeners();
  }

  Future<PreviewQuantReportResult> pin(PreviewQuantWindow window) async {
    if (_disposed || _writing || _state == PreviewQuantReportState.loading) {
      return PreviewQuantReportResult.busy;
    }
    if (_state != PreviewQuantReportState.ready)
      return PreviewQuantReportResult.unavailable;
    if (!window.isValid) return PreviewQuantReportResult.invalid;
    if (_reports.any((entry) => entry.window.id == window.id)) {
      return PreviewQuantReportResult.existing;
    }
    if (_reports.length >= maxReports) return PreviewQuantReportResult.full;
    final pinned = _clock().millisecondsSinceEpoch;
    if (pinned < window.lastClose || pinned > _maxUtc)
      return PreviewQuantReportResult.invalid;
    return await _write([PreviewQuantReport(window, pinned), ..._reports])
        ? PreviewQuantReportResult.saved
        : PreviewQuantReportResult.unavailable;
  }

  Future<PreviewQuantReportResult> remove(PreviewQuantWindowId id) async {
    if (_disposed || _writing || _state == PreviewQuantReportState.loading) {
      return PreviewQuantReportResult.busy;
    }
    if (_state != PreviewQuantReportState.ready)
      return PreviewQuantReportResult.unavailable;
    final next = _reports.where((entry) => entry.window.id != id).toList();
    if (next.length == _reports.length) return PreviewQuantReportResult.missing;
    return await _write(next)
        ? PreviewQuantReportResult.removed
        : PreviewQuantReportResult.unavailable;
  }

  Future<bool> _write(List<PreviewQuantReport> next) async {
    _writing = true;
    notifyListeners();
    try {
      final text = _encode(next);
      if (text.length > _maxPayloadChars) return false;
      await SecureRecordQueue.run(storageKey, () async {
        final current = await _storage.read(key: storageKey);
        if (_disposed || current != _snapshot) {
          throw StateError('Reload changed reports before saving');
        }
        await _storage.write(key: storageKey, value: text);
        _snapshot = text;
      });
      if (_disposed) return false;
      _reports = List.unmodifiable(next);
      return true;
    } on Object {
      // Storage may have committed before raising an error. Re-read authority
      // before allowing another mutation rather than losing a prior report.
      if (!_disposed) _state = PreviewQuantReportState.unavailable;
      return false;
    } finally {
      if (!_disposed) {
        _writing = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
