import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engineering_preview/preview34_ui.dart';
import 'pine_models.dart';
import 'pine_editor_diagnostic_lease.dart';
import 'pine_source_location.dart';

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

enum PineOutlineKind { script, function, method, type, enumeration }

typedef PineOutlineEntry = ({
  String name,
  PineOutlineKind kind,
  int line,
  TextRange range,
});

typedef PineLocalCallSite = ({int line, TextRange range});

/// Lexical presentation and conservative, local completion. The worker
/// remains the authority for syntax, scopes, overloads, and versions.
class PineSourceController extends TextEditingController {
  PineSourceController({super.text});

  int _sourceRevision = 0;
  int get sourceRevision => _sourceRevision;

  @override
  set value(TextEditingValue next) {
    if (next.text != super.value.text) _sourceRevision++;
    super.value = next;
  }

  static const maxSourceLength = 65536;
  static const maxSuggestions = 6;
  static const maxOutlineEntries = 256;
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
    'color.from_gradient',
    'color.green',
    'color.new',
    'color.red',
    'fill',
    'high',
    'hline',
    'indicator',
    'input',
    'input.bool',
    'input.float',
    'input.int',
    'input.source',
    'input.string',
    'label.new',
    'line.new',
    'low',
    'math.abs',
    'math.avg',
    'math.max',
    'math.min',
    'math.round',
    'nz',
    'fixnan',
    'open',
    'plot',
    'plotshape',
    'request.security',
    'strategy',
    'strategy.close',
    'strategy.entry',
    'str.replace',
    'str.replace_all',
    'str.repeat',
    'strategy.exit',
    'ta.alma',
    'ta.atr',
    'ta.barssince',
    'ta.bb',
    'ta.bbw',
    'ta.cci',
    'ta.cmo',
    'ta.cog',
    'ta.cross',
    'ta.crossover',
    'ta.crossunder',
    'ta.dev',
    'ta.dmi',
    'ta.ema',
    'ta.highest',
    'ta.hma',
    'ta.kc',
    'ta.kcw',
    'ta.linreg',
    'ta.lowest',
    'ta.macd',
    'ta.mfi',
    'ta.mode',
    'ta.mom',
    'ta.obv',
    'ta.percentile_linear_interpolation',
    'ta.percentile_nearest_rank',
    'ta.percentrank',
    'ta.pvt',
    'ta.range',
    'ta.rci',
    'ta.rsi',
    'ta.sma',
    'ta.stdev',
    'ta.supertrend',
    'ta.swma',
    'ta.tsi',
    'ta.valuewhen',
    'ta.variance',
    'ta.vwma',
    'ta.wma',
    'ta.wpr',
    'time',
    'timeframe.period',
    'volume',
  ];

  // Mirror the bounded local runtime catalog, not arbitrary overloads.
  // test_ep40_editor_hints.py checks each name, parameter and optional tail.
  static const _technicalCalls = <String, String>{
    'ta.alma': 'ta.alma(source, length, offset, sigma, [floor])',
    'ta.atr': 'ta.atr(length)',
    'ta.barssince': 'ta.barssince(condition)',
    'ta.bb': 'ta.bb(series, length, mult)',
    'ta.bbw': 'ta.bbw(series, length, mult)',
    'ta.cci': 'ta.cci(source, length)',
    'ta.change': 'ta.change(source, [length])',
    'ta.cmo': 'ta.cmo(source, length)',
    'ta.cog': 'ta.cog(source, length)',
    'ta.correlation': 'ta.correlation(source1, source2, length)',
    'ta.cross': 'ta.cross(source1, source2)',
    'ta.crossover': 'ta.crossover(source1, source2)',
    'ta.crossunder': 'ta.crossunder(source1, source2)',
    'ta.dev': 'ta.dev(source, length)',
    'ta.dmi': 'ta.dmi(diLength, adxSmoothing)',
    'ta.ema': 'ta.ema(source, length)',
    'ta.falling': 'ta.falling(source, length)',
    'ta.hma': 'ta.hma(source, length)',
    'ta.kc': 'ta.kc(source, length, mult, [useTrueRange])',
    'ta.kcw': 'ta.kcw(source, length, mult, [useTrueRange])',
    'ta.linreg': 'ta.linreg(source, length, offset)',
    'ta.macd': 'ta.macd(source, fastlen, slowlen, siglen)',
    'ta.max': 'ta.max(source)',
    'ta.mfi': 'ta.mfi(source, length)',
    'ta.min': 'ta.min(source)',
    'ta.mode': 'ta.mode(source, length)',
    'ta.mom': 'ta.mom(source, length)',
    'ta.percentile_linear_interpolation': 'ta.percentile_linear_interpolation(source, length, percentage)',
    'ta.percentile_nearest_rank': 'ta.percentile_nearest_rank(source, length, percentage)',
    'ta.percentrank': 'ta.percentrank(source, length)',
    'ta.range': 'ta.range(source, length)',
    'ta.rci': 'ta.rci(source, length)',
    'ta.rising': 'ta.rising(source, length)',
    'ta.rma': 'ta.rma(source, length)',
    'ta.roc': 'ta.roc(source, length)',
    'ta.rsi': 'ta.rsi(source, length)',
    'ta.sar': 'ta.sar(start, inc, max)',
    'ta.sma': 'ta.sma(source, length)',
    'ta.stdev': 'ta.stdev(source, length, [biased])',
    'ta.stoch': 'ta.stoch(source, peak, valley, period)',
    'ta.supertrend': 'ta.supertrend(factor, atrPeriod)',
    'ta.swma': 'ta.swma(source)',
    'ta.tr': 'ta.tr(handle_na)',
    'ta.tsi': 'ta.tsi(source, short_length, long_length)',
    'ta.valuewhen': 'ta.valuewhen(condition, source, occurrence)',
    'ta.variance': 'ta.variance(source, length, [biased])',
    'ta.vwma': 'ta.vwma(source, length)',
    'ta.wma': 'ta.wma(source, length)',
    'ta.wpr': 'ta.wpr(length)',
  };

  /// Read-only lexical help. Resolve the innermost open call, skipping
  /// balanced nested expressions and quoted/commented punctuation. Never
  /// alter a composing region, infer an overload or run the code.
  String? get activeTaSignature {
    final end = selection.extentOffset;
    if (!selection.isValid || !selection.isCollapsed || end > text.length ||
        text.length > maxSourceLength ||
        (value.isComposingRangeValid && !value.composing.isCollapsed)) {
      return null;
    }
    _lex();
    final pairs = _bracketPartners ??= _indexBrackets();
    var token = _tokens.length - 1;
    final limit = math.max(0, end - 4096);
    for (var i = end - 1; i >= limit; i--) {
      while (token >= 0 && _tokens[token].start > i) {
        token--;
      }
      if (token >= 0 && i < _tokens[token].end) {
        final part = _tokens[token];
        if (part.end >= end && (part.kind == _TokenKind.comment ||
            part.kind == _TokenKind.directive || part.kind == _TokenKind.string)) {
          return null;
        }
        i = part.start;
        continue;
      }
      final unit = text.codeUnitAt(i);
      if (unit == 41 || unit == 93) {
        final match = pairs[i];
        if (match == null) return null;
        i = match;
        continue;
      }
      if (unit == 91) return null;
      if (unit != 40) continue;
      var tail = i;
      while (tail > limit && (text.codeUnitAt(tail-1) == 32 ||
          text.codeUnitAt(tail-1) == 9)) {
        tail--;
      }
      var start = tail;
      while (start > limit && _dottedName(text.codeUnitAt(start-1))) {
        start--;
      }
      if (start == limit && limit > 0) return null;
      return _technicalCalls[text.substring(start,tail)];
    }
    return null;
  }

  String? _cached;
  List<_Token> _tokens = const [];
  List<int> _lineStarts = const [0];
  List<({String name, int visibleAt})>? _declarations;
  ({List<PineOutlineEntry> entries, bool truncated})? _outline;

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
    _outline = null;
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

  static final _callHeader = RegExp(
    r'^(export[ \t]+)?(method[ \t]+)?([A-Za-z_][A-Za-z_0-9]*)[ \t]*\(',
  );
  static final _typeHeader = RegExp(
    r'^((?:export[ \t]+)?(type|enum)[ \t]+)([A-Za-z_][A-Za-z_0-9]*)[ \t]*(?://[^\r\n]*)?$',
  );
  static final _functionArrow = RegExp(r'^[ \t]*=>');
  static const _scriptHeaders = {'indicator', 'strategy', 'library'};

  /// Local navigation index for global declaration headers, not a semantic
  /// index or a compilation result. Offsets match Flutter UTF-16 source.
  ({List<PineOutlineEntry> entries, bool truncated}) declarationOutline() {
    if (text.length > maxSourceLength) return (entries: const [], truncated: true);
    _lex();
    return _outline ??= _buildOutline();
  }

  ({List<PineOutlineEntry> entries, bool truncated}) _buildOutline() {
    final source = text;
    final partners = _bracketPartners ??= _indexBrackets();
    final entries = <PineOutlineEntry>[];
    var tokenIndex = 0;
    var groupedThrough = -1;
    for (var line = 0; line < _lineStarts.length; line++) {
      final start = _lineStarts[line];
      final end = line + 1 < _lineStarts.length
          ? _lineStarts[line + 1] : source.length;
      final atGlobalStart = start > groupedThrough;
      // A continuation with a left-aligned line is not a declaration. Group
      // bounds are also scanned in unrecognized statements and local blocks.
      for (var pos = start; pos < end;) {
        while (tokenIndex < _tokens.length && _tokens[tokenIndex].end <= pos) {
          tokenIndex++;
        }
        if (tokenIndex < _tokens.length && _tokens[tokenIndex].start == pos) {
          pos = _tokens[tokenIndex].end;
          continue;
        }
        final code = source.codeUnitAt(pos);
        if (code == 40 || code == 91) {
          groupedThrough = math.max(groupedThrough, partners[pos] ?? source.length);
        }
        pos++;
      }
      if (!atGlobalStart || start == end) continue;
      final header = source.substring(start, end).trimRight();
      var kind = PineOutlineKind.function;
      late final String name;
      late final int nameColumn;
      final type = _typeHeader.firstMatch(header);
      if (type != null) {
        kind = type.group(2) == 'type'
            ? PineOutlineKind.type : PineOutlineKind.enumeration;
        name = type.group(3)!;
        nameColumn = type.group(1)!.length;
      } else {
        final call = _callHeader.firstMatch(header);
        if (call == null) continue;
        final close = partners[start + call.end - 1];
        if (close == null) continue;
        name = call.group(3)!;
        nameColumn = (call.group(1)?.length ?? 0) + (call.group(2)?.length ?? 0);
        final closeLine = lineForOffset(close);
        final tail = source.substring(close + 1, closeLine.end);
        final arrow = _functionArrow.hasMatch(tail);
        if (call.group(1) == null && call.group(2) == null &&
            _scriptHeaders.contains(name) && !arrow &&
            (tail.trim().isEmpty || tail.trimLeft().startsWith('//'))) {
          kind = PineOutlineKind.script;
        } else if (!arrow || _keywords.contains(name) ||
            _scriptHeaders.contains(name)) {
          continue;
        } else if (call.group(2) != null) {
          kind = PineOutlineKind.method;
        }
      }
      if (_keywords.contains(name)) continue;
      if (entries.length == maxOutlineEntries) {
        return (entries: List.unmodifiable(entries), truncated: true);
      }
      entries.add((
        name: name,
        kind: kind,
        line: line + 1,
        range: TextRange(
          start: start + nameColumn,
          end: start + nameColumn + name.length,
        ),
      ));
    }
    return (entries: List.unmodifiable(entries), truncated: false);
  }

  bool _selectsRange(int start, int end) => selection.isCollapsed
      ? start <= selection.start && selection.start <= end
      : selection.start == start && selection.end == end;

  bool get _sourceCanIndex => selection.isValid &&
      selection.end <= text.length &&
      value.composing.isCollapsed &&
      text.length <= maxSourceLength;

  PineOutlineEntry? _uniqueLocalFunction(String name, List<PineOutlineEntry> entries) {
    final matches = entries.where((entry) => entry.name == name).take(2);
    final result = matches.length == 1 ? matches.single : null;
    return result?.kind == PineOutlineKind.function ? result : null;
  }

  bool _provedLocalCallToken(_Token reference) {
    final line = lineForOffset(reference.start);
    if (line.start >= line.end || !_identifier(text.codeUnitAt(line.start))) {
      return false;
    }
    int previous = reference.start - 1, call = reference.end;
    while (previous >= line.start &&
        (text.codeUnitAt(previous) == 32 || text.codeUnitAt(previous) == 9)) {
      previous--;
    }
    if (previous >= line.start && text.codeUnitAt(previous) == 46) return false;
    while (call < line.end &&
        (text.codeUnitAt(call) == 32 || text.codeUnitAt(call) == 9)) {
      call++;
    }
    if (call >= line.end || text.codeUnitAt(call) != 40) return false;
    final partners = _bracketPartners ??= _indexBrackets();
    final close = partners[call];
    if (close == null || close >= line.end ||
        _functionArrow.hasMatch(text.substring(close + 1, line.end))) {
      return false;
    }
    final raw = text.substring(line.start, line.end);
    if (RegExp(r'^(?:import|export|type|method|enum|if|for|while|switch|else)\b')
        .hasMatch(raw)) return false;
    // A single-line body after => remains local despite a global header.
    final header = _callHeader.firstMatch(raw);
    if (header != null) {
      final endOfHeader = partners[line.start + header.end - 1];
      if (endOfHeader != null && endOfHeader < line.end &&
          _functionArrow.hasMatch(text.substring(endOfHeader + 1, line.end))) {
        return false;
      }
    }
    return _provedGlobalStart(line.start);
  }

  /// A deliberately narrow local navigation aid, not compiler resolution.
  /// Only uniquely named unqualified global functions are indexed here.
  PineOutlineEntry? localFunctionAtSelection() {
    if (!_sourceCanIndex) return null;
    final index = declarationOutline();
    if (index.truncated) return null;
    final line = lineForOffset(selection.start);
    if (selection.end > line.end) return null;
    for (final token in _tokens) {
      if (token.start >= line.end) break;
      if (token.start < line.start || token.kind != _TokenKind.identifier ||
          !_selectsRange(token.start, token.end)) continue;
      final name = text.substring(token.start, token.end);
      final target = _uniqueLocalFunction(name, index.entries);
      if (target == null || target.range.start >= token.start ||
          !_provedLocalCallToken(token)) return null;
      return target;
    }
    return null;
  }

  /// Resolve a selected function declaration or an already proved call.
  PineOutlineEntry? localFunctionForCallSites() {
    if (!_sourceCanIndex) return null;
    final index = declarationOutline();
    if (index.truncated) return null;
    for (final candidate in index.entries) {
      if (candidate.kind == PineOutlineKind.function &&
          _selectsRange(candidate.range.start, candidate.range.end)) {
        return _uniqueLocalFunction(candidate.name, index.entries);
      }
    }
    return localFunctionAtSelection();
  }

  /// Bounded source witnesses, not complete compiler references. There can
  /// be valid but unproved uses in local/multiline or overloaded scopes.
  ({List<PineLocalCallSite> sites, bool truncated}) localCallSites(
    PineOutlineEntry function,
  ) {
    if (text.length > maxSourceLength) return (sites: const [], truncated: true);
    final index = declarationOutline();
    if (index.truncated ||
        _uniqueLocalFunction(function.name, index.entries) != function) {
      return (sites: const [], truncated: true);
    }
    final sites = <PineLocalCallSite>[];
    var candidates = 0;
    for (final token in _tokens) {
      if (token.start <= function.range.end ||
          token.kind != _TokenKind.identifier ||
          token.end - token.start != function.name.length ||
          !text.startsWith(function.name, token.start)) continue;
      // Don't rescan all previous source for an unbounded number of tokens.
      if (++candidates > 48) return (sites: List.unmodifiable(sites), truncated: true);
      if (!_provedLocalCallToken(token)) continue;
      if (sites.length == 24) return (sites: List.unmodifiable(sites), truncated: true);
      final line = lineForOffset(token.start);
      sites.add((
        line: line.number,
        range: TextRange(start: token.start, end: token.end),
      ));
    }
    return (sites: List.unmodifiable(sites), truncated: false);
  }

  bool _provedGlobalStart(int start) {
    final delimiters = <int>[];
    var tokenIndex = 0;
    var previousLine = '';
    var lineCode = StringBuffer();
    for (var i = 0; i < start;) {
      while (tokenIndex < _tokens.length && _tokens[tokenIndex].end <= i) {
        tokenIndex++;
      }
      if (tokenIndex < _tokens.length && _tokens[tokenIndex].start == i) {
        final token = _tokens[tokenIndex];
        if (token.kind == _TokenKind.string) {
          var escapes = 0;
          for (var j = token.end - 2;
              j > token.start && text.codeUnitAt(j) == 92; j--) {
            escapes++;
          }
          if (token.end - token.start < 2 || escapes.isOdd ||
              text.codeUnitAt(token.end - 1) != text.codeUnitAt(token.start)) {
            return false;
          }
          lineCode.write('0'); // Lexically closed, contents irrelevant.
        } else if (token.kind != _TokenKind.comment &&
            token.kind != _TokenKind.directive) {
          lineCode.write(text.substring(token.start, token.end));
        }
        i = token.end;
        continue;
      }
      final next = text.codeUnitAt(i++);
      if (next == 10 || next == 13) {
        final complete = lineCode.toString().trim();
        if (complete.isNotEmpty) previousLine = complete;
        lineCode = StringBuffer();
        continue;
      }
      switch (next) {
        case 40: delimiters.add(41);
        case 91: delimiters.add(93);
        case 41:
        case 93:
          if (delimiters.isEmpty || delimiters.removeLast() != next) return false;
      }
      lineCode.writeCharCode(next);
    }
    return delimiters.isEmpty && !_continues.hasMatch(previousLine) &&
        !RegExp(r'^(?:if|else|for|while|switch)\b').hasMatch(previousLine);
  }

  int get lineCount {
    _lex();
    return _lineStarts.length;
  }

  int? offsetForLocation(int line, int column, {bool strict = false}) {
    _lex();
    if (line < 1 || line > _lineStarts.length || strict && column < 1) return null;
    final start = _lineStarts[line - 1];
    var end = line == _lineStarts.length ? text.length : _lineStarts[line];
    while (end > start &&
        (text.codeUnitAt(end - 1) == 10 || text.codeUnitAt(end - 1) == 13)) {
      end--;
    }
    // The frontend's columns count Unicode code points, not UTF-16 units.
    var offset = start;
    for (var n = 1; n < column; n++) {
      if (offset >= end) return strict ? null : end;
      final ch = text.codeUnitAt(offset++);
      if (ch >= 0xd800 && ch <= 0xdbff && offset < end) {
        final low = text.codeUnitAt(offset);
        if (low >= 0xdc00 && low <= 0xdfff) offset++;
      }
    }
    return offset;
  }

  /// Maps a Flutter UTF-16 caret to a logical source line. Search,
  /// bracket matching and diagnostics share this mapping (including CRLF).
  ({int number, int start, int end}) lineForOffset(int rawOffset) {
    _lex();
    final offset = rawOffset.clamp(0, text.length).toInt();
    var low = 0;
    var high = _lineStarts.length;
    while (low + 1 < high) {
      final mid = (low + high) ~/ 2;
      if (_lineStarts[mid] <= offset) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final start = _lineStarts[low];
    var end = high == _lineStarts.length ? text.length : _lineStarts[high];
    while (end > start &&
        (text.codeUnitAt(end - 1) == 10 || text.codeUnitAt(end - 1) == 13)) {
      end--;
    }
    return (number: low + 1, start: start, end: end);
  }

  ({int first, int last})? _selectedLineRange() {
    if (!selection.isValid || selection.end > text.length ||
        !value.composing.isCollapsed || text.length > maxSourceLength) return null;
    final end = selection.isCollapsed ? selection.end : selection.end - 1;
    return (first: lineForOffset(selection.start).number,
      last: lineForOffset(end).number);
  }

  bool _lineDirective(String line) {
    final trimmed = line.trimLeft();
    return trimmed.startsWith('//@') ||
        RegExp(r'^//#(?:end)?region\b').hasMatch(trimmed);
  }

  /// One atomic, reversible edit. Directives and empty rows are not changed.
  bool toggleLineComments() {
    final range = _selectedLineRange();
    if (range == null) return false;
    final lines = <({int at, bool commented, int removal})>[];
    for (var i = range.first; i <= range.last; i++) {
      final start = _lineStarts[i - 1];
      final row = lineForOffset(start);
      final textLine = text.substring(start, row.end);
      if (_lineDirective(textLine)) continue;
      final indent = textLine.length - textLine.trimLeft().length;
      if (indent == textLine.length) continue;
      final content = textLine.substring(indent);
      final commented = content.startsWith('//');
      lines.add((at: start + indent, commented: commented,
        removal: content.startsWith('// ') ? 3 : 2));
    }
    if (lines.isEmpty) return false;
    final remove = lines.every((line) => line.commented);
    final edits = [
      for (final line in lines)
        if (remove || !line.commented)
          (start: line.at, end: line.at + (remove ? line.removal : 0),
            value: remove ? '' : '// '),
    ];
    return _applyLineEdits(edits);
  }

  /// Indent complete selected code lines as one undoable editor operation.
  /// The directive and all existing line endings are kept byte-for-byte.
  bool reindentSelectedLines({required bool outdent}) {
    final range = _selectedLineRange();
    if (range == null) return false;
    final edits = <({int start, int end, String value})>[];
    final multiline = _pineMultilineLiteralLines(text).lines;
    for (var line = range.first; line <= range.last; line++) {
      final start = _lineStarts[line - 1];
      final row = lineForOffset(start);
      final content = text.substring(start, row.end);
      if (_lineDirective(content) || multiline.contains(line) ||
          (content.isEmpty && !selection.isCollapsed)) continue;
      if (!outdent) {
        edits.add((start: start, end: start, value: content.startsWith('\t') ? '\t' : '    '));
        continue;
      }
      var remove = 0;
      if (content.startsWith('\t')) {
        remove = 1;
      } else {
        while (remove < 4 && remove < content.length && content.codeUnitAt(remove) == 32) {
          remove++;
        }
      }
      if (remove > 0) edits.add((start: start, end: start + remove, value: ''));
    }
    return edits.isNotEmpty && _applyLineEdits(edits);
  }

  /// Reorder a complete physical selection as one undoable edit, without
  /// rewriting indentation, internal line endings or Pine directives.
  bool moveSelectedLines({required bool up}) {
    final next = _movedLines(up);
    if (next == null) return false;
    value = next;
    return true;
  }

  TextEditingValue? _movedLines(bool up) {
    final range = _selectedLineRange();
    if (range == null ||
        (up ? range.first == 1 : range.last == _lineStarts.length)) {
      return null;
    }
    final adjacent = up ? range.first - 1 : range.last + 1;
    final lower = up ? adjacent : range.first;
    final upper = up ? range.last : adjacent;
    final protected = _pineMultilineLiteralLines(text).lines;
    for (var line = lower; line <= upper; line++) {
      final row = lineForOffset(_lineStarts[line - 1]);
      if (protected.contains(line) ||
          _lineDirective(text.substring(row.start, row.end))) {
        return null;
      }
    }
    final first = _lineStarts[range.first - 1];
    final last = lineForOffset(_lineStarts[range.last - 1]).end;
    final neighbor = lineForOffset(_lineStarts[adjacent - 1]);
    final block = text.substring(first, last);
    final other = text.substring(neighbor.start, neighbor.end);
    final boundary = up
        ? text.substring(neighbor.end, first)
        : text.substring(last, neighbor.start);
    final start = up ? neighbor.start : first;
    final end = up ? last : neighbor.end;
    final contents = up ? '$block$boundary$other' : '$other$boundary$block';
    final reordered = text.replaceRange(start, end, contents);
    if (reordered == text) return null;
    final nextStart = up ? start : start + other.length + boundary.length;
    final nextEnd = nextStart + block.length;
    final terminalSeparator = up
        ? boundary.length
        : adjacent < _lineStarts.length
            ? _lineStarts[adjacent] - neighbor.end
            : 0;

    // An exclusive selection end may include the moved block's original
    // newline. Keep that intent even when its new neighbor has a different
    // newline encoding, or when the block has moved to EOF.
    int move(int offset) {
      if (offset <= last) return nextStart + offset - first;
      if (range.last < _lineStarts.length && offset == _lineStarts[range.last]) {
        return nextEnd + terminalSeparator;
      }
      return nextEnd + math.min(offset - last, terminalSeparator);
    }
    return TextEditingValue(
      text: reordered,
      selection: TextSelection(
        baseOffset: move(selection.baseOffset),
        extentOffset: move(selection.extentOffset),
        affinity: selection.affinity,
        isDirectional: selection.isDirectional,
      ),
    );
  }

  bool _applyLineEdits(List<({int start, int end, String value})> edits) {
    final out = StringBuffer();
    var cursor = 0;
    for (final edit in edits) {
      out.write(text.substring(cursor, edit.start));
      out.write(edit.value);
      cursor = edit.end;
    }
    out.write(text.substring(cursor));
    if (out.length > maxSourceLength) return false;
    int move(int offset) {
      var delta = 0;
      for (final edit in edits) {
        if (offset < edit.start) break;
        if (offset < edit.end) return edit.start + delta;
        delta += edit.value.length - (edit.end - edit.start);
      }
      return offset + delta;
    }
    value = TextEditingValue(text: out.toString(), selection: TextSelection(
      baseOffset: move(selection.baseOffset), extentOffset: move(selection.extentOffset),
      affinity: selection.affinity, isDirectional: selection.isDirectional,
    ));
    return true;
  }

  /// Duplicate complete source lines, keeping the duplicate selected in the
  /// same direction. Never duplicate a Pine version/compile directive.
  bool duplicateSelectedLines() {
    final range = _selectedLineRange();
    if (range == null) return false;
    for (var i = range.first; i <= range.last; i++) {
      final row = lineForOffset(_lineStarts[i - 1]);
      if (_lineDirective(text.substring(row.start, row.end))) return false;
    }
    final start = _lineStarts[range.first - 1];
    final hasNext = range.last < _lineStarts.length;
    final end = hasNext ? _lineStarts[range.last] : text.length;
    final chunk = text.substring(start, end);
    final separator = hasNext ? '' : text.contains('\r\n') ? '\r\n' : '\n';
    if (chunk.length + separator.length + text.length > maxSourceLength) return false;
    final shift = end - start + separator.length;
    value = TextEditingValue(text: text.replaceRange(end,end,separator + chunk),
      selection: TextSelection(baseOffset: selection.baseOffset + shift,
        extentOffset: selection.extentOffset + shift, affinity:selection.affinity,
        isDirectional:selection.isDirectional));
    return true;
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
/// Optional case folding and word boundaries follow Pine's ASCII identifiers.
/// This is text search (including comments and strings), not symbolic rename.
List<TextRange> pineLiteralMatches(
  String source,
  String query, {
  bool matchCase = true,
  bool wholeWord = false,
}) {
  if (query.isEmpty) return const [];
  String foldAscii(String value) => value.replaceAllMapped(
    _pineSearchUppercase,
    (match) => String.fromCharCode(match[0]!.codeUnitAt(0) + 32),
  );
  bool wordAt(int index) =>
      index >= 0 &&
      index < source.length &&
      PineSourceController._name(source.codeUnitAt(index));

  final haystack = matchCase ? source : foldAscii(source);
  final needle = matchCase ? query : foldAscii(query);
  final matches = <TextRange>[];
  var cursor = 0;
  while (cursor < source.length) {
    final start = haystack.indexOf(needle, cursor);
    if (start < 0) break;
    final end = start + needle.length;
    if (wholeWord && (wordAt(start - 1) || wordAt(end))) {
      cursor = start + 1;
      continue;
    }
    matches.add(TextRange(start: start, end: end));
    cursor = end;
  }
  return matches;
}

final _pineSearchUppercase = RegExp('[A-Z]');
enum _PineSearchOption { matchCase, wholeWord }

/// Pine v6 literal content can include leading spaces on each physical line.
/// Skip all lines in a triple-quoted literal instead of editing its bytes.
({Set<int> lines, bool open}) _pineMultilineLiteralLines(String source) {
  if (!source.contains(String.fromCharCodes([34,34,34])) &&
      !source.contains(String.fromCharCodes([39,39,39]))) {
    return (lines: const <int>{}, open: false);
  }
  final protected = <int>{};
  int? multi, quote;
  var line = 1;
  for (var i = 0; i < source.length; i++) {
    final ch = source.codeUnitAt(i);
    if (ch == 10) {
      line++;
      quote = null;
      if (multi != null) protected.add(line);
      continue;
    }
    if (quote != null) {
      if (ch == 92 && i + 1 < source.length && source.codeUnitAt(i + 1) != 10) {
        i++;
      } else if (ch == quote) {
        quote = null;
      }
      continue;
    }
    final triple = (ch == 34 || ch == 39) && i + 2 < source.length &&
        source.codeUnitAt(i + 1) == ch && source.codeUnitAt(i + 2) == ch;
    if (multi != null) {
      if (ch == 92 && i + 1 < source.length && source.codeUnitAt(i + 1) != 10) {
        i++;
      } else if (triple && ch == multi) {
        multi = null;
        i += 2;
      }
      continue;
    }
    if (triple) {
      protected.add(line);
      multi = ch;
      i += 2;
    } else if (ch == 34 || ch == 39) {
      quote = ch;
    } else if (ch == 47 && i + 1 < source.length && source.codeUnitAt(i + 1) == 47) {
      final newline = source.indexOf('\n', i + 2);
      if (newline < 0) break;
      i = newline - 1;
    }
  }
  return (lines: protected, open: multi != null);
}

/// Interactive typing assistance only; paste, selected text and IME
/// composition are never rewritten. Does not treat Pine as brace-delimited.
class PineTypingFormatter extends TextInputFormatter {
  const PineTypingFormatter();

  static bool _opensBlock(String prefix) {
    final code = StringBuffer();
    final delimiters = <int>[];
    int? quote;
    for (var i = 0; i < prefix.length; i++) {
      final ch = prefix.codeUnitAt(i);
      if (quote != null) {
        if (ch == 92) {
          i++;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == 34 || ch == 39) {
        quote = ch;
        code.write('L'); // Literal placeholder; content is never analyzed.
      } else if (ch == 47 && i + 1 < prefix.length &&
          prefix.codeUnitAt(i + 1) == 47) {
        break;
      } else {
        if (ch == 40 || ch == 91) {
          delimiters.add(ch == 40 ? 41 : 93);
        } else if (ch == 41 || ch == 93) {
          if (delimiters.isEmpty || delimiters.removeLast() != ch) return false;
        }
        code.writeCharCode(ch);
      }
    }
    if (quote != null || delimiters.isNotEmpty) return false;
    final line = code.toString().trim();
    if (line.endsWith('=>') && line.length > 2) return true;
    if (line == 'else' || line == 'switch') return true;
    if (RegExp(r'^(?:(?:export )?(?:type|enum))\s+[A-Za-z_][A-Za-z_0-9]*$').hasMatch(line)) {
      return true;
    }
    if (!RegExp(r'^(?:else\s+if|if|for|while|switch)\s+\S').hasMatch(line)) {
      return false;
    }
    // Don't interpret an obvious wrapped expression as a complete header.
    return !RegExp(r'(?:[=+*/%<>?,:\-]|\b(?:and|or|not|in|to|by))$').hasMatch(line);
  }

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
      if (_pineMultilineLiteralLines(old.text.substring(0, cursor)).open) return next;
      final indent = RegExp(r'^[ \t]*').stringMatch(prefix) ?? '';
      final lineEnd = old.text.indexOf('\n', cursor);
      final tail = old.text.substring(cursor, lineEnd < 0 ? old.text.length : lineEnd);
      final blockIndent = indent.isNotEmpty && indent.codeUnits.every((c) => c == 9)
          ? '\t' : '    ';
      final indentExtra = tail.trim().isEmpty && _opensBlock(prefix) ? blockIndent : '';
      final newline = old.text.contains('\r\n') && (cursor == 0 ||
          old.text.codeUnitAt(cursor - 1) != 13) ? '\r\n' : '\n';
      final replacement = newline + indent + indentExtra;
      if (old.text.length + replacement.length > PineSourceController.maxSourceLength) {
        return next;
      }
      return next.copyWith(
        text: next.text.replaceRange(cursor, cursor + 1, replacement),
        selection: TextSelection.collapsed(offset: cursor + replacement.length),
      );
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

enum _PineLineCommand {
  comment, duplicate, indent, outdent, moveUp, moveDown, bracket, outline, definition, callSites, returnCall, undo, redo,
}

typedef _PineCallSite = ({
  PineSourceController controller,
  int revision,
  TextSelection selection,
  double vertical,
  double horizontal,
});


/// Local Pine v5/v6 editor surface. No execution or persistence side effects.
class PineCodeEditor extends StatefulWidget {
  const PineCodeEditor({
    super.key,
    required this.controller,
    this.diagnostic,
    this.diagnosticLease,
    this.enabled = true,
    this.localizePreviewTools = false,
    this.compactForKeyboard = false,
  });

  final PineSourceController controller;
  final PineDiagnostic? diagnostic;
  final PineEditorDiagnosticLease? diagnosticLease;
  final bool enabled;

  /// The opt-in bilingual preview uses its shell locale for editing chrome;
  /// source and existing consumers retain their independent direction.
  final bool localizePreviewTools;
  final bool compactForKeyboard;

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
  final _lineInput = TextEditingController();
  final _lineFocus = FocusNode();
  bool _searchOpen = false;
  bool _replaceExpanded = false;
  bool _searchMatchCase = true;
  bool _searchWholeWord = false;
  bool _lineOpen = false;
  bool _invalidLine = false;

  late PineSourceController _diagnosticController;
  late int _diagnosticRevision;

  @override
  void initState() {
    super.initState();
    _pinDiagnosticSource();
  }

  void _pinDiagnosticSource() {
    _diagnosticController = widget.controller;
    _diagnosticRevision = widget.controller.sourceRevision;
  }

  @override
  void didUpdateWidget(covariant PineCodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.diagnostic, widget.diagnostic) ||
        !identical(oldWidget.diagnosticLease, widget.diagnosticLease)) {
      _pinDiagnosticSource();
    }
  }

  PineDiagnostic? _currentDiagnostic() {
    if (!identical(_diagnosticController, widget.controller) ||
        _diagnosticRevision != widget.controller.sourceRevision) return null;
    final lease = widget.diagnosticLease;
    return lease == null ? widget.diagnostic : lease.read();
  }

  int? _diagnosticOffset(PineDiagnostic? diagnostic) {
    final line = diagnostic?.line;
    final column = diagnostic?.column;
    if (line == null || column == null) return null;
    return widget.controller.offsetForLocation(line, column, strict: true);
  }

  _PineCallSite? _callSite;
  int _returnScrollEpoch = 0;

  _PineCallSite _rememberCall() => (
    controller: widget.controller,
    revision: widget.controller.sourceRevision,
    selection: widget.controller.selection,
    vertical: _vertical.hasClients ? _vertical.offset : 0,
    horizontal: _horizontal.hasClients ? _horizontal.offset : 0,
  );

  bool _currentCall(_PineCallSite site) =>
      identical(site.controller, widget.controller) &&
      site.revision == widget.controller.sourceRevision &&
      widget.controller.value.composing.isCollapsed;

  void _visitFunction(_PineCallSite site, double lineHeight, TextStyle style,
      TextScaler scaler) {
    if (!widget.enabled || !_currentCall(site) ||
        site.selection != widget.controller.selection) return;
    final target = widget.controller.localFunctionAtSelection();
    if (target == null) return;
    _returnScrollEpoch++;
    _callSite = site;
    _reveal(target.range, lineHeight, style, scaler);
  }

  void _returnToCall() {
    final site = _callSite;
    _callSite = null;
    if (!widget.enabled || site == null || !_currentCall(site)) return;
    final epoch = ++_returnScrollEpoch;
    bool current() => mounted && epoch == _returnScrollEpoch &&
        _currentCall(site) && widget.controller.selection == site.selection;
    _focus.requestFocus();
    widget.controller.selection = site.selection;
    void restore(ScrollController controller, double pixels) {
      if (!controller.hasClients || !controller.position.hasContentDimensions) return;
      controller.jumpTo(pixels.clamp(0.0, controller.position.maxScrollExtent).toDouble());
    }
    void restoreViewport() {
      restore(_vertical, site.vertical);
      restore(_horizontal, site.horizontal);
    }
    restoreViewport();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!current()) return;
      // EditableText queues its focus-driven caret reveal in a post-frame
      // callback. It can start an ancestor scroll animation after ours.
      // Cancel that one programmatic reveal in the next frame, restoring
      // the owned viewport without disabling normal caret auto-scroll.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current()) restoreViewport();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _setLineOpen(bool open) {
    if (open && !widget.enabled) return;
    final selection = widget.controller.selection;
    if (open && !_lineOpen) {
      final line = widget.controller.lineForOffset(
          math.max(0, selection.extentOffset)).number;
      _lineInput.value = TextEditingValue(
        text: '$line',
        selection: TextSelection(baseOffset: 0, extentOffset: '$line'.length),
      );
    }
    setState(() {
      _lineOpen = open;
      _invalidLine = false;
      if (open) _searchOpen = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_lineOpen) {
        _lineFocus.requestFocus();
      } else if (!_searchOpen && widget.enabled) {
        _focus.requestFocus();
      }
    });
  }

  void _goToLine(double height, TextStyle style, TextScaler scaler) {
    if (!widget.enabled || !_lineInput.value.composing.isCollapsed) return;
    final target = parsePineSourceLocation(_lineInput.text);
    final offset = target == null ? null : widget.controller.offsetForLocation(
      target.line, target.column, strict: true,
    );
    if (offset == null) {
      setState(() => _invalidLine = true);
      return;
    }
    _setLineOpen(false);
    _reveal(TextRange.collapsed(offset), height, style, scaler);
  }

  void _editLines(bool duplicate, {bool focusedOnly = false}) {
    if (!widget.enabled || (focusedOnly && !_focus.hasFocus)) return;
    final edited = duplicate ? widget.controller.duplicateSelectedLines() :
        widget.controller.toggleLineComments();
    if (edited && mounted) _focus.requestFocus();
  }

  void _indentLines(bool outdent, {bool focusedOnly = false}) {
    if (!widget.enabled || (focusedOnly && !_focus.hasFocus)) return;
    if (widget.controller.reindentSelectedLines(outdent: outdent) && mounted) {
      _focus.requestFocus();
    }
  }

  void _moveLines(bool up, {bool focusedOnly = false}) {
    if (!widget.enabled || (focusedOnly && !_focus.hasFocus)) return;
    if (widget.controller.moveSelectedLines(up: up) && mounted) {
      _focus.requestFocus();
    }
  }

  Future<void> _showLineCommands({
    required bool includeBracket,
    required bool includeHistory,
    VoidCallback? revealBracket,
    VoidCallback? revealOutline,
    void Function(_PineCallSite)? revealDefinition,
    void Function(_PineCallSite)? revealCallSites,
  }) async {
    if (!widget.enabled) return;
    final controller = widget.controller;
    final original = controller.value;
    final site = _rememberCall();
    final candidate = revealDefinition == null ? null : controller.localFunctionAtSelection();
    final sitesTarget = revealCallSites == null
        ? null : controller.localFunctionForCallSites();
    final back = _callSite;
    String localize(BuildContext panel, String ar, String en) =>
        widget.localizePreviewTools ? previewLabel(panel, ar, en) : ar;
    final selected = await showPreviewPanel<_PineLineCommand>(
      context,
      localize(context,'أوامر السطر','Line commands'),
      Builder(builder:(panel) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PreviewRow(key:const ValueKey('pine-edit-comment'),
            title:localize(panel,'تبديل تعليق السطر','Toggle line comment'),
            trailing:const Padding(padding:EdgeInsetsDirectional.only(end:12),
              child:Text('Ctrl+/',textDirection:TextDirection.ltr)),
            onTap:()=>Navigator.pop(panel,_PineLineCommand.comment)),
          PreviewRow(key:const ValueKey('pine-edit-duplicate'),
            title:localize(panel,'تكرار الأسطر المحددة','Duplicate selected lines'),
            trailing:const Padding(padding:EdgeInsetsDirectional.only(end:12),
              child:Text('Ctrl+D',textDirection:TextDirection.ltr)),
            onTap:()=>Navigator.pop(panel,_PineLineCommand.duplicate)),
          PreviewRow(key:const ValueKey('pine-edit-indent'),
            title:localize(panel,'زيادة مسافة بادئة','Indent selected lines'),
            trailing:const Padding(padding:EdgeInsetsDirectional.only(end:12),
              child:Text('Ctrl+]',textDirection:TextDirection.ltr)),
            onTap:()=>Navigator.pop(panel,_PineLineCommand.indent)),
          PreviewRow(key:const ValueKey('pine-edit-outdent'),
            title:localize(panel,'تقليل المسافة البادئة','Outdent selected lines'),
            trailing:const Padding(padding:EdgeInsetsDirectional.only(end:12),
              child:Text('Ctrl+[',textDirection:TextDirection.ltr)),
            onTap:()=>Navigator.pop(panel,_PineLineCommand.outdent)),
          PreviewRow(
            key: const ValueKey('pine-edit-move-up'),
            title: localize(panel, 'انقل الأسطر لأعلى', 'Move selected lines up'),
            trailing: const Padding(
              padding: EdgeInsetsDirectional.only(end: 12),
              child: Text('Alt+↑', textDirection: TextDirection.ltr),
            ),
            onTap: controller._movedLines(true) == null
                ? null
                : () => Navigator.pop(panel, _PineLineCommand.moveUp),
          ),
          PreviewRow(
            key: const ValueKey('pine-edit-move-down'),
            title: localize(panel, 'انقل الأسطر لأسفل', 'Move selected lines down'),
            trailing: const Padding(
              padding: EdgeInsetsDirectional.only(end: 12),
              child: Text('Alt+↓', textDirection: TextDirection.ltr),
            ),
            onTap: controller._movedLines(false) == null
                ? null
                : () => Navigator.pop(panel, _PineLineCommand.moveDown),
          ),
          if (includeBracket)
            PreviewRow(key:const ValueKey('pine-edit-bracket-menu'),
              title:localize(panel,'انتقل إلى القوس المطابق','Go to matching bracket'),
              onTap:revealBracket == null ? null :
                () => Navigator.pop(panel,_PineLineCommand.bracket)),
          if (revealOutline != null)
            PreviewRow(
              key: const ValueKey('pine-declaration-outline-menu'),
              title: localize(panel, 'فهرس التعريفات', 'Declaration outline'),
              onTap: () => Navigator.pop(panel, _PineLineCommand.outline),
            ),
          if (revealDefinition != null)
            PreviewRow(
              key: const ValueKey('pine-go-to-definition'),
              title: localize(panel, 'انتقل إلى تعريف الدالة', 'Go to function declaration'),
              subtitle: candidate == null
                  ? localize(panel, 'يتطلب استدعاءً فريدًا في النطاق العام',
                      'Requires a unique top-level local call')
                  : localize(panel, '${candidate.name} · السطر ${candidate.line}',
                      '${candidate.name} · Line ${candidate.line}'),
              onTap: candidate == null ? null :
                  () => Navigator.pop(panel, _PineLineCommand.definition),
            ),
          if (sitesTarget != null)
            PreviewRow(
              key: const ValueKey('pine-local-call-sites'),
              title: localize(panel, 'مواضع استدعاء الدالة', 'Function call sites'),
              subtitle: sitesTarget.name,
              onTap: () => Navigator.pop(panel, _PineLineCommand.callSites),
            ),
          if (back != null && _currentCall(back))
            PreviewRow(
              key: const ValueKey('pine-return-to-call'),
              title: localize(panel, 'العودة إلى موضع الاستدعاء', 'Return to call site'),
              onTap: () => Navigator.pop(panel, _PineLineCommand.returnCall),
            ),
          if (includeHistory) ...[
            PreviewRow(key:const ValueKey('pine-edit-undo-menu'),
              title:localize(panel,'تراجع','Undo'),
              onTap:_undo.value.canUndo ? () => Navigator.pop(panel,_PineLineCommand.undo) : null),
            PreviewRow(key:const ValueKey('pine-edit-redo-menu'),
              title:localize(panel,'إعادة','Redo'),
              onTap:_undo.value.canRedo ? () => Navigator.pop(panel,_PineLineCommand.redo) : null),
          ],
        ],
      )),
      fitContent:true,
    );
    if (!mounted || !widget.enabled || selected == null || !_currentCall(site) ||
        original.text != controller.text || original.selection != controller.selection) return;
    switch (selected) {
      case _PineLineCommand.comment: _editLines(false);
      case _PineLineCommand.duplicate: _editLines(true);
      case _PineLineCommand.indent: _indentLines(false);
      case _PineLineCommand.outdent: _indentLines(true);
      case _PineLineCommand.moveUp: _moveLines(true);
      case _PineLineCommand.moveDown: _moveLines(false);
      case _PineLineCommand.bracket: revealBracket?.call();
      case _PineLineCommand.outline: revealOutline?.call();
      case _PineLineCommand.definition: revealDefinition?.call(site);
      case _PineLineCommand.callSites: revealCallSites?.call(site);
      case _PineLineCommand.returnCall: _returnToCall();
      case _PineLineCommand.undo:
        if (_undo.value.canUndo) _undo.undo();
        _focus.requestFocus();
      case _PineLineCommand.redo:
        if (_undo.value.canRedo) _undo.redo();
        _focus.requestFocus();
    }
  }

  Future<void> _showCallSites(
    _PineCallSite source,
    double lineHeight,
    TextStyle style,
    TextScaler scaler,
  ) async {
    if (!widget.enabled || !_currentCall(source) ||
        source.selection != widget.controller.selection) return;
    final controller = widget.controller;
    final function = controller.localFunctionForCallSites();
    if (function == null) return;
    final index = controller.localCallSites(function);
    String l(BuildContext c, String ar, String en) =>
        widget.localizePreviewTools ? previewLabel(c, ar, en) : ar;
    final selected = await showPreviewPanel<PineLocalCallSite>(
      context,
      l(context, 'مواضع استدعاء الدالة', 'Function call sites'),
      Builder(builder: (panel) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Text(function.name, textDirection: TextDirection.ltr),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Text(l(panel,
                'استدعاءات محلية مؤكدة في النطاق العام فقط.',
                'Only verified top-level local calls.')),
          ),
          if (index.sites.isEmpty)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(l(panel, 'لم يُعثر على استدعاء مؤكّد.',
                  'No verified call site found.')),
            ),
          for (final call in index.sites)
            PreviewRow(
              key: ValueKey('pine-call-site-${call.range.start}'),
              title: l(panel, 'السطر ${call.line}', 'Line ${call.line}'),
              onTap: () => Navigator.pop(panel, call),
            ),
          if (index.truncated)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(l(panel, 'توقّف البحث عند حدّ الفهرس.',
                  'The search reached its index limit.')),
            ),
        ],
      )),
      fitContent: true,
      waitForDismissal: true,
    );
    if (!mounted || selected == null || !widget.enabled ||
        !_currentCall(source) || controller.selection != source.selection ||
        ModalRoute.of(context)?.isCurrent != true) return;
    _returnScrollEpoch++;
    _callSite = source;
    _reveal(selected.range, lineHeight, style, scaler);
  }

  Future<void> _showOutline(
    double lineHeight,
    TextStyle codeStyle,
    TextScaler scaler,
  ) async {
    if (!widget.enabled) return;
    final controller = widget.controller;
    final original = controller.text;
    final index = controller.declarationOutline();
    String l(String ar, String en) =>
        widget.localizePreviewTools ? previewLabel(context, ar, en) : ar;
    var filter = '';
    final selected = await showPreviewPanel<PineOutlineEntry>(
      context,
      l('فهرس التعريفات', 'Declaration outline'),
      StatefulBuilder(
        builder: (panel, update) {
          final rows = index.entries.where(
            (entry) => entry.name.toLowerCase().contains(filter),
          ).toList(growable: false);
          final ink = PreviewPalette.of(panel);
          String kind(PineOutlineKind value) => switch (value) {
            PineOutlineKind.script => l('نص Pine', 'Script'),
            PineOutlineKind.function => l('دالة', 'Function'),
            PineOutlineKind.method => l('تابع نوع', 'Method'),
            PineOutlineKind.type => l('نوع مُعرّف', 'Type'),
            PineOutlineKind.enumeration => l('تعداد', 'Enum'),
          };
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                child: TextField(
                  key: const ValueKey('pine-outline-filter'),
                  enableIMEPersonalizedLearning: false,
                  autocorrect: false,
                  textDirection: TextDirection.ltr,
                  onChanged: (query) => update(() {
                    filter = query.trim().toLowerCase();
                  }),
                  decoration: previewFieldDecoration(
                    panel,
                    label: l('تصفية حسب الاسم', 'Filter by name'),
                  ),
                ),
              ),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    filter.isEmpty
                        ? l('لم يتعرّف الفهرس على تعريفات', 'No declarations recognized')
                        : l('لا توجد أسماء مطابقة', 'No matching names'),
                    style: TextStyle(color: ink.muted),
                  ),
                ),
              for (final entry in rows.take(24))
                PreviewRow(
                  key: ValueKey('pine-outline-item-${entry.line}'),
                  title: entry.name,
                  titleDirection: TextDirection.ltr,
                  subtitle: l(
                    '${kind(entry.kind)} · السطر ${entry.line}',
                    '${kind(entry.kind)} · Line ${entry.line}',
                  ),
                  onTap: () => Navigator.pop(panel, entry),
                ),
              if (rows.length > 24 || index.truncated)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    index.truncated
                        ? l('الفهرس يعرض أول 256 تعريفًا كحد أقصى',
                            'The outline indexes at most the first 256 declarations')
                        : l('ضيّق البحث لعرض بقية النتائج',
                            'Narrow the filter to see more results'),
                    style: TextStyle(color: ink.muted),
                  ),
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (!mounted || !widget.enabled || selected == null ||
        !identical(controller, widget.controller) || controller.text != original ||
        !controller.value.composing.isCollapsed) return;
    if (_searchOpen || _lineOpen) {
      setState(() {
        _searchOpen = false;
        _replaceExpanded = false;
        _lineOpen = false;
        _invalidLine = false;
      });
    }
    _reveal(selected.range, lineHeight, codeStyle, scaler);
  }

  List<TextRange> _searchMatches() => pineLiteralMatches(
    widget.controller.text,
    _find.text,
    matchCase: _searchMatchCase,
    wholeWord: _searchWholeWord,
  );

  void _showSearch() => _setSearchOpen(!_searchOpen);

  void _setSearchOpen(bool open) {
    if (_searchOpen == open) {
      if (open) _findFocus.requestFocus();
      return;
    }
    setState(() {
      _searchOpen = open;
      if (open) _lineOpen = false;
      if (!open) _replaceExpanded = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_searchOpen) {
        _findFocus.requestFocus();
      } else if (widget.enabled) {
        _focus.requestFocus();
      }
    });
  }

  void _reveal(
    TextRange match,
    double height,
    TextStyle style,
    TextScaler scaler, {
    bool focusCode = true,
  }) {
    if (!widget.enabled) return;
    if (focusCode) _focus.requestFocus();
    widget.controller.selection = TextSelection(
      baseOffset: match.start,
      extentOffset: match.end,
    );
    final line = widget.controller.lineForOffset(match.start);
    if (_vertical.hasClients) {
      final pos = _vertical.position;
      _vertical.jumpTo(
        ((line.number - 1) * height - pos.viewportDimension / 3)
            .clamp(0.0, pos.maxScrollExtent)
            .toDouble(),
      );
    }
    if (!_horizontal.hasClients) return;
    final source = widget.controller.text;
    final painter = TextPainter(
      text: TextSpan(
        text: source.substring(line.start, line.end),
        style: style,
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final offset = match.start.clamp(line.start, line.end).toInt() - line.start;
    final edge = painter
        .getOffsetForCaret(TextPosition(offset: offset), Rect.zero)
        .dx;
    painter.dispose();
    final scroll = _horizontal.position;
    const inset = 14.0;
    if (edge < scroll.pixels + inset ||
        edge > scroll.pixels + scroll.viewportDimension - inset) {
      _horizontal.jumpTo(
        (edge - scroll.viewportDimension / 3)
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

  void _moveMatch(
    List<TextRange> matches,
    int delta,
    double height,
    TextStyle style,
    TextScaler scaler, {
    bool focusCode = true,
  }) {
    if (matches.isEmpty) return;
    final active = _matchIndex(matches);
    final next = active < 0
        ? (delta > 0 ? 0 : matches.length - 1)
        : (active + delta) % matches.length;
    _reveal(matches[next], height, style, scaler, focusCode: focusCode);
  }

  bool _replacementFits(
    TextEditingValue before, List<TextRange> selected, String replacement,
  ) {
    final projected = selected.fold<int>(
      before.text.length,
      (length, match) => length + replacement.length - (match.end - match.start),
    );
    if (projected <= PineSourceController.maxSourceLength) return true;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(
      widget.localizePreviewTools
          ? previewLabel(context, 'الاستبدال يتجاوز حد طول السكربت.',
              'Replacement would exceed the script size limit.')
          : 'الاستبدال يتجاوز حد طول السكربت.',
    )));
    return false;
  }

  void _applyReplacement(TextEditingValue before, List<TextRange> selected,
      String replacement) {
    final result = StringBuffer();
    var cursor = 0;
    for (final match in selected) {
      result
        ..write(before.text.substring(cursor, match.start))
        ..write(replacement);
      cursor = match.end;
    }
    result.write(before.text.substring(cursor));
    widget.controller.value = TextEditingValue(
      text: result.toString(),
      selection: TextSelection.collapsed(
        offset: selected.first.start + replacement.length,
      ),
    );
  }

  void _replaceOne() {
    if (!widget.enabled) return;
    final matches = _searchMatches();
    final current = widget.controller.value;
    if (matches.isEmpty || !current.composing.isCollapsed ||
        !_find.value.composing.isCollapsed ||
        !_replacement.value.composing.isCollapsed) return;
    final index = _matchIndex(matches);
    final selected = [matches[index < 0 ? 0 : index]];
    final replacement = _replacement.text;
    if (_replacementFits(current, selected, replacement)) {
      _applyReplacement(current, selected, replacement);
    }
  }

  bool _replaceReviewOpen = false;

  Future<void> _reviewReplaceAll() async {
    if (_replaceReviewOpen || !widget.enabled || !_searchOpen ||
        ModalRoute.of(context)?.isCurrent != true) return;
    final controller = widget.controller;
    final revision = controller.sourceRevision;
    final before = controller.value;
    final query = _find.text;
    final replacement = _replacement.text;
    final matchCase = _searchMatchCase;
    final wholeWord = _searchWholeWord;
    final matches = _searchMatches();
    bool composingFinished() => controller.value.composing.isCollapsed &&
        _find.value.composing.isCollapsed &&
        _replacement.value.composing.isCollapsed;
    if (matches.isEmpty || !composingFinished() ||
        !_replacementFits(before, matches, replacement)) return;
    bool currentPlan() => mounted && widget.enabled && _searchOpen &&
        identical(widget.controller, controller) &&
        controller.sourceRevision == revision && query == _find.text &&
        replacement == _replacement.text && matchCase == _searchMatchCase &&
        wholeWord == _searchWholeWord && composingFinished();
    final localize = widget.localizePreviewTools;
    String label(BuildContext panel, String ar, String en) =>
        localize ? previewLabel(panel, ar, en) : ar;
    String literal(String input) {
      final sample = input.runes.take(97).toList(growable: false);
      final encoded = jsonEncode(String.fromCharCodes(sample.take(96)));
      return encoded + (sample.length > 96 ? ' …' : '');
    }
    _replaceReviewOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final accepted = await showPreviewPanel<bool>(
        context,
        label(context, 'مراجعة استبدال الكل', 'Review replace all'),
        Builder(builder: (panel) => ListenableBuilder(
          listenable: Listenable.merge([controller, _find, _replacement]),
          builder: (context, _) {
            final valid = currentPlan();
            String l(String ar, String en) => label(context, ar, en);
            return Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!valid)
                    Text(
                      l('تغيّرت المسودة أو إعدادات البحث. أعد فتح المعاينة.',
                          'The draft or search changed. Open a new preview.'),
                      key: const ValueKey('pine-replace-review-stale'),
                    )
                  else ...[
                    Text(
                      l('عدد التطابقات: ${matches.length}',
                          'Matches: ${matches.length}'),
                      key: const ValueKey('pine-replace-review-count'),
                    ),
                    const SizedBox(height: 6),
                    Text(l('البحث', 'Find')),
                    Text(literal(query), textDirection: TextDirection.ltr,
                      key: const ValueKey('pine-replace-review-query')),
                    const SizedBox(height: 6),
                    Text(l('الاستبدال بـ', 'Replace with')),
                    Text(literal(replacement), textDirection: TextDirection.ltr,
                      key: const ValueKey('pine-replace-review-value')),
                    const SizedBox(height: 6),
                    Text([
                      matchCase ? l('حالة أحرف مطابقة', 'Match case')
                          : l('تجاهل حالة الأحرف اللاتينية', 'Ignore ASCII case'),
                      wholeWord ? l('كلمة كاملة', 'Whole word')
                          : l('كل التطابقات الحرفية', 'All literal matches'),
                    ].join(' · ')),
                    const SizedBox(height: 6),
                    Text(l('يعدّل المسودة فقط، دون تشغيلها أو حفظها.',
                        'Only edits this draft; nothing runs or saves.')),
                  ],
                  PreviewAction(
                    key: const ValueKey('pine-replace-review-apply'),
                    label: l('تطبيق الاستبدال', 'Apply replacement'),
                    showLabel: true,
                    onPressed: !valid ? null : () {
                      if (currentPlan() && ModalRoute.of(panel)?.isCurrent == true) {
                        Navigator.of(panel).pop(true);
                      }
                    },
                  ),
                  PreviewAction(
                    key: const ValueKey('pine-replace-review-cancel'),
                    label: l('إلغاء', 'Cancel'),
                    showLabel: true,
                    onPressed: () {
                      if (ModalRoute.of(panel)?.isCurrent == true) {
                        Navigator.of(panel).pop(false);
                      }
                    },
                  ),
                ],
              ),
            );
          },
        )),
        fitContent: true,
      );
      if (accepted == true && currentPlan() &&
          ModalRoute.of(context)?.isCurrent == true) {
        _applyReplacement(before, matches, replacement);
      }
    } finally {
      _replaceReviewOpen = false;
    }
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

  void _jump(
    PineDiagnostic diagnostic,
    double height,
    TextStyle style,
    TextScaler scaler,
  ) {
    if (!identical(_currentDiagnostic(), diagnostic)) return;
    final offset = _diagnosticOffset(diagnostic);
    if (offset != null) {
      _reveal(TextRange.collapsed(offset), height, style, scaler);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final ink = PreviewPalette.of(context);
    final media = MediaQuery.of(context);
    final compactKeyboard =
        widget.compactForKeyboard ||
        (media.viewInsets.bottom > 0 &&
            media.size.height - media.viewInsets.bottom < 400);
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
    final editor = ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller, widget.diagnosticLease, _focus, _undo, _find,
      ]),
      builder: (context, _) {
        final measured = _measure(style, strut, scaler);
        final diagnostic = _currentDiagnostic();
        final line = diagnostic?.line;
        final locationValid = _diagnosticOffset(diagnostic) != null;
        final suggestions = widget.enabled && _focus.hasFocus
            ? widget.controller.suggestions
            : const <String>[];
        final signature = widget.enabled && _focus.hasFocus && !_searchOpen &&
                suggestions.isEmpty && diagnostic == null
            ? widget.controller.activeTaSignature : null;
        final gutterWidth = math.max(38.0, scaler.scale(13) * 4.2);
        final matches = _searchOpen
            ? _searchMatches()
            : const <TextRange>[];
        final matchIndex = _matchIndex(matches);
        final bracket = widget.controller.matchingBracket();
        return LayoutBuilder(
          builder: (context, bounds) {
            final codeWidth = math.max(0.0, bounds.maxWidth - gutterWidth);
            final sourceWidth = measured.width + 18;
            // With the IME open, reuse the toolbar caption slot rather than
            // spending a second row on the horizontal scroller.
            final inlineRail =
                compactKeyboard &&
                bounds.maxWidth >= 300 &&
                sourceWidth > codeWidth + 1;
            // Below phone width, keep all touch targets at their full size.
            // Move less frequent commands to the owned line menu instead of
            // letting the action row exceed the viewport or shrinking taps.
            final quickBracket = bounds.maxWidth >= 340;
            final quickHistory = bounds.maxWidth >= 224;
            final quickOutline = bounds.maxWidth >= 380;
            final revealOutline = () => _showOutline(measured.height, style, scaler);
            final revealBracket = bracket == null || !widget.enabled ? null :
                () => _reveal(bracket, measured.height, style, scaler);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: ink.surface,
                    border: Border(bottom: BorderSide(color: ink.line)),
                  ),
                  child: Row(
                    children: [
                      if (bounds.maxWidth >= 272) ...[
                        const SizedBox(width: 10),
                        const _PineToolIcon(_PineTool.code),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: inlineRail
                            ? LayoutBuilder(
                                builder: (context, track) {
                                  return Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: _PineHorizontalRail(
                                      controller: _horizontal,
                                      viewportWidth: codeWidth,
                                      sourceWidth: sourceWidth,
                                      trackWidth: track.maxWidth,
                                      height: 44,
                                      label: l(
                                        'تمرير الكود أفقيًا',
                                        'Scroll source horizontally',
                                      ),
                                    ),
                                  );
                                },
                              )
                            : Text(
                                'Pine Script',
                                textDirection: TextDirection.ltr,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: ink.ink,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                      ),
                      PreviewAction(
                        label: l('بحث واستبدال', 'Find and replace'),
                        icon: Icons.search,
                        selected: _searchOpen,
                        flatSelection: true,
                        onPressed: _showSearch,
                      ),
                      PreviewAction(
                        key: const ValueKey('pine-go-to-line'),
                        label: l('انتقل إلى سطر', 'Go to line'),
                        visibleLabel: '#',
                        showLabel: true,
                        selected: _lineOpen,
                        flatSelection: true,
                        onPressed: widget.enabled
                            ? () => _setLineOpen(!_lineOpen)
                            : null,
                      ),
                      if (quickBracket)
                        PreviewAction(
                        key: const ValueKey('pine-matching-bracket'),
                        label: l(
                          'انتقل إلى القوس المطابق',
                          'Go to matching bracket',
                        ),
                        visibleLabel: '()',
                        showLabel: true,
                        onPressed: revealBracket,
                      ),
                      if (quickOutline)
                        PreviewAction(
                          key: const ValueKey('pine-declaration-outline'),
                          label: l('فهرس التعريفات', 'Declaration outline'),
                          icon: Icons.account_tree_outlined,
                          onPressed: widget.enabled ? revealOutline : null,
                        ),
                      PreviewAction(
                        key: const ValueKey('pine-line-commands'),
                        label: l('أوامر السطر', 'Line commands'),
                        visibleLabel: '//',
                        showLabel: true,
                        onPressed: widget.enabled ? () => _showLineCommands(
                          includeBracket: !quickBracket, includeHistory: !quickHistory,
                          revealBracket: revealBracket,
                          revealOutline: quickOutline ? null : revealOutline,
                          revealDefinition: (_PineCallSite site) =>
                              _visitFunction(site, measured.height, style, scaler),
                          revealCallSites: (_PineCallSite site) =>
                              unawaited(_showCallSites(site, measured.height, style, scaler)),
                        ) : null,
                      ),
                      if (quickHistory) ...[
                      PreviewAction(
                        label: l('تراجع', 'Undo'),
                        icon: Icons.undo,
                        onPressed: widget.enabled && _undo.value.canUndo
                            ? _undo.undo
                            : null,
                      ),
                      PreviewAction(
                        label: l('إعادة', 'Redo'),
                        icon: Icons.redo,
                        onPressed: widget.enabled && _undo.value.canRedo
                            ? _undo.redo
                            : null,
                      ),
                      ],
                    ],
                  ),
                ),
                if (_lineOpen)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: ink.surface,
                      border: Border(bottom: BorderSide(color: ink.line)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('pine-line-number'),
                            controller: _lineInput,
                            focusNode: _lineFocus,
                            keyboardType: TextInputType.visiblePassword,
                            textInputAction: TextInputAction.go,
                            textDirection: TextDirection.ltr,
                            enableIMEPersonalizedLearning: false,
                            enableSuggestions: false,
                            autocorrect: false,
                            onEditingComplete: _lineInput.clearComposing,
                            onSubmitted: (_) =>
                                _goToLine(measured.height, style, scaler),
                            onChanged: (_) {
                              if (_invalidLine) {
                                setState(() => _invalidLine = false);
                              }
                            },
                            decoration: previewFieldDecoration(context,
                              label: l(
                                'السطر:العمود (1–${widget.controller.lineCount})',
                                'Line:column (1–${widget.controller.lineCount})',
                              ),
                            ).copyWith(
                              errorText: _invalidLine
                                  ? (_lineInput.text.contains(':')
                                      ? l('موضع خارج نطاق النص', 'Location out of range')
                                      : l('رقم سطر خارج النطاق', 'Line number out of range'))
                                  : null,
                            ),
                          ),
                        ),
                        PreviewAction(
                          key: const ValueKey('pine-confirm-line'),
                          label: l('انتقال', 'Go'),
                          showLabel: true,
                          onPressed: () =>
                              _goToLine(measured.height, style, scaler),
                        ),
                        PreviewAction(
                          label: l('إغلاق', 'Close'),
                          icon: Icons.close,
                          onPressed: () => _setLineOpen(false),
                        ),
                      ]),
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
                                decoration: previewFieldDecoration(
                                  context,
                                  label: l('بحث حرفي', 'Find literal text'),
                                ),
                                textInputAction: TextInputAction.search,
                                // Commit the query without moving focus into
                                // source: a second IME Search advances again.
                                onEditingComplete: _find.clearComposing,
                                onSubmitted: (_) => _moveMatch(
                                  _searchMatches(),
                                  1,
                                  measured.height,
                                  style,
                                  scaler,
                                  focusCode: false,
                                ),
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
                                  : () => _moveMatch(
                                      matches,
                                      -1,
                                      measured.height,
                                      style,
                                      scaler,
                                      focusCode: false,
                                    ),
                            ),
                            IconButton(
                              tooltip: l('التالي', 'Next match'),
                              icon: const _PineToolIcon(_PineTool.down),
                              onPressed: matches.isEmpty
                                  ? null
                                  : () => _moveMatch(
                                      matches,
                                      1,
                                      measured.height,
                                      style,
                                      scaler,
                                      focusCode: false,
                                    ),
                            ),
                            PopupMenuButton<_PineSearchOption>(
                              key: const ValueKey('pine-search-options'),
                              tooltip: l('خيارات البحث', 'Search options'),
                              icon: Icon(
                                Icons.tune,
                                size: 19,
                                color: !_searchMatchCase || _searchWholeWord
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                              onSelected: (option) => setState(() {
                                switch (option) {
                                  case _PineSearchOption.matchCase:
                                    _searchMatchCase = !_searchMatchCase;
                                  case _PineSearchOption.wholeWord:
                                    _searchWholeWord = !_searchWholeWord;
                                }
                              }),
                              itemBuilder: (_) => [
                                CheckedPopupMenuItem(
                                  key: const ValueKey('pine-match-ascii-case'),
                                  value: _PineSearchOption.matchCase,
                                  checked: _searchMatchCase,
                                  child: Text(l('مطابقة حالة الأحرف اللاتينية',
                                      'Match ASCII case')),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('pine-whole-word'),
                                  value: _PineSearchOption.wholeWord,
                                  checked: _searchWholeWord,
                                  child: Text(l('كلمة كاملة وفق حدود Pine',
                                      'Whole word (Pine boundaries)')),
                                ),
                              ],
                            ),
                            if (compactKeyboard && widget.enabled)
                              PreviewAction(
                                key: const ValueKey('pine-replace-disclosure'),
                                label: _replaceExpanded
                                    ? l('إخفاء الاستبدال', 'Hide replace')
                                    : l('إظهار الاستبدال', 'Show replace'),
                                icon: Icons.swap_vert,
                                selected: _replaceExpanded,
                                flatSelection: true,
                                onPressed: () => setState(() {
                                  _replaceExpanded = !_replaceExpanded;
                                  if (!_replaceExpanded) _findFocus.requestFocus();
                                }),
                              ),
                          ],
                        ),
                        if (widget.enabled &&
                            (!compactKeyboard || _replaceExpanded))
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const ValueKey('pine-replacement'),
                                  controller: _replacement,
                                  textDirection: TextDirection.ltr,
                                  enableIMEPersonalizedLearning: false,
                                  decoration: previewFieldDecoration(
                                    context,
                                    label: l('استبدال بـ', 'Replace with'),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: matches.isEmpty
                                    ? null
                                    : _replaceOne,
                                child: Text(l('استبدال', 'Replace')),
                              ),
                              TextButton(
                                key: const ValueKey('pine-replace-all'),
                                onPressed: matches.isEmpty
                                    ? null
                                    : _reviewReplaceAll,
                                child: Text(l('الكل', 'All')),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  // Find/Go To and suggestions can insert children on both
                  // sides in the same frame. Keep the source viewport mounted
                  // so its controllers cannot attach to a second editor.
                  key: const ValueKey('pine-source-viewport'),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ink.surface,
                      border: Border(bottom: BorderSide(color: ink.line)),
                    ),
                    child: ClipRect(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          textDirection: TextDirection.ltr,
                          children: [
                            Container(
                              width: gutterWidth,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                color: ink.surface,
                                border: Border(
                                  right: BorderSide(color: ink.line),
                                ),
                              ),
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
                                  final width = math.max(
                                    limits.maxWidth,
                                    measured.width + 18,
                                  );
                                  final needsRail =
                                      !inlineRail &&
                                      width > limits.maxWidth + 1 &&
                                      limits.maxHeight > 44;
                                  final railHeight = needsRail ? 24.0 : 0.0;
                                  return Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Column(
                                      children: [
                                        Expanded(
                                          child: SingleChildScrollView(
                                            key: const ValueKey(
                                              'pine-code-horizontal',
                                            ),
                                            controller: _horizontal,
                                            scrollDirection: Axis.horizontal,
                                            child: SizedBox(
                                              height:
                                                  limits.maxHeight - railHeight,
                                              width: width,
                                              child: CallbackShortcuts(
                                                bindings: {
                                                  if (widget.enabled) ...{
                                                    if (diagnostic != null && locationValid)
                                                      const SingleActivator(LogicalKeyboardKey.f8, includeRepeats: false): () {
                                                        if (_focus.hasFocus) {
                                                          _jump(diagnostic, measured.height, style, scaler);
                                                        }
                                                      },
                                                    const SingleActivator(LogicalKeyboardKey.f12): () {
                                                      if (_focus.hasFocus) {
                                                        _visitFunction(_rememberCall(), measured.height, style, scaler);
                                                      }
                                                    },
                                                    const SingleActivator(LogicalKeyboardKey.f12, shift: true): () {
                                                      if (_focus.hasFocus) _returnToCall();
                                                    },
                                                    const SingleActivator(LogicalKeyboardKey.slash, control: true): () => _editLines(false, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.slash, meta: true): () => _editLines(false, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => _moveLines(true, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => _moveLines(false, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.keyD, control: true): () => _editLines(true, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.keyD, meta: true): () => _editLines(true, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.bracketRight, control: true): () => _indentLines(false, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.bracketLeft, control: true): () => _indentLines(true, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.bracketRight, meta: true): () => _indentLines(false, focusedOnly: true),
                                                    const SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true): () => _indentLines(true, focusedOnly: true),
                                                  },
                                                  if (suggestions.isNotEmpty)
                                                    const SingleActivator(
                                                      LogicalKeyboardKey.tab,
                                                    ): () => widget.controller
                                                        .applySuggestion(
                                                          suggestions.first,
                                                        ),
                                                },
                                                child: TextField(
                                                  key: const ValueKey(
                                                    'pine-code-field',
                                                  ),
                                                  controller: widget.controller,
                                                  focusNode: _focus,
                                                  undoController: _undo,
                                                  inputFormatters: const [
                                                    PineTypingFormatter(),
                                                  ],
                                                  scrollController: _vertical,
                                                  enabled: widget.enabled,
                                                  textDirection:
                                                      TextDirection.ltr,
                                                  textAlign: TextAlign.left,
                                                  textAlignVertical:
                                                      TextAlignVertical.top,
                                                  style: style.copyWith(
                                                    color: palette.onSurface,
                                                  ),
                                                  strutStyle: strut,
                                                  maxLength:
                                                      PineSourceController
                                                          .maxSourceLength,
                                                  maxLines: null,
                                                  expands: true,
                                                  autocorrect: false,
                                                  enableSuggestions: false,
                                                  enableIMEPersonalizedLearning:
                                                      false,
                                                  smartDashesType:
                                                      SmartDashesType.disabled,
                                                  smartQuotesType:
                                                      SmartQuotesType.disabled,
                                                  decoration:
                                                      const InputDecoration(
                                                        isCollapsed: true,
                                                        counterText: '',
                                                        contentPadding:
                                                            EdgeInsets.zero,
                                                        border:
                                                            InputBorder.none,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (needsRail)
                                          _PineHorizontalRail(
                                            controller: _horizontal,
                                            viewportWidth: limits.maxWidth,
                                            sourceWidth: width,
                                            label: l(
                                              'تمرير الكود أفقيًا',
                                              'Scroll source horizontally',
                                            ),
                                          ),
                                      ],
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
                if (signature != null && bounds.maxHeight >= 180 + scaler.scale(13) * 2)
                  Semantics(
                    label: l('معاملات الدالة، الاختيارية بين معقوفين',
                        'Parameters, optional arguments in brackets'),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: SingleChildScrollView(
                        key: ValueKey('pine-signature-$signature'),
                        scrollDirection: Axis.horizontal,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          child: Text(signature, key: const Key('pine-active-signature'),
                              maxLines: 1, style: TextStyle(
                                fontFamily: 'monospace', color: ink.ink, fontSize: 13)),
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
                  Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.errorContainer.withValues(alpha: .22),
                        border: Border(
                          top: BorderSide(
                            color: palette.error.withValues(alpha: .38),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (locationValid && widget.enabled)
                            PreviewAction(
                              key: const ValueKey('pine-jump-to-error'),
                              label: l(
                                'انتقل إلى السطر $line، العمود ${diagnostic.column} (F8)',
                                'Go to line $line, column ${diagnostic.column} (F8)',
                              ),
                              visibleLabel: l('سطر $line', 'Line $line'),
                              showLabel: true,
                              onPressed: () => _jump(
                                diagnostic,
                                measured.height,
                                style,
                                scaler,
                              ),
                            ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              child: Text(
                                diagnostic.message,
                                maxLines: compactKeyboard ? 1 : 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.error,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                          PreviewAction(
                            key: const ValueKey('pine-diagnostic-details'),
                            icon: Icons.info_outline,
                            label: l('تفاصيل التشخيص', 'Diagnostic details'),
                            onPressed: () async {
                              final action = await showPreviewPanel<bool>(
                                context,
                                l('تفاصيل التشخيص', 'Diagnostic details'),
                                ListenableBuilder(
                                  listenable: Listenable.merge([
                                    widget.controller, widget.diagnosticLease,
                                  ]),
                                  builder: (context, _) => Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: identical(_currentDiagnostic(), diagnostic)
                                        ? Column(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              SelectableText(diagnostic.message),
                                              if (widget.enabled && _diagnosticOffset(diagnostic) != null) ...[
                                                PreviewAction(
                                                  key: const ValueKey('pine-diagnostic-details-jump'),
                                                  label: l(
                                                    'انتقل إلى موضع التشخيص',
                                                    'Go to diagnostic location',
                                                  ),
                                                  showLabel: true,
                                                  onPressed: () => Navigator.pop(context, true),
                                                ),
                                                Text(
                                                  l(
                                                    'من حقل الكود اضغط F8 للانتقال إلى الموضع.',
                                                    'From the code field, press F8 to jump to this location.',
                                                  ),
                                                  key: const ValueKey('pine-diagnostic-shortcut'),
                                                ),
                                              ],
                                            ],
                                          )
                                        : Text(l('لم يعد التشخيص صالحًا لهذا السياق.',
                                            'This diagnostic is no longer current.')),
                                  ),
                                ),
                                fitContent: true,
                                waitForDismissal: true,
                              );
                              if (!mounted || action != true || !widget.enabled) return;
                              _jump(diagnostic, measured.height, style, scaler);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!compactKeyboard)
                  Builder(
                    builder: (context) {
                      final offset = widget.controller.selection.extentOffset;
                      final caret = widget.controller.lineForOffset(offset);
                      final base = offset.clamp(caret.start, caret.end).toInt();
                      final column =
                          widget.controller.text
                              .substring(caret.start, base)
                              .runes
                              .length +
                          1;
                      return Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        color: ink.surface,
                        child: DefaultTextStyle.merge(
                          style: TextStyle(color: ink.muted, fontSize: 11),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l(
                                    'السطر ${caret.number}، العمود $column',
                                    'Ln ${caret.number}, Col $column',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const Text(
                                'Pine · UTF-8',
                                textDirection: TextDirection.ltr,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        );
      },
    );
    return Listener(
      onPointerDown: (_) => _returnScrollEpoch++,
      onPointerSignal: (_) => _returnScrollEpoch++,
      child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _setSearchOpen(true),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () =>
            _setSearchOpen(true),
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): () =>
            _setLineOpen(true),
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true): () =>
            _setLineOpen(true),
        if (_searchOpen || _lineOpen)
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_lineOpen) {
              _setLineOpen(false);
            } else {
              _setSearchOpen(false);
            }
          },
      },
      child: editor,
      ),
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
    _lineInput.dispose();
    _lineFocus.dispose();
    _undo.dispose();
    super.dispose();
  }
}

/// Keep document panning separate from EditableText's text-selection and
/// vertical drag recognizers. In a narrow portrait viewport the thumb stays
/// reachable with a dedicated, non-overlapping full-width touch lane.
class _PineHorizontalRail extends StatelessWidget {
  const _PineHorizontalRail({
    required this.controller,
    required this.viewportWidth,
    required this.sourceWidth,
    required this.label,
    this.trackWidth,
    this.height = 24,
  });

  final ScrollController controller;
  final double viewportWidth, sourceWidth;
  final double? trackWidth;
  final double height;
  final String label;

  void _jump(double position) {
    if (!controller.hasClients || !controller.position.hasContentDimensions)
      return;
    controller.jumpTo(
      position.clamp(0.0, controller.position.maxScrollExtent).toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = PreviewPalette.of(context);
    final railWidth = trackWidth ?? viewportWidth;
    final thumbWidth = (railWidth * viewportWidth / sourceWidth)
        .clamp(math.min(26.0, railWidth), railWidth)
        .toDouble();
    final travel = math.max(1.0, railWidth - thumbWidth);
    final extent = sourceWidth - viewportWidth;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        final fraction = (offset / extent).clamp(0.0, 1.0).toDouble();
        return Semantics(
          label: label,
          value: '${(fraction * 100).round()}%',
          increasedValue:
              '${(((offset + viewportWidth * .8) / extent).clamp(0.0, 1.0) * 100).round()}%',
          decreasedValue:
              '${(((offset - viewportWidth * .8) / extent).clamp(0.0, 1.0) * 100).round()}%',
          onIncrease: () => _jump(offset + viewportWidth * .8),
          onDecrease: () => _jump(offset - viewportWidth * .8),
          child: GestureDetector(
            key: const ValueKey('pine-code-scroll-rail'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (event) => _jump(
              (event.localPosition.dx - thumbWidth / 2) / travel * extent,
            ),
            onHorizontalDragUpdate: (event) {
              if (controller.hasClients) {
                _jump(controller.offset + event.delta.dx / travel * extent);
              }
            },
            child: ColoredBox(
              color: palette.surface,
              child: SizedBox(
                height: height,
                width: railWidth,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(height: 2, color: palette.line),
                    Positioned(
                      left: fraction * travel,
                      width: thumbWidth,
                      top: (height - 5) / 2,
                      height: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.muted,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _PineTool { code, up, down }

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
    final viewportHeight =
        controller.hasClients && controller.position.hasViewportDimension
        ? math.min(size.height, controller.position.viewportDimension)
        : size.height;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, viewportHeight));
    final first = math.max(0, (scroll / lineHeight).floor());
    final last = math.min(
      lineCount,
      ((scroll + viewportHeight) / lineHeight).ceil(),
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
    canvas.restore();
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
