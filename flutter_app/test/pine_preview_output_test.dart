import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_editor_preview.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime.dart';

void main() {
  testWidgets('preview displays wire drawing metadata without a chart', (
    tester,
  ) async {
    final input = PineResult.fromWire(<String, Object?>{
      'version': 1,
      'ok': true,
      'output_sha256': '0' * 64,
      'source_sha256': '1' * 64,
      'cursor': <String, Object?>{'updates': 3, 'mode': 'replay'},
      'timing': <String, Object?>{},
      'drawings': <String, Object?>{
        'visible': <Object?>[
          <String, Object?>{
            'kind': 'line',
            'id': 1,
            'xloc': 'xloc.bar_time',
            'width': 3,
            'color': '#CC000088',
            'style': 'line.style_dotted',
          },
        ],
        'retained_trace': <Object?>[],
      },
    }, expectedMode: PineMode.replay);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PinePreviewOutput(result: input)),
      ),
    );
    expect(find.text('التحديثات: 3'), findsOneWidget);
    expect(find.text('الرسومات الظاهرة: 1'), findsOneWidget);
    expect(find.textContaining('xloc.bar_time'), findsOneWidget);
    expect(find.textContaining('#CC000088'), findsOneWidget);
    expect(find.textContaining('line.style_dotted'), findsOneWidget);
  });
}
