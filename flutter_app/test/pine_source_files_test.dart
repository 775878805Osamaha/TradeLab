import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_source_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const service = PineSourceFiles();
  const channel = MethodChannel(PineSourceFiles.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const source = '\ufeff//@version=6\r\nindicator("اختبار 😀")\r\n';

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('exact UTF-8 bytes round-trip, including CRLF and BOM; no path crosses',
      () async {
    final bytes = Uint8List.fromList(utf8.encode(source));
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') {
        expect(call.arguments, isNull);
        return bytes;
      }
      expect(call.method, 'create');
      expect(call.arguments, isA<Uint8List>());
      expect(call.arguments, bytes);
      return true;
    });
    expect(await service.open(), source);
    expect(await service.create(source), isTrue);
  });

  test('cancellation does not produce a source or report a save', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await service.open(), isNull);
    expect(await service.create(source), isFalse);
  });

  test('malformed UTF-8, non-text bytes, and excessive UTF-8 fail closed',
      () async {
    for (final bytes in <List<int>>[
      [0xc3, 0x28],
      [65, 0, 66],
      utf8.encode('ع' * 32769),
    ]) {
      messenger.setMockMethodCallHandler(
          channel, (_) async => Uint8List.fromList(bytes));
      await expectLater(
        service.open(),
        throwsA(anyOf(isA<FormatException>(), isA<PlatformException>())),
      );
    }
    messenger.setMockMethodCallHandler(channel, (_) async {
      fail('validation must run before Android picker');
    });
    await expectLater(
        service.create('ع' * 32769), throwsA(isA<PlatformException>()));
    await expectLater(service.create('one\u0000two'), throwsFormatException);
  });
  test('rejects an invalid bridge response on both import and export',
      () async {
    messenger.setMockMethodCallHandler(channel, (_) async => {'unexpected': 1});
    final protocol = throwsA(isA<PlatformException>().having(
      (error) => error.code,
      'code',
      'PINE_FILE_PROTOCOL',
    ));
    await expectLater(service.open(), protocol);
    await expectLater(service.create(source), protocol);
  });

  test('a provider read-back failure never becomes a successful export',
      () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'PINE_EXPORT_NOT_VERIFIED');
    });
    await expectLater(
      service.create(source),
      throwsA(isA<PlatformException>().having(
        (error) => error.code,
        'code',
        'PINE_EXPORT_NOT_VERIFIED',
      )),
    );
  });
}
