import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engineering_preview/preview34_ui.dart';
import 'pine_models.dart';

enum _TokenKind {
  code,
  keyword,
  identifier,
  number,
  string,
  comment,
  directive,
}

typedef _Token = ({int start, int end, _TokenKind kind});

/// Lexical presentation and conservative, local completion. The worker
/// remains the authority for syntax, scopes, overloads, and versions.
class PineSourceController extends TextEditingController {
  PineSourceController({super.text});

  static const maxSourceLength = 65536;
  static const maxSuggestions = 6;
  static const _keywords = {
    'if',
    'else',
    'for',
    'while',
    'switch',
    'break',
    'continue',
    'in',
    'to',
    'by',
    'import',
    'export',
    'as',
    'type',
    'method',
    'enum',
    'var',
    'varip',
    'const',
    'simple',
    'series',
    'int',
    'float',
    'string',
    'bool',
    'color',
    'true',
    'false',
    'and',
    'or',
    'not',
    'matrix',
    'map',
    'array',
    'na',
  };

  // Syntax aid, not a claim that every API/version is implemented in the
  // isolated Pine engine. No inference from other users' code or network.
  static const _builtins = [
    'array.get',
    'array.new_float',
    'array.push',
    'bar_index',
    'barstate.isconfirmed',
    'close',
    'color.blue',
    'color.green',
    'color.new',
    'color.red',
    'fill',
    'high',
    'hline',
    'indicator',
    'input.bool',
    'input.float',
    'input.int',
    'input.source',
    'input.string',
    'label.new',
    'line.new',
    'low',
    'math.abs',
    'math.max',
    'math.min',
    'math.round',
    'nz',
    'open',
    'plot',
    'plotshape',
    'request.security',
    'strategy',
    'strategy.close',
    'strategy.entry',
    'strategy.exit',
    'ta.atr',
    'ta.bb',
    'ta.crossover',
    'ta.crossunder',
    'ta.dmi',
    'ta.ema',
    'ta.highest',
    'ta.lowest',
    'ta.macd',
    'ta.rsi',
    'ta.sma',
    'ta.stdev',
    'ta.supertrend',
    'ta.wma',
    'time',
    'timeframe.period',
    'volume',
  ];

  String? _cached;
  List<_Token> _tokens = const [];
  List<int> _lineStarts = const [0];
  List<({String name, int visibleAt})>? _declarations;

  // Only a narrow, unindented, single-line declaration. Omitting ambiguous
  // declarations is intentional: these hints are not compiler symbol data.
  static final _globalAssignment = RegExp(
    r'^(?:(?:var|varip|const|simple|series) +)*(?:(?:int|float|bool|string|color) +)?'
    r'([A-Za-z_][A-Za-z0-9_]*)[ \t]*=(?!=|>)[ \t]*(?!//)[^ \t\r\n]',
  );

  static final _continues = RegExp(
    r'(?:[-+*/%=:?,&|<>.^!~]|(?:^|\W)(?:and|or|not))$',
  );

