import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_research_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tradelab.preview.quantResearch');
  const generation = 'android-generation-fixed-01';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('admission denial does not start a worker', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (method) async {
      calls.add(method.method);
      return 'runtime_unqualified';
    });
    await expectLater(
        PreviewQuantResearchTransport.launchAndroid(),
        throwsA(isA<PreviewQuantResearchError>()
            .having((e) => e.code, 'code', 'runtime_unqualified')));
    expect(calls, ['preflight']);
  });

  test('fixed service, generation custody, bounded UTF8 and clean retirement',
      () async {
    var available = Completer<String?>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (method) async {
      calls.add(method.method);
      switch (method.method) {
        case 'preflight':
          expect(method.arguments, isNull);
          return 'ready';
        case 'launch':
          expect(method.arguments, isNull);
          return generation;
        case 'receive':
          expect(method.arguments, generation);
          return available.future;
        case 'send':
          final packet = method.arguments as Map;
          expect(packet.keys.toSet(), {'generation', 'line'});
          expect(packet['generation'], generation);
          final read = available;
          available = Completer<String?>();
          final request = jsonDecode(packet['line'] as String) as Map;
          expect(request, {'id': 1, 'op': 'read', 'intent': 'بحث'});
          read.complete(jsonEncode({
            'id': 1,
            'result': {'state': 'complete'}
          }));
          return null;
        case 'close':
          expect(method.arguments, generation);
          if (!available.isCompleted) available.complete();
          return null;
        default:
          fail('Unexpected channel method ${method.method}');
      }
    });

    final wire = await PreviewQuantResearchTransport.launchAndroid();
    await expectLater(
        wire.request('start', {'source': List.filled(17000, 'ب').join()}),
        throwsA(isA<PreviewQuantResearchError>()
            .having((e) => e.code, 'code', 'bad_input')));
    expect(
        await wire.request('read', {'intent': 'بحث'}), {'state': 'complete'});
    await Future.wait([wire.close(), wire.close()]);
    expect(calls.where((item) => item == 'close'), hasLength(1));
    expect(calls.where((item) => item == 'send'), hasLength(1));
    await expectLater(
        wire.request('list'), throwsA(isA<PreviewQuantResearchError>()));
  });

  test('uncorrelated response aborts the lease instead of applying a report',
      () async {
    final available = Completer<String?>();
    final retired = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (method) async {
      switch (method.method) {
        case 'preflight':
          return 'ready';
        case 'launch':
          return generation;
        case 'receive':
          return available.future;
        case 'send':
          available.complete('{"id":73,"result":{"state":"complete"}}');
          return null;
        case 'close':
          retired.complete();
          return null;
      }
      fail('Unexpected: ${method.method}');
    });
    final wire = await PreviewQuantResearchTransport.launchAndroid();
    await expectLater(
        wire.request('list'),
        throwsA(isA<PreviewQuantResearchError>()
            .having((e) => e.code, 'code', 'worker_lost')));
    await retired.future;
    await wire.close();
  });
}
