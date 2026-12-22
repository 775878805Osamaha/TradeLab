import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_model_providers.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_research_transport.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Map<String, dynamic> _workerReply() => {
  'schema': 'tradelab.quant.provider-policy.v1',
  'providers': <String, dynamic>{
    for (final p in QuantModelProvider.values)
      p.name: p == QuantModelProvider.ollama
          ? 'local_unverified'
          : 'remote_disabled',
  },
  'inference_allowed': false,
  'credential_inputs_allowed': false,
  'request_token_limit': 0,
};

void main() {
  testWidgets('probe deadline rejects late models and permits a new check', (tester) async {
    final delayed = Completer<QuantOllamaProbeResult>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Preview34QuantModelProviderScreen(
      checkLocal: () async {
        if (++calls == 1) return delayed.future;
        throw StateError('local unavailable');
      },
    )));
    final check = find.byKey(const ValueKey('quant-ollama-check'));
    await tester.tap(check);
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Check timed out'), findsOneWidget);
    delayed.complete(QuantOllamaProbeResult(QuantOllamaProbeStatus.available,
        Duration.zero, DateTime.utc(2026), models: const ['late-model']));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quant-ollama-inspect')), findsNothing);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(find.text('Local Ollama unreachable'), findsOneWidget);
    expect(calls, 2);
  });
  test(
    'actual Flutter to CPython worker returns the seven inspection policies',
    () async {
      final policy = await QuantProviderWorkerPolicy.check();
      expect(policy.admitted, QuantModelProvider.values.toSet());
    },
    skip: !PreviewQuantResearchTransport.enabled,
  );

  test(
    'strictly decodes only inspection-only policies for all seven adapters',
    () {
      final reply = _workerReply();
      expect(
        QuantProviderWorkerPolicy.decode(reply).admitted,
        QuantModelProvider.values.toSet(),
      );
      for (final change in [
        {'inference_allowed': true},
        {'credential_inputs_allowed': true},
        {'request_token_limit': 1},
        {'request_token_limit': 0.0},
        {
          'providers': {'ollama': 'local_unverified'},
        },
        {'key': 'must-not-be-present'},
      ]) {
        expect(
          () => QuantProviderWorkerPolicy.decode({...reply, ...change}),
          throwsFormatException,
        );
      }
    },
  );

  testWidgets(
    'worker policy check is explicit and failure clears prior proof',
    (tester) async {
      var checks = 0, catalog = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Preview34QuantModelProviderScreen(
            checkLocal: () async {
              catalog++;
              throw StateError('no Ollama probe was requested');
            },
            checkWorker: () async {
              if (++checks > 1) throw Exception('not ready');
              return QuantProviderWorkerPolicy.decode(_workerReply());
            },
          ),
        ),
      );
      final check = find.byKey(const ValueKey('quant-provider-worker-check'));
      expect(checks, 0);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(checks, 1);
      expect(find.textContaining('Request limit: 0 tokens'), findsOneWidget);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(checks, 2);
      expect(catalog, 0);
      expect(find.textContaining('Request limit: 0 tokens'), findsNothing);
      expect(find.textContaining('no authorization changed'), findsOneWidget);
    },
  );
  test('draft codec never turns a token plan into authority', () {
    final reply = <String, dynamic>{
      'schema': 'tradelab.quant.local-provider-draft.v1',
      'provider': 'ollama',
      'model': 'local-test:1',
      'role': 'SCOUT',
      'planned_tokens': 256,
      'revision': 1,
      'inference_allowed': false,
      'request_token_limit': 0,
    };
    expect(QuantProviderDraft.decode(reply).plannedTokens, 256);
    for (final bad in [
      {'inference_allowed': true},
      {'request_token_limit': 256},
      {'role': 'RISK'},
      {'provider': 'openai'},
      {'model': 'bad model name'},
      {'revision': 0},
    ]) {
      expect(
        () => QuantProviderDraft.decode({...reply, ...bad}),
        throwsFormatException,
      );
    }
  });

  testWidgets('loads the durable advisory plan without running a model', (
    tester,
  ) async {
    final observed = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Preview34QuantModelProviderScreen(
          checkLocal: () async => throw StateError('no model probe requested'),
          requestDraft: (op, args) async {
            observed.add(op);
            expect(args, isEmpty);
            return QuantProviderDraft.decode({
              'schema': 'tradelab.quant.local-provider-draft.v1',
              'provider': 'ollama',
              'model': 'local-test:1',
              'role': 'SHILL',
              'planned_tokens': 128,
              'revision': 4,
              'inference_allowed': false,
              'request_token_limit': 0,
            });
          },
        ),
      ),
    );
    final check = find.byKey(const ValueKey('quant-provider-draft-read'));
    await tester.scrollUntilVisible(check, 240);
    await tester.ensureVisible(check);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(observed, ['provider_draft_read']);
    expect(find.textContaining('local-test:1'), findsOneWidget);
    expect(find.text('Execution limit: 0 tokens'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quant-provider-draft-save')),
      findsNothing,
    );
  });

  testWidgets('expired catalog cannot accept a selection from an open panel', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Preview34QuantModelProviderScreen(
      checkLocal: () async {
        calls++;
        return QuantOllamaProbeResult(QuantOllamaProbeStatus.available,
            Duration.zero, DateTime.now().toUtc(), models: const ['fixture:1']);
      },
    )));
    final check = find.byKey(const ValueKey('quant-ollama-check'));
    final inspect = find.byKey(const ValueKey('quant-ollama-inspect'));
    await tester.tap(check);
    await tester.pumpAndSettle();
    await tester.tap(inspect);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 2));
    await tester.tap(find.text('fixture:1'));
    await tester.pumpAndSettle();
    expect(find.text('fixture:1'), findsNothing);
    expect(find.text('Model list expired. Check again.'), findsOneWidget);
    expect(inspect, findsNothing);
    expect(calls, 1);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(inspect, findsOneWidget);
    expect(calls, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('worker timeout cannot clear a newer successful inspection', (tester) async {
    final first = Completer<QuantProviderWorkerPolicy>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Preview34QuantModelProviderScreen(
      checkWorker: () => ++calls == 1 ? first.future :
          Future.value(QuantProviderWorkerPolicy.decode(_workerReply())),
    )));
    final action = find.byKey(const ValueKey('quant-provider-worker-check'));
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.textContaining('no authorization changed'), findsOneWidget);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    first.completeError(StateError('retired inspection'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.textContaining('Request limit: 0 tokens'), findsOneWidget);
    expect(find.textContaining('no authorization changed'), findsNothing);
  });

  testWidgets('late plan read cannot roll back a newer revision', (tester) async {
    final first = Completer<QuantProviderDraft>();
    final ops = <String>[];
    QuantProviderDraft plan(int revision) => QuantProviderDraft.decode({
      'schema': 'tradelab.quant.local-provider-draft.v1',
      'provider': 'ollama', 'model': 'fixture:$revision', 'role': 'SCOUT',
      'planned_tokens': 256, 'revision': revision,
      'inference_allowed': false, 'request_token_limit': 0,
    });
    await tester.pumpWidget(MaterialApp(home: Preview34QuantModelProviderScreen(
      requestDraft: (op, args) {
        ops.add(op);
        return ops.length == 1 ? first.future : Future.value(plan(2));
      },
    )));
    final read = find.byKey(const ValueKey('quant-provider-draft-read'));
    await tester.scrollUntilVisible(read, 240);
    await tester.ensureVisible(read);
    await tester.tap(read);
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reload the plan'), findsOneWidget);
    await tester.ensureVisible(read);
    await tester.tap(read);
    await tester.pumpAndSettle();
    first.complete(plan(1));
    await tester.pumpAndSettle();
    expect(ops, ['provider_draft_read', 'provider_draft_read']);
    expect(find.textContaining('fixture:2'), findsOneWidget);
    expect(find.textContaining('fixture:1'), findsNothing);
    expect(find.text('Execution limit: 0 tokens'), findsOneWidget);
  });

  final visual = Platform.environment['TRADELAB_PROVIDER_RENDER'];
  if (visual != null) {
    for (final language in ['ar', 'en']) {
      testWidgets('captures the honest offline provider surface in $language', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final entry in {
          'ar': 'QUANT_AR_FONT',
          'en': 'QUANT_EN_FONT',
        }.entries) {
          final path = Platform.environment[entry.value];
          if (path == null) fail('Set ${entry.value} to render evidence');
          await (FontLoader('provider-${entry.key}')..addFont(
                Future.value(
                  ByteData.sublistView(File(path).readAsBytesSync()),
                ),
              ))
              .load();
        }
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
              language == 'ar' ? Brightness.light : Brightness.dark,
              fontFamily: 'provider-$language',
              fontFamilyFallback: const ['provider-en', 'provider-ar'],
            ),
            home: RepaintBoundary(
              key: key,
              child: Preview34QuantModelProviderScreen(
                checkWorker: PreviewQuantResearchTransport.enabled
                    ? QuantProviderWorkerPolicy.check
                    : null,
                checkLocal: () async => QuantOllamaProbeResult(
                  QuantOllamaProbeStatus.unavailable,
                  const Duration(milliseconds: 25),
                  DateTime.utc(2026, 12, 20),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (PreviewQuantResearchTransport.enabled) {
          final check = find.byKey(
            const ValueKey('quant-provider-worker-check'),
          );
          await tester.ensureVisible(check);
          await tester.runAsync(() async {
            await tester.tap(check);
            final end = Stopwatch()..start();
            while (end.elapsed < const Duration(seconds: 10) &&
                !find
                    .textContaining(
                      language == 'ar' ? 'حد الطلب: 0' : 'Request limit: 0',
                    )
                    .tryEvaluate()) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
              await tester.pump();
            }
          });
          expect(
            find.textContaining(
              language == 'ar' ? 'حد الطلب: 0' : 'Request limit: 0',
            ),
            findsOneWidget,
          );
        } else {
          await tester.tap(find.byKey(const ValueKey('quant-ollama-check')));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File('$visual/providers-linux-$language.png').writeAsBytesSync(
              bytes!.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            );
          } finally {
            image.dispose();
          }
        });
      });
    }
  }

  test(
    'strictly admits bounded model names without exposing payload fields',
    () {
      expect(
        QuantOllamaProbe.parseModelIndex(
          '{"models":[{"name":"z:latest"},{"name":"llama3.2:1b"},{"name":"z:latest"}]}',
        ),
        ['llama3.2:1b', 'z:latest'],
      );
      for (final bad in [
        '{}',
        '{"models":{}}',
        '{"models":[{"model":"other"}]}',
        '{"models":[{"name":"a\\n"}]}',
        '{"models":[{"name":"../a"}]}',
        '{"models":[{"name":"<html>"}]}',
      ]) {
        expect(
          () => QuantOllamaProbe.parseModelIndex(bad),
          throwsFormatException,
        );
      }
    },
  );

  test('worker model index is accepted only within the read-only contract', () {
    final accepted = <String, dynamic>{
      'schema': 'tradelab.quant.ollama-index.v1',
      'status': 'available',
      'elapsed_ms': 2,
      'models': ['llama3.2:1b'],
      'inference_allowed': false,
    };
    expect(QuantOllamaProbe.decode(accepted).models, ['llama3.2:1b']);
    for (final status in ['rejected', 'invalid', 'unavailable', 'timeout']) {
      final replied = QuantOllamaProbe.decode({
        ...accepted,
        'status': status,
        'models': <String>[],
      });
      expect(replied.status.name, status);
      expect(replied.models, isEmpty);
    }
    for (final change in <Map<String, dynamic>>[
      {'inference_allowed': true},
      {'models': <String>[]},
      {'models': List.filled(129, 'model')},
      {
        'models': ['a', 'a'],
      },
      {
        'models': ['<invalid>'],
      },
      {'elapsed_ms': 3001},
      {'redirect': '/must-not-follow'},
    ]) {
      expect(
        () => QuantOllamaProbe.decode({...accepted, ...change}),
        throwsFormatException,
      );
    }
  });

  testWidgets('English dark panel checks only on tap and labels probe limits', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: preview34Theme(Brightness.dark),
        home: Preview34QuantModelProviderScreen(
          checkLocal: () async {
            calls++;
            return QuantOllamaProbeResult(
              QuantOllamaProbeStatus.available,
              const Duration(milliseconds: 2),
              DateTime.utc(2026),
              models: const ['llama3.2:1b'],
            );
          },
        ),
      ),
    );
    expect(calls, 0);
    expect(find.text('Model providers'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quant-ollama-check')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Model list verified'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quant-ollama-inspect')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('llama3.2:1b'));
    await tester.pumpAndSettle();
    expect(find.text('llama3.2:1b'), findsOneWidget);
    expect(find.textContaining('does not verify inference'), findsOneWidget);
  });

  testWidgets(
    'Arabic light panel displays an actual failed check as a failure',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light),
          home: Preview34QuantModelProviderScreen(
            checkLocal: () async => QuantOllamaProbeResult(
              QuantOllamaProbeStatus.unavailable,
              Duration.zero,
              DateTime.utc(2026),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('مزودو النماذج'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('quant-ollama-check')));
      await tester.pumpAndSettle();
      expect(find.text('تعذر الاتصال بـOllama المحلي'), findsOneWidget);
      expect(find.byKey(const ValueKey('quant-ollama-inspect')), findsNothing);
    },
  );
}