  static bool _identifier(int ch) =>
      (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95;
  static bool _digit(int ch) => ch >= 48 && ch <= 57;
  static bool _name(int ch) => _identifier(ch) || _digit(ch);
  static bool _dottedName(int ch) => _name(ch) || ch == 46;

  void _lex() {
    final source = text;
    if (source == _cached) return;
    _cached = source;
    _lineStarts = [0];
    _tokens = [];
    _declarations = null;
    _bracketPartners = null;
    bool newline(int ch) => ch == 10 || ch == 13;

    for (var i = 0; i < source.length;) {
      final start = i;
      final ch = source.codeUnitAt(i++);
      var kind = _TokenKind.code;
      if (ch == 47 && i < source.length && source.codeUnitAt(i) == 47) {
        i++;
        while (i < source.length && !newline(source.codeUnitAt(i))) {
          i++;
        }
        kind = source.startsWith('//@version=', start)
            ? _TokenKind.directive
            : _TokenKind.comment;
      } else if (ch == 34 || ch == 39) {
        while (i < source.length && !newline(source.codeUnitAt(i))) {
          final next = source.codeUnitAt(i++);
          if (next == ch) break;
          if (next == 92 && i < source.length && !newline(source.codeUnitAt(i)))
            i++;
        }
        kind = _TokenKind.string;
      } else if (_identifier(ch)) {
        while (i < source.length && _name(source.codeUnitAt(i))) {
          i++;
        }
        final word = source.substring(start, i);
        kind = _keywords.contains(word)
            ? _TokenKind.keyword
            : _TokenKind.identifier;
      } else if (_digit(ch) ||
          (ch == 46 && i < source.length && _digit(source.codeUnitAt(i)))) {
        while (i < source.length &&
            (_digit(source.codeUnitAt(i)) || source.codeUnitAt(i) == 46)) {
          i++;
        }
        if (i < source.length &&
            (source.codeUnitAt(i) == 69 || source.codeUnitAt(i) == 101)) {
          var exponent = i + 1;
          if (exponent < source.length &&
              (source.codeUnitAt(exponent) == 43 ||
                  source.codeUnitAt(exponent) == 45))
            exponent++;
          final digits = exponent;
          while (exponent < source.length &&
              _digit(source.codeUnitAt(exponent))) {
            exponent++;
          }
          if (exponent > digits) i = exponent;
        }
        kind = _TokenKind.number;
      } else if (newline(ch)) {
        if (ch == 13 && i < source.length && source.codeUnitAt(i) == 10) i++;
        _lineStarts.add(i);
      }
      if (kind != _TokenKind.code) {
        _tokens.add((start: start, end: i, kind: kind));
      }
    }
  }

  Map<int, int>? _bracketPartners;

  Map<int, int> _indexBrackets() {
    final partners = <int, int>{};
    final stack = <(int, int)>[];
    var token = 0;
    for (var i = 0; i < text.length;) {
      while (token < _tokens.length && _tokens[token].end <= i) {
        token++;
      }
      if (token < _tokens.length && _tokens[token].start == i) {
        // The lexer emits only non-code tokens. Never navigate into them.
        i = _tokens[token].end;
        continue;
      }
      final ch = text.codeUnitAt(i);
      if (ch == 40 || ch == 91) {
        stack.add((i, ch == 40 ? 41 : 93));
      } else if (ch == 41 || ch == 93) {
        if (stack.isNotEmpty && stack.last.$2 == ch) {
          final (opener, _) = stack.removeLast();
          partners[opener] = i;
          partners[i] = opener;
        } else {
          // A malformed crossing invalidates the pending nesting.
          stack.clear();
        }
      }
      i++;
    }
    return partners;
  }

  /// A one-code-unit bracket range in Flutter's UTF-16 coordinates.
  /// This is editor assistance, not a Pine syntax or compilation result.
  TextRange? matchingBracket() {
    if (text.length > maxSourceLength ||
        !selection.isValid ||
        selection.end > text.length ||
        !value.composing.isCollapsed ||
        selection.end - selection.start > 1)
      return null;
    _lex();
    final partners = _bracketPartners ??= _indexBrackets();
    final start = selection.start;
    // Prefer a bracket directly under a collapsed caret, else just before it.
    final partner =
        partners[start] ?? (selection.isCollapsed ? partners[start - 1] : null);
    return partner == null ? null : TextRange(start: partner, end: partner + 1);
  }

  List<({String name, int visibleAt})> _discoverDeclarations() {
    final source = text;
    final declarations = <({String name, int visibleAt})>[];
    final expectedClosers = <int>[];
    var tokenIndex = 0;
    var balanced = true;
    for (var line = 0; line + 1 < _lineStarts.length; line++) {
      final start = _lineStarts[line];
      final next = _lineStarts[line + 1];
      final topLevel = balanced && expectedClosers.isEmpty;
      var codeEnd = next;
      var quoteClosed = true;
      for (var pos = start; pos < next;) {
        while (tokenIndex < _tokens.length && _tokens[tokenIndex].end <= pos) {
          tokenIndex++;
        }
        if (tokenIndex < _tokens.length && _tokens[tokenIndex].start == pos) {
          // Strings, comments, and identifier text cannot change grouping.
          final token = _tokens[tokenIndex];
          if (token.kind == _TokenKind.comment ||
              token.kind == _TokenKind.directive)
            codeEnd = token.start;
          if (token.kind == _TokenKind.string &&
              (token.end - token.start < 2 ||
                  source.codeUnitAt(token.start) !=
                      source.codeUnitAt(token.end - 1))) {
            quoteClosed = false;
          }
          pos = token.end;
          continue;
        }
        switch (source.codeUnitAt(pos++)) {
          case 40: // (
            expectedClosers.add(41);
          case 91: // [
            expectedClosers.add(93);
          case 41:
          case 93:
            if (expectedClosers.isEmpty ||
                expectedClosers.removeLast() != source.codeUnitAt(pos - 1)) {
              balanced = false;
            }
        }
      }
      if (topLevel && balanced && quoteClosed && expectedClosers.isEmpty) {
        final content = source.substring(start, codeEnd).trimRight();
        final match = _continues.hasMatch(content)
            ? null
            : _globalAssignment.firstMatch(content);
        final name = match?.group(1);
        if (name != null && !_keywords.contains(name)) {
          declarations.add((name: name, visibleAt: next));
        }
      }
    }
    return declarations;
  }

  int get lineCount {
    _lex();
    return _lineStarts.length;
  }

  int? offsetForLocation(int line, int column) {
    _lex();
    if (line < 1 || line > _lineStarts.length) return null;
    final start = _lineStarts[line - 1];
    var end = line == _lineStarts.length ? text.length : _lineStarts[line];
    while (end > start &&
        (text.codeUnitAt(end - 1) == 10 || text.codeUnitAt(end - 1) == 13)) {
      end--;
    }
    // The frontend's columns count Unicode code points, not UTF-16 units.
    var offset = start;
    for (var n = 1; n < column && offset < end; n++) {
      final ch = text.codeUnitAt(offset++);
      if (ch >= 0xd800 && ch <= 0xdbff && offset < end) {
        final low = text.codeUnitAt(offset);
        if (low >= 0xdc00 && low <= 0xdfff) offset++;
      }
    }
    return offset;
  }

  ({int start, int end, String prefix})? _completionTarget() {
    if (text.length > maxSourceLength ||
        !selection.isValid ||
        !selection.isCollapsed ||
        selection.extentOffset > text.length ||
        (value.isComposingRangeValid && !value.composing.isCollapsed))
      return null;
    _lex();
    final cursor = selection.extentOffset;
    if (_tokens.any(
      (t) =>
          t.start < cursor &&
          cursor <= t.end &&
          (t.kind == _TokenKind.comment ||
              t.kind == _TokenKind.directive ||
              t.kind == _TokenKind.string),
    ))
      return null;
    var start = cursor;
    while (start > 0 && _dottedName(text.codeUnitAt(start - 1))) {
      start--;
    }
    if (cursor - start < 2 || !_identifier(text.codeUnitAt(start))) return null;
    var end = cursor;
    while (end < text.length && _dottedName(text.codeUnitAt(end))) {
      end++;
    }
    return (start: start, end: end, prefix: text.substring(start, cursor));
  }

  List<String> get suggestions {
    final target = _completionTarget();
    if (target == null) return const [];
    final existing = text.substring(target.start, target.end);
    final suggestions = <String>{};
    bool add(String item) {
      if (item != existing && item.startsWith(target.prefix)) {
        suggestions.add(item);
      }
      return suggestions.length == maxSuggestions;
    }

    if (!target.prefix.contains('.')) {
      final declarations = _declarations ??= _discoverDeclarations();
      for (final declaration in declarations.reversed) {
        if (declaration.visibleAt <= target.start && add(declaration.name)) {
          return suggestions.toList(growable: false);
        }
      }
    }
    for (final builtin in _builtins) {
      if (add(builtin)) break;
    }
    return suggestions.toList(growable: false);
  }

  /// Replaces just the token at the caret, including a partial suffix. No
  /// implicit call, arguments or automatic edit while an IME is composing.
  bool applySuggestion(String suggestion) {
    final target = _completionTarget();
    if (target == null || !suggestions.contains(suggestion)) return false;
    final replacement = text.replaceRange(target.start, target.end, suggestion);
    if (replacement.length > maxSourceLength) return false;
    value = TextEditingValue(
      text: replacement,
      selection: TextSelection.collapsed(
        offset: target.start + suggestion.length,
      ),
    );
    return true;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (text.length > maxSourceLength) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    _lex();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final composing =
        withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed
        ? value.composing
        : TextRange.empty;
    final pieces = <TextSpan>[];

    Color? tokenColor(_TokenKind kind) => switch (kind) {
      _TokenKind.keyword =>
        dark ? const Color(0xffc8a6ff) : const Color(0xff6c278a),
      _TokenKind.directive =>
        dark ? const Color(0xfff9c978) : const Color(0xff875100),
      _TokenKind.comment =>
        dark ? const Color(0xffa7abb8) : const Color(0xff555763),
      _TokenKind.string =>
        dark ? const Color(0xff98e2af) : const Color(0xff166545),
      _TokenKind.number =>
        dark ? const Color(0xffedba8f) : const Color(0xff934600),
      _TokenKind.identifier || _TokenKind.code => null,
    };

    void append(int start, int end, Color? color) {
      if (start == end) return;
      final tokenStyle = color == null ? null : TextStyle(color: color);
      void push(int left, int right, bool underline) {
        if (left < right) {
          pieces.add(
            TextSpan(
              text: text.substring(left, right),
              style: underline
                  ? (tokenStyle ?? const TextStyle()).copyWith(
                      decoration: TextDecoration.underline,
                    )
                  : tokenStyle,
            ),
          );
        }
      }

      if (composing.isValid && start < composing.end && end > composing.start) {
        final left = math.max(start, composing.start);
        final right = math.min(end, composing.end);
        push(start, left, false);
        push(left, right, true);
        push(right, end, false);
      } else {
        push(start, end, false);
      }
    }

    var cursor = 0;
    for (final token in _tokens) {
      append(cursor, token.start, null);
      append(token.start, token.end, tokenColor(token.kind));
      cursor = token.end;
    }
    append(cursor, text.length, null);
    return TextSpan(style: style, children: pieces);
  }
}

/// Literal search with nonoverlapping matches in Flutter UTF-16 coordinates.
List<TextRange> pineLiteralMatches(String source, String query) {
  if (query.isEmpty) return const [];
  final matches = <TextRange>[];
  var cursor = 0;
  while (cursor < source.length) {
    final start = source.indexOf(query, cursor);
    if (start < 0) break;
    cursor = start + query.length;
    matches.add(TextRange(start: start, end: cursor));
  }
  return matches;
}

/// Interactive typing assistance only; paste, selected text and IME
/// composition are never rewritten. Does not treat Pine as brace-delimited.
class PineTypingFormatter extends TextInputFormatter {
  const PineTypingFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue next,
  ) {
    final cursor = old.selection.baseOffset;
    if (!old.selection.isValid ||
        !old.selection.isCollapsed ||
        !next.selection.isCollapsed ||
        !old.composing.isCollapsed ||
        !next.composing.isCollapsed ||
        next.text.length != old.text.length + 1 ||
        next.selection.baseOffset != cursor + 1 ||
        cursor > old.text.length) {
      return next;
    }
    final typed = next.text[cursor];
    if (next.text.replaceRange(cursor, cursor + 1, '') != old.text) return next;
    final previousNewline = cursor == 0
        ? -1
        : old.text.lastIndexOf('\n', cursor - 1);
    final prefix = old.text.substring(previousNewline + 1, cursor);

    TextEditingValue insert(String suffix, {required bool advance}) {
      if (next.text.length + suffix.length >
          PineSourceController.maxSourceLength) {
        return next;
      }
      return next.copyWith(
        text: next.text.replaceRange(cursor + 1, cursor + 1, suffix),
        selection: TextSelection.collapsed(
          offset: cursor + 1 + (advance ? suffix.length : 0),
        ),
      );
    }

    if (typed == '\n') {
      final indent = RegExp(r'^[ \t]*').stringMatch(prefix) ?? '';
      return insert(indent, advance: true);
    }
    // Only pair structural delimiters in code, never in strings/comments.
    final closes = const {'(': ')', '[': ']'};
    final closer = closes[typed];
    if (closer == null) return next;
    String? quote;
    for (var i = 0; i < prefix.length; i++) {
      final char = prefix[i];
      if (quote != null) {
        if (char == r'\') {
          i++;
        } else if (char == quote) {
          quote = null;
        }
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '/' && i + 1 < prefix.length && prefix[i + 1] == '/') {
        return next;
      }
    }
    if (quote != null) return next;
    if (cursor < old.text.length && !' \t\r\n,'.contains(old.text[cursor])) {
      return next;
    }
    return insert(closer, advance: false);
  }
}

