import 'dart:convert';

import 'package:flutter/services.dart';

/// Owner-selected single documents only. This channel is implemented solely
/// by the isolated Android engineering host. No paths or URIs cross it.
final class PineSourceFiles {
  const PineSourceFiles();

  static const channelName = 'tradelab.preview.pineSourceFiles';
  static const maxBytes = 65536;
  static const _channel = MethodChannel(channelName);

  static bool _allowed(String text) =>
      text.trim().isNotEmpty &&
      !text.codeUnits.any((c) => c < 32 && c != 9 && c != 10 && c != 13);

  Future<String?> open() async {
    final value = await _channel.invokeMethod<Object>('open');
    if (value == null) return null;
    if (value is! Uint8List) {
      throw PlatformException(code: 'PINE_FILE_PROTOCOL');
    }
    final data = value;
    if (data.lengthInBytes > maxBytes) {
      throw PlatformException(code: 'PINE_TOO_LARGE');
    }
    final text = _decodeExact(data);
    if (!_allowed(text) || !identicalUtf8(data, utf8.encode(text))) {
      // Some UTF-8 readers remove a leading BOM. Refuse any silent byte
      // change so importing and exporting accepted files can be lossless.
      throw const FormatException('Invalid exact UTF-8 Pine source');
    }
    return text;
  }

  Future<bool> create(String text) async {
    if (text.length > maxBytes) {
      throw PlatformException(code: 'PINE_TOO_LARGE');
    }
    if (!_allowed(text)) throw const FormatException('Invalid Pine source');
    final data = utf8.encode(text);
    if (data.length > maxBytes) {
      throw PlatformException(code: 'PINE_TOO_LARGE');
    }
    if (_decodeExact(data) != text) {
      throw const FormatException('Invalid exact UTF-8 Pine source');
    }
    final value =
        await _channel.invokeMethod<Object>('create', Uint8List.fromList(data));
    if (value == null || value == false) return false;
    if (value is! bool) throw PlatformException(code: 'PINE_FILE_PROTOCOL');
    return value;
  }

  static String _decodeExact(List<int> data) {
    final text = utf8.decode(data, allowMalformed: false);
    // Dart's UTF-8 decoder removes the leading UTF-8 BOM; retain it so
    // explicitly imported bytes survive an exact source-only export.
    final hasBom = data.length >= 3 &&
        data[0] == 0xef &&
        data[1] == 0xbb &&
        data[2] == 0xbf;
    return hasBom ? '\uFEFF$text' : text;
  }

  static bool identicalUtf8(List<int> first, List<int> second) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; ++i) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }
}
