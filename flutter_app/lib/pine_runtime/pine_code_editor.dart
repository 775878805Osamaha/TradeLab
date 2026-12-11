import 'dart:math' as math;

import 'package:flutter/material.dart';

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

/// Lexical presentation and local, curated completion only. The worker
/// remains the authority for syntax, overloads, and version compatibility.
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
    'ta.crossover',
    'ta.crossunder',
    'ta.ema',
    'ta.highest',
    'ta.lowest',
    'ta.rsi',
    'ta.sma',
    'ta.stdev',
    'time',
    'timeframe.period',
    'volume',
  ];

  String? _cached;
  List<_Token> _tokens = const [];
  List<int> _lineStarts = const [0];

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
    return _builtins
        .where(
          (entry) =>
              entry.startsWith(target.prefix) &&
              entry != text.substring(target.start, target.end),
        )
        .take(maxSuggestions)
        .toList(growable: false);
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

/// Local Pine v5/v6 editor surface. No execution or persistence side effects.
class PineCodeEditor extends StatefulWidget {
  const PineCodeEditor({
    super.key,
    required this.controller,
    this.diagnostic,
    this.enabled = true,
  });

  final PineSourceController controller;
  final PineDiagnostic? diagnostic;
  final bool enabled;

  @override
  State<PineCodeEditor> createState() => _PineCodeEditorState();
}

class _PineCodeEditorState extends State<PineCodeEditor> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _focus = FocusNode();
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
    const style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 14,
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
      listenable: Listenable.merge([widget.controller, _focus]),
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
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                        child: ActionChip(
                          key: ValueKey('pine-completion-' + item),
                          label: Text(item, textDirection: TextDirection.ltr),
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
                      child: Text('السطر ' + line.toString()),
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
    super.dispose();
  }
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
