import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_model_providers.dart';

Map<String, dynamic> _snapshot(int revision,
        {String model = 'fixture:1', String role = 'SCOUT', int tokens = 128}) =>
    {
      'schema': 'tradelab.quant.local-provider-draft.v1',
      'provider': 'ollama',
      'revision': revision,
      'model': revision == 0 ? null : model,
      'role': revision == 0 ? null : role,
      'planned_tokens': revision == 0 ? 0 : tokens,
      'request_token_limit': 0,
      'inference_allowed': false,
    };

Future<void> _show(WidgetTester tester, String lang,
    Future<QuantProviderDraft> Function(String, Map<String, Object?>) draft) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(520, 2100);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Preview34QuantModelProviderScreen(
      // No worker, network requests, inference or token budget.
      requestDraft: draft,
      checkLocal: () async => QuantOllamaProbeResult(
          QuantOllamaProbeStatus.available, Duration.zero, DateTime.now().toUtc(),
          models: const ['fixture:2']),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  final read = find.byKey(const ValueKey('quant-provider-draft-read'));
  final save = find.byKey(const ValueKey('quant-provider-draft-save'));
  final conflict = find.byKey(const ValueKey('quant-provider-draft-conflict'));
  final revision = find.byKey(const ValueKey('quant-provider-draft-revision'));

  test('an empty model plan requires explicit nulls and the exact schema', () {
    expect(QuantProviderDraft.decode(_snapshot(0)).revision, 0);
    for (final field in ['model', 'role']) {
      final invalid = _snapshot(0)..remove(field);
      invalid['unknown_capability'] = true;
      expect(() => QuantProviderDraft.decode(invalid), throwsFormatException);
    }
    expect(QuantProviderDraft.decode(_snapshot(0x7fffffff)).canAdvance, isFalse);
    expect(() => QuantProviderDraft.decode(_snapshot(0x80000000)), throwsFormatException);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('$lang rejects fresh replies containing stale or conflicting plan data',
        (tester) async {
      final requests = <String>[];
      final replies = [
        _snapshot(4),
        _snapshot(3),
        _snapshot(4, role: 'SHILL'),
        _snapshot(4, tokens: 256),
        _snapshot(4, model: 'fixture:other'),
        _snapshot(0),
        _snapshot(4),
        _snapshot(5, model: 'fixture:updated'),
      ];
      await _show(tester, lang, (op, _) async {
        requests.add(op);
        return QuantProviderDraft.decode(replies.removeAt(0));
      });
      Future<void> reload() async {
        await tester.tap(read);
        await tester.pumpAndSettle();
      }
      await reload();
      expect(tester.widget<Text>(revision).data, contains('4'));
      for (var i = 0; i < 5; i++) {
        await reload();
        expect(conflict, findsOneWidget);
        expect(tester.widget<Text>(conflict).data,
            contains(lang == 'ar' ? 'متعارضة' : 'conflicting'));
        expect(revision, findsNothing);
        expect(save, findsNothing);
      }
      await reload();
      expect(conflict, findsNothing);
      expect(tester.widget<Text>(revision).data, contains('4'));
      await reload();
      expect(tester.widget<Text>(revision).data, contains('5'));
      expect(find.textContaining('fixture:updated'), findsOneWidget);
      expect(requests, List.filled(8, 'provider_draft_read'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('uncertain save requires an explicit read and never repeats the write',
      (tester) async {
    final requests = <String>[];
    final writes = <Map<String, Object?>>[];
    final first = Completer<QuantProviderDraft>();
    final reads = [
      _snapshot(4),
      _snapshot(3),
      _snapshot(5, model: 'fixture:2'),
    ];
    await _show(tester, 'en', (op, args) async {
      requests.add(op);
      if (op == 'provider_draft_save') {
        writes.add(args);
        return first.future;
      }
      return QuantProviderDraft.decode(reads.removeAt(0));
    });
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap(read);
    await tap(find.byKey(const ValueKey('quant-ollama-check')));
    await tap(find.byKey(const ValueKey('quant-ollama-inspect')));
    await tap(find.text('fixture:2'));
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reload the plan'), findsOneWidget);
    expect(save, findsNothing);
    await tap(read);
    expect(conflict, findsOneWidget);
    await tap(read);
    expect(conflict, findsNothing);
    expect(save, findsNothing);
    expect(tester.widget<Text>(revision).data, 'Plan revision 5');
    first.complete(QuantProviderDraft.decode(_snapshot(5, model: 'fixture:2')));
    await tester.pumpAndSettle();
    expect(requests, [
      'provider_draft_read', 'provider_draft_save',
      'provider_draft_read', 'provider_draft_read',
    ]);
    expect(writes.single, {
      'provider': 'ollama', 'model': 'fixture:2',
      'role': 'SCOUT', 'planned_tokens': 128, 'revision': 4,
    });
    expect(find.text('Execution limit: 0 tokens'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
