import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/secure_record_queue.dart';
import '../replay/replay_checkpoint.dart';
import 'chart_layout_library.dart';

/// One instance per chart. A failed or stale restore requires another read.
/// Serialize even across chart remounts, but never share a screen's snapshot.
class ChartLocalRecords {
  ChartLocalRecords(this.storage);
  final FlutterSecureStorage storage;
  static const replayKey = 'tradelab-replay-checkpoint-v1';
  String? _seen;
  bool _ready = false;

  Future<ReplayCheckpoint?> restore() => SecureRecordQueue.run(replayKey, () async {
    _ready = false;
    final raw = await storage.read(key: replayKey);
    final value = ReplayCheckpoint.tryRead(raw);
    if (raw != null && value == null) throw const FormatException('Checkpoint unavailable');
    _seen = raw;
    _ready = true;
    return value;
  });

  Future<void> checkpoint(String scope, String? encoded) =>
      SecureRecordQueue.run(replayKey, () async {
    if (!_ready) return;
    if (encoded != null && ReplayCheckpoint.tryRead(encoded)?.scope != scope) {
      throw const FormatException('Wrong checkpoint scope');
    }
    _ready = false;
    final current = await storage.read(key: replayKey);
    if (current != _seen) throw StateError('Checkpoint changed');
    if (encoded == null) {
      // Existing training retirement policy, restricted to this exact proof.
      if (current != null && ReplayCheckpoint.tryRead(current)?.scope == scope) {
        await storage.delete(key: replayKey);
        _seen = null;
      }
    } else if (current != encoded) {
      await storage.write(key: replayKey, value: encoded);
      _seen = encoded;
    }
    _ready = true;
  });

  Future<String?> layouts() => SecureRecordQueue.run(ChartLayoutLibrary.storageKey,
      () => storage.read(key: ChartLayoutLibrary.storageKey));

  Future<void> saveLayouts(String? observed, ChartLayoutLibrary updated,
      bool Function() active) async {
    ChartLayoutLibrary.decode(observed);
    final next = updated.encode();
    ChartLayoutLibrary.decode(next);
    await SecureRecordQueue.replace(storage, ChartLayoutLibrary.storageKey,
        observed, next, active);
  }
}