/// Local Pine v5/v6 editor surface. No execution or persistence side effects.
class PineCodeEditor extends StatefulWidget {
  const PineCodeEditor({
    super.key,
    required this.controller,
    this.diagnostic,
    this.enabled = true,
    this.localizePreviewTools = false,
  });

  final PineSourceController controller;
  final PineDiagnostic? diagnostic;
  final bool enabled;

  /// The opt-in bilingual preview uses its shell locale for editing chrome;
  /// source and existing consumers retain their independent direction.
  final bool localizePreviewTools;

  @override
  State<PineCodeEditor> createState() => _PineCodeEditorState();
}

class _PineCodeEditorState extends State<PineCodeEditor> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _focus = FocusNode();
  final _undo = UndoHistoryController();
  final _find = TextEditingController();
  final _replacement = TextEditingController();
  final _findFocus = FocusNode();
  bool _searchOpen = false;

  void _showSearch() {
    setState(() => _searchOpen = !_searchOpen);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_searchOpen) {
        _findFocus.requestFocus();
      } else if (widget.enabled) {
        _focus.requestFocus();
      }
    });
  }

  void _reveal(TextRange match, double height) {
    if (widget.enabled) _focus.requestFocus();
    widget.controller.selection = TextSelection(
      baseOffset: match.start,
      extentOffset: match.end,
    );
    final line = '\n'
        .allMatches(widget.controller.text.substring(0, match.start))
        .length;
    if (_vertical.hasClients) {
      final pos = _vertical.position;
      _vertical.jumpTo(
        (line * height - pos.viewportDimension / 3)
            .clamp(0.0, pos.maxScrollExtent)
            .toDouble(),
      );
    }
  }

  void _revealBracket(
    TextRange match,
    double height,
    TextStyle style,
    TextScaler scaler,
  ) {
    _reveal(match, height);
    if (!_horizontal.hasClients) return;
    final source = widget.controller.text;
    final line = match.start == 0
        ? 0
        : math.max(
                source.lastIndexOf('\n', match.start - 1),
                source.lastIndexOf('\r', match.start - 1),
              ) +
              1;
    final measure = TextPainter(
      text: TextSpan(text: source.substring(line, match.end), style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final edge = measure.width;
    measure.dispose();
    final scroll = _horizontal.position;
    if (edge < scroll.pixels ||
        edge > scroll.pixels + scroll.viewportDimension) {
      _horizontal.jumpTo(
        (edge - scroll.viewportDimension / 2)
            .clamp(0.0, scroll.maxScrollExtent)
            .toDouble(),
      );
    }
  }

  int _matchIndex(List<TextRange> matches) {
    final selection = widget.controller.selection;
    return matches.indexWhere(
      (m) => m.start == selection.start && m.end == selection.end,
    );
  }

  void _moveMatch(List<TextRange> matches, int delta, double height) {
    if (matches.isEmpty) return;
    final active = _matchIndex(matches);
    final next = active < 0
        ? (delta > 0 ? 0 : matches.length - 1)
        : (active + delta) % matches.length;
    _reveal(matches[next], height);
  }

  void _replace(List<TextRange> matches, {required bool all}) {
    if (!widget.enabled || matches.isEmpty) return;
    final current = widget.controller.value;
    if (!current.composing.isCollapsed) return;
    final index = _matchIndex(matches);
    final selected = all ? matches : [matches[index < 0 ? 0 : index]];
    final replacement = _replacement.text;
    final projected =
        current.text.length +
        selected.length * (replacement.length - _find.text.length);
    if (projected > PineSourceController.maxSourceLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الاستبدال يتجاوز حد طول السكربت.')),
      );
      return;
    }
    final result = StringBuffer();
    var cursor = 0;
    for (final match in selected) {
      result
        ..write(current.text.substring(cursor, match.start))
        ..write(replacement);
      cursor = match.end;
    }
    result.write(current.text.substring(cursor));
    widget.controller.value = TextEditingValue(
      text: result.toString(),
      selection: TextSelection.collapsed(
        offset: selected.first.start + replacement.length,
      ),
    );
  }

  (String, TextStyle, TextScaler)? _measureKey;
  Size _measured = Size.zero;

  Size _measure(TextStyle style, StrutStyle strut, TextScaler scaler) {
    final key = (widget.controller.text, style, scaler);
    if (key == _measureKey) return _measured;
    final painter = TextPainter(
      text: TextSpan(text: key.$1, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      strutStyle: strut,
    )..layout();
    _measured = Size(painter.width, painter.preferredLineHeight);
    painter.dispose();
    _measureKey = key;
    return _measured;
  }

  void _jump(PineDiagnostic diagnostic, double height) {
    final line = diagnostic.line;
    if (line == null) return;
    final offset = widget.controller.offsetForLocation(
      line,
      diagnostic.column ?? 1,
    );
    if (offset == null) return;
    _focus.requestFocus();
    widget.controller.selection = TextSelection.collapsed(offset: offset);
    if (_vertical.hasClients) {
      final position = _vertical.position;
      _vertical.jumpTo(
        ((line - 1) * height - position.viewportDimension / 3)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    String l(String ar, String en) =>
        widget.localizePreviewTools ? previewLabel(context, ar, en) : ar;
    // Use one explicit style in both measurement and EditableText.
    // Inherited Material letter spacing can otherwise wrap long source lines
    // in the field even while the gutter counts them as one logical line.
    const style = TextStyle(
      inherit: false,
      textBaseline: TextBaseline.alphabetic,
      fontFamily: 'monospace',
      fontSize: 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      height: 1.45,
    );
    const strut = StrutStyle(
      fontFamily: 'monospace',
      fontSize: 14,
      height: 1.45,
      forceStrutHeight: true,
    );
    final scaler = MediaQuery.textScalerOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, _focus, _undo, _find]),
      builder: (context, _) {
        final measured = _measure(style, strut, scaler);
        final diagnostic = widget.diagnostic;
        final line = diagnostic?.line;
        final locationValid =
            line != null && line > 0 && line <= widget.controller.lineCount;
        final suggestions = widget.enabled && _focus.hasFocus
            ? widget.controller.suggestions
            : const <String>[];
        final gutterWidth = math.max(38.0, scaler.scale(13) * 4.2);
        final matches = _searchOpen
            ? pineLiteralMatches(widget.controller.text, _find.text)
            : const <TextRange>[];
        final matchIndex = _matchIndex(matches);
        final bracket = widget.controller.matchingBracket();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: palette.surfaceContainerHigh,
              height: 42,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  const _PineToolIcon(_PineTool.code),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text('Pine Script', overflow: TextOverflow.ellipsis),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: l('بحث واستبدال', 'Find and replace'),
                    icon: const _PineToolIcon(_PineTool.search),
                    onPressed: _showSearch,
                  ),
                  IconButton(
                    key: const ValueKey('pine-matching-bracket'),
                    visualDensity: VisualDensity.compact,
                    tooltip: previewLabel(
                      context,
                      'انتقل إلى القوس المطابق',
                      'Go to matching bracket',
                    ),
                    icon: const Text(
                      '()',
                      style: TextStyle(fontFamily: 'monospace'),
                    ),
                    onPressed: bracket == null || !widget.enabled
                        ? null
                        : () => _revealBracket(
                            bracket,
                            measured.height,
                            style,
                            scaler,
                          ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: l('تراجع', 'Undo'),
                    icon: const _PineToolIcon(_PineTool.undo),
                    onPressed: widget.enabled && _undo.value.canUndo
                        ? _undo.undo
                        : null,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: l('إعادة', 'Redo'),
                    icon: const _PineToolIcon(_PineTool.redo),
                    onPressed: widget.enabled && _undo.value.canRedo
                        ? _undo.redo
                        : null,
                  ),
                ],
              ),
            ),
            if (_searchOpen)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('pine-find'),
                            controller: _find,
                            focusNode: _findFocus,
                            textDirection: TextDirection.ltr,
                            enableIMEPersonalizedLearning: false,
                            decoration: InputDecoration(
                              labelText: l('بحث حرفي', 'Find literal text'),
                              isDense: true,
                            ),
                            onSubmitted: (_) =>
                                _moveMatch(matches, 1, measured.height),
                          ),
                        ),
                        Text(
                          matchIndex < 0
                              ? '${matches.length}'
                              : '${matchIndex + 1}/${matches.length}',
                        ),
                        IconButton(
                          tooltip: l('السابق', 'Previous match'),
                          icon: const _PineToolIcon(_PineTool.up),
                          onPressed: matches.isEmpty
                              ? null
                              : () => _moveMatch(matches, -1, measured.height),
                        ),
                        IconButton(
                          tooltip: l('التالي', 'Next match'),
                          icon: const _PineToolIcon(_PineTool.down),
                          onPressed: matches.isEmpty
                              ? null
                              : () => _moveMatch(matches, 1, measured.height),
                        ),
                      ],
                    ),
                    if (widget.enabled)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('pine-replacement'),
                              controller: _replacement,
                              textDirection: TextDirection.ltr,
                              enableIMEPersonalizedLearning: false,
                              decoration: InputDecoration(
                                labelText: l('استبدال بـ', 'Replace with'),
                                isDense: true,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: matches.isEmpty
                                ? null
                                : () => _replace(matches, all: false),
                            child: Text(l('استبدال', 'Replace')),
                          ),
                          TextButton(
                            onPressed: matches.isEmpty
                                ? null
                                : () => _replace(matches, all: true),
                            child: Text(l('الكل', 'All')),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surfaceContainerLowest,
                  border: Border.all(color: palette.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(1, 8, 1, 1),
                    child: Row(
                      textDirection: TextDirection.ltr,
                      children: [
                        SizedBox(
                          width: gutterWidth,
                          height: double.infinity,
                          child: CustomPaint(
                            key: const ValueKey('pine-line-gutter'),
                            painter: _PineLineGutter(
                              controller: _vertical,
                              lineCount: widget.controller.lineCount,
                              lineHeight: measured.height,
                              activeErrorLine: locationValid ? line : null,
                              color: palette.onSurfaceVariant,
                              errorColor: palette.error,
                              textScaler: scaler,
                            ),
                          ),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, limits) {
                              return SingleChildScrollView(
                                controller: _horizontal,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  height: limits.maxHeight,
                                  width: math.max(
                                    limits.maxWidth,
                                    measured.width + 18,
                                  ),
                                  child: TextField(
                                    key: const ValueKey('pine-code-field'),
                                    controller: widget.controller,
                                    focusNode: _focus,
                                    undoController: _undo,
                                    inputFormatters: const [
                                      PineTypingFormatter(),
                                    ],
                                    scrollController: _vertical,
                                    enabled: widget.enabled,
                                    textDirection: TextDirection.ltr,
                                    textAlign: TextAlign.left,
                                    textAlignVertical: TextAlignVertical.top,
                                    style: style.copyWith(
                                      color: palette.onSurface,
                                    ),
                                    strutStyle: strut,
                                    maxLength:
                                        PineSourceController.maxSourceLength,
                                    maxLines: null,
                                    expands: true,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    enableIMEPersonalizedLearning: false,
                                    smartDashesType: SmartDashesType.disabled,
                                    smartQuotesType: SmartQuotesType.disabled,
                                    decoration: const InputDecoration(
                                      isCollapsed: true,
                                      counterText: '',
                                      contentPadding: EdgeInsets.zero,
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (suggestions.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    for (final item in suggestions)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: PreviewAction(
                          key: ValueKey('pine-completion-' + item),
                          label: item,
                          showLabel: true,
                          onPressed: () {
                            widget.controller.applySuggestion(item);
                            _focus.requestFocus();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            if (diagnostic != null)
              Row(
                children: [
                  if (locationValid && widget.enabled)
                    TextButton(
                      key: const ValueKey('pine-jump-to-error'),
                      onPressed: () => _jump(diagnostic, measured.height),
                      child: Text(l('السطر $line', 'Line $line')),
                    ),
                  Expanded(
                    child: Text(
                      diagnostic.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.error),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    _focus.dispose();
    _find.dispose();
    _replacement.dispose();
    _findFocus.dispose();
    _undo.dispose();
    super.dispose();
  }
}

enum _PineTool { code, search, undo, redo, up, down }

class _PineToolIcon extends StatelessWidget {
  const _PineToolIcon(this.tool);
  final _PineTool tool;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(20),
    painter: _PineToolGlyph(
      tool,
      IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface,
    ),
  );
}

class _PineToolGlyph extends CustomPainter {
  const _PineToolGlyph(this.tool, this.color);
  final _PineTool tool;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(double x, double y, double ax, double ay, double bx, double by) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..lineTo(ax, ay)
          ..lineTo(bx, by),
        stroke,
      );
    }

    switch (tool) {
      case _PineTool.code:
        draw(7, 6, 3, 10, 7, 14);
        draw(13, 6, 17, 10, 13, 14);
        canvas.drawLine(const Offset(11, 5), const Offset(9, 15), stroke);
      case _PineTool.search:
        canvas.drawCircle(const Offset(8.5, 8.5), 4.5, stroke);
        canvas.drawLine(const Offset(12, 12), const Offset(16.5, 16.5), stroke);
      case _PineTool.undo:
      case _PineTool.redo:
        if (tool == _PineTool.redo) {
          canvas.save();
          canvas.translate(size.width, 0);
          canvas.scale(-1, 1);
        }
        draw(7, 5, 3.5, 8.5, 7, 12);
        canvas.drawPath(
          Path()
            ..moveTo(4, 8.5)
            ..lineTo(11.75, 8.5)
            ..quadraticBezierTo(16.5, 8.5, 16.5, 14.5),
          stroke,
        );
        if (tool == _PineTool.redo) canvas.restore();
      case _PineTool.up:
        draw(5, 12.5, 10, 7.5, 15, 12.5);
      case _PineTool.down:
        draw(5, 7.5, 10, 12.5, 15, 7.5);
    }
  }

  @override
  bool shouldRepaint(covariant _PineToolGlyph oldDelegate) =>
      tool != oldDelegate.tool || color != oldDelegate.color;
}

class _PineLineGutter extends CustomPainter {
  _PineLineGutter({
    required this.controller,
    required this.lineCount,
    required this.lineHeight,
    required this.activeErrorLine,
    required this.color,
    required this.errorColor,
    required this.textScaler,
  }) : super(repaint: controller);

  final ScrollController controller;
  final int lineCount;
  final double lineHeight;
  final int? activeErrorLine;
  final Color color, errorColor;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (lineHeight <= 0) return;
    final scroll = controller.hasClients ? controller.offset : 0.0;
    final first = math.max(0, (scroll / lineHeight).floor());
    final last = math.min(
      lineCount,
      ((scroll + size.height) / lineHeight).ceil(),
    );
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = first; i < last; i++) {
      final error = i + 1 == activeErrorLine;
      painter.text = TextSpan(
        text: (i + 1).toString(),
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          color: error ? errorColor : color,
          fontWeight: error ? FontWeight.w700 : FontWeight.w400,
        ),
      );
      painter.layout();
      painter.paint(
        canvas,
        Offset(
          size.width - painter.width - 8,
          i * lineHeight - scroll + (lineHeight - painter.height) / 2,
        ),
      );
    }
    canvas.restore();
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _PineLineGutter old) =>
      old.controller != controller ||
      old.lineCount != lineCount ||
      old.lineHeight != lineHeight ||
      old.activeErrorLine != activeErrorLine ||
      old.color != color ||
      old.errorColor != errorColor ||
      old.textScaler != textScaler;
}
