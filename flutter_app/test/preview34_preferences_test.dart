import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_preferences.dart';

void main() {
  test('preview theme and locale round-trip without account or market values',
      () {
    final encoded =
        const Preview34Preferences(dark: true, language: 'en').encode();
    final restored = Preview34Preferences.decode(encoded);
    expect(restored.dark, isTrue);
    expect(restored.language, 'en');
    expect(encoded, '{"version":1,"dark":true,"language":"en"}');
  });

  test('unsupported or corrupt preferences fall back without throwing', () {
    for (final source in <String?>[
      null,
      '{',
      '{"version":4,"dark":true,"language":"en"}',
      '{"version":1,"dark":true,"language":"de"}',
      '{"version":1,"dark":"true","language":"en"}',
    ]) {
      final restored = Preview34Preferences.decode(source);
      expect(restored.dark, isFalse);
      expect(restored.language, 'ar');
    }
  });
}
