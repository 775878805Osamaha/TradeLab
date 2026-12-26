import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// One device-local, short-lived proof for returning from the browser.
/// This store never accepts invitation URLs, handoff tickets, session tokens,
/// provider credentials, or account identifiers.
abstract interface class PreviewCTraderPendingReturnStore {
  Future<String?> read();
  Future<void> write(String pending);
  Future<void> clear();
}

final class SecurePreviewCTraderPendingReturnStore
    implements PreviewCTraderPendingReturnStore {
  const SecurePreviewCTraderPendingReturnStore([
    this.storage = const FlutterSecureStorage(),
  ]);
  final FlutterSecureStorage storage;
  static const recordKey = 'tradelab.ctrader.pending-return.owner.v1';

  @override
  Future<String?> read() => storage.read(key: recordKey);

  @override
  Future<void> write(String pending) => storage.write(key: recordKey, value: pending);

  @override
  Future<void> clear() => storage.delete(key: recordKey);
}
