import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';

void main() {
  test('Pine gradient inserts only the selected color identifier', () {
    for (final version in [5, 6]) {
      final before = '//@version=$version\nindicator("تدرج")\nplot(close, color=';
      const args = '(close, 0, 100, color.blue, color.red))';
      final editor = PineSourceController(text: '${before}color.fro$args');
      addTearDown(editor.dispose);
      editor.selection = TextSelection.collapsed(
        offset: before.length + 'color.fro'.length,
      );
      expect(editor.suggestions, contains('color.from_gradient'));
      expect(editor.applySuggestion('color.from_gradient'), isTrue);
      expect(editor.text, '${before}color.from_gradient$args');
    }
  });
}
