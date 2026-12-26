import 'dart:convert';

import '../data/secure_record_queue.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final class Preview34Preferences {
  const Preview34Preferences({this.dark = false, this.language = 'ar'});
  final bool dark;
  final String language;

  static Preview34Preferences decode(String? persisted) =>
      checked(persisted) ?? const Preview34Preferences();

  static Preview34Preferences? checked(String? persisted) {
    if (persisted == null) return const Preview34Preferences();
    try {
      final value = jsonDecode(persisted);
      if (value is Map && value.length == 3 && value['version'] is int &&
          value['version'] == 1 &&
          value['dark'] is bool &&
          const ['ar', 'en'].contains(value['language'])) {
        return Preview34Preferences(
            dark: value['dark'] as bool, language: value['language'] as String);
      }
    } on FormatException {
      // A damaged preference never disables the chart.
    }
    return null;
  }

  String encode() =>
      jsonEncode({'version': 1, 'dark': dark, 'language': language});
}

/// Separate namespace. Does not open broker OAuth or read credentials.
final class Preview34PreferenceStore {
  const Preview34PreferenceStore({this.storage = const FlutterSecureStorage()});
  final FlutterSecureStorage storage;
  static const key = 'tradelab-preview34-ui-preferences-v1';
  Future<Preview34Preferences> load() => SecureRecordQueue.run(key, () async =>
      Preview34Preferences.decode(await storage.read(key: key)));

  Future<void> save(Preview34Preferences value) => SecureRecordQueue.run(key, () async {
    final raw = await storage.read(key: key);
    final encoded = value.encode();
    if (Preview34Preferences.checked(raw) == null ||
        Preview34Preferences.checked(encoded) == null) {
      throw const FormatException('Unsupported display preferences');
    }
    if (raw != encoded) await storage.write(key: key, value: encoded);
  });
}
