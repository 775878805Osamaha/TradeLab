import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_code_editor.dart';

PineSourceController at(String source) {
  final caret = source.indexOf('|');
  return PineSourceController(text: source.replaceFirst('|', ''))
    ..selection = TextSelection.collapsed(offset: caret);
}

void main() {
  test('local completion ranks prior globals and replaces only the token', () {
    final c = at('plotSlow = 1\r\nvar float plotFast = 2\r\nplotFa|xx\r\n');
    addTearDown(c.dispose);
    expect(c.suggestions, ['plotFast']);
    expect(c.applySuggestion('plotFast'), isTrue);
    expect(c.text, 'plotSlow = 1\r\nvar float plotFast = 2\r\nplotFast\r\n');

    final ranking = at('plotSlow = 1\nplotFast = 2\nplo|');
    addTearDown(ranking.dispose);
    expect(ranking.suggestions, ['plotFast', 'plotSlow', 'plot', 'plotshape']);
  });

  test('local completion refuses unobserved or ambiguous declarations', () {
    for (final source in [
      'if true\n    myHidden = 2\nmy|',
      'plot(\nmyNested = 1\n)\nmy|',
      'myGone = // no expression\nmy|',
      'myCompare == 1\nmy|',
      'myFunction => 1\nmy|',
      'myValue = my|\n',
      'myStillOpen = 1 + // unfinished\nmy|',
      'myQuote = "unfinished\nmy|',
      'my|\nmyFuture = 1\n',
      '// myComment = 1\nmy|',
      'myCode = 1\n// my|',
      'myCode = 1\nplot("my|")',
      'myCode = 1\nobj.my|',
    ]) {
      final c = at(source);
      expect(c.suggestions, isEmpty, reason: source);
      c.dispose();
    }
    final quoted = at('myAlpha = "[" // (\nmy|');
    addTearDown(quoted.dispose);
    expect(quoted.suggestions, ['myAlpha']);
  });

  test('completes verified engine function names in a partial namespace token',
      () {
    final plain = at('plot(ta.supe|oops(3.0, 10))');
    addTearDown(plain.dispose);
    expect(plain.suggestions, ['ta.supertrend']);
    expect(plain.applySuggestion('ta.supertrend'), isTrue);
    expect(plain.text, 'plot(ta.supertrend(3.0, 10))');
    final missing = at('plot(ta.adx|)');
    addTearDown(missing.dispose);
    expect(missing.suggestions, isEmpty);
  });
}
