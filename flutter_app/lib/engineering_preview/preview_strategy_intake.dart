import 'dart:convert';
import 'dart:io';

import 'preview_fixture.dart';

/// Names and compatibility notes only. There are deliberately no resources,
/// remote downloads, or strategy text in this list.
enum PreviewPrivateStrategy {
  ahv10('ahv10', 'AHV10', 'strategy'),
  fractal('fractal', 'Fractal', 'indicator'),
  forever('forever', 'Forever', 'indicator');

  const PreviewPrivateStrategy(this.fixtureId, this.label, this.kind);
  final String fixtureId;
  final String label;
  final String kind;

  String get limitation => switch (this) {
        ahv10 =>
          'بيانات الذهب ذات الجلسات المختصرة تحتاج مسارًا تاريخيًا مؤهلًا.',
        fractal =>
          'المرجع التاريخي ليس Replay سببيًا؛ الوصول المستقبلي يبقى محظورًا.',
        forever =>
          'النسخة المرجعية الكاملة تتجاوز حدود المصدر والحالة الحالية.',
      };
}

enum PreviewStrategyIntake {
  /// The local input was structurally admitted, not authenticated against a
  /// private reference; normal engine validation still applies.
  admittedForPreview,
  invalidFile,
  wrongStrategy,
  sourceTooLarge,
  unsupportedSessionFeed,
  duplicateSupplementalFeed,
  fileTooLarge;

  String get message => switch (this) {
        admittedForPreview =>
          'قُبل الملف للفحص محليًا. هذا ليس اعتمادًا لمطابقة المرجع.',
        invalidFile => 'ملف الاستراتيجية المحلي غير صالح.',
        wrongStrategy => 'معرّف الملف أو نوعه لا يطابق الخيار المحدد.',
        sourceTooLarge => 'مصدر الملف يتجاوز حد Pine الحالي. لم يُستورد.',
        unsupportedSessionFeed =>
          'الملف يتضمن شموع تغذية بفترات غير ثابتة. لا تُقصّ أو تُعدّل البيانات لتجاوز التحقق.',
        duplicateSupplementalFeed =>
          'يتضمن الملف تغذيتين للمصدر والفاصل نفسيهما.',
        fileTooLarge => 'حجم الملف يتجاوز الحد الحالي للمعاينة.',
      };
}

/// Check a decoded v1 owner-local fixture before handing it to PreviewFixture.
///
/// Do this in the existing file-reading isolate. No source identity or
/// reference parity is inferred from the user-controlled fixture identifier.
/// Full wire validation, lookahead policy, and engine budgets remain in force.
PreviewStrategyIntake inspectPreviewStrategyFixture(
  Object? raw,
  PreviewPrivateStrategy choice,
) {
  if (raw is! Map<String, Object?> ||
      raw.length != 6 ||
      raw['schema'] != 1 ||
      raw['script'] is! Map<String, Object?> ||
      raw['feeds'] is! List<Object?>) {
    return PreviewStrategyIntake.invalidFile;
  }
  final script = raw['script'] as Map<String, Object?>;
  if (script['id'] != choice.fixtureId || script['kind'] != choice.kind) {
    return PreviewStrategyIntake.wrongStrategy;
  }

  final source = script['source'];
  if (source is! String || source.trim().isEmpty) {
    return PreviewStrategyIntake.invalidFile;
  }
  if (utf8.encode(source).length > 65536) {
    return PreviewStrategyIntake.sourceTooLarge;
  }

  final feeds = raw['feeds'] as List<Object?>;
  if (feeds.length > 8) return PreviewStrategyIntake.invalidFile;
  var rowCount = 0;
  final seen = <(String, int)>{};
  for (final feed in feeds) {
    if (feed is! Map<String, Object?> ||
        feed['symbol'] is! String ||
        feed['timeframe'] is! String ||
        feed['rows'] is! List<Object?>) {
      return PreviewStrategyIntake.invalidFile;
    }
    final rows = feed['rows'] as List<Object?>;
    rowCount += rows.length;
    if (rows.isEmpty || rowCount > 100000) {
      return PreviewStrategyIntake.invalidFile;
    }
    final frame = feed['timeframe'] as String;
    final match = RegExp(r'^([1-9][0-9]{0,3})(S?)$').firstMatch(frame);
    if (match == null) return PreviewStrategyIntake.unsupportedSessionFeed;
    final duration = int.parse(match[1]!) * (match[2] == 'S' ? 1000 : 60000);
    // Wire v2 distinguishes feeds by symbol and interval duration, not
    // spelling: 1 and 60S are the same key. Refuse before preview clipping
    // can omit an unavailable duplicate and hide an invalid fixture.
    if (!seen.add((feed['symbol'] as String, duration))) {
      return PreviewStrategyIntake.duplicateSupplementalFeed;
    }
    var previousClose = 0;
    for (final row in rows) {
      if (row is! List<Object?> ||
          row.length != 7 ||
          row[0] is! int ||
          row[1] is! int) {
        return PreviewStrategyIntake.invalidFile;
      }
      final start = row[0] as int;
      final end = row[1] as int;
      if (start < previousClose || end <= start || end >= (1 << 53)) {
        return PreviewStrategyIntake.invalidFile;
      }
      if (end - start != duration || start % duration != 0) {
        return PreviewStrategyIntake.unsupportedSessionFeed;
      }
      previousClose = end;
    }
  }
  return PreviewStrategyIntake.admittedForPreview;
}

/// The Android document picker uses this same limit for its temporary copy.
/// Keep the Dart parser bounded independently and never relay JSON contents,
/// paths or parser internals to the chart.
const previewOwnerFixtureMaxBytes = 12 * 1024 * 1024;

final class PreviewStrategyReadFailure implements Exception {
  const PreviewStrategyReadFailure(this.verdict);
  final PreviewStrategyIntake verdict;
}

/// Only accepts the app-owned temporary copy created by the document picker.
/// The selected provider document is never passed here or deleted.
Future<PreviewFixture> loadPreviewStrategyPickerCopy(
  File copy,
  PreviewPrivateStrategy choice,
) async {
  try {
    final handle = await copy.open();
    try {
      final size = await handle.length();
      if (size > previewOwnerFixtureMaxBytes) {
        throw const PreviewStrategyReadFailure(
            PreviewStrategyIntake.fileTooLarge);
      }
      if (size == 0) {
        throw const PreviewStrategyReadFailure(
            PreviewStrategyIntake.invalidFile);
      }
      // Bound the read even if the temporary copy changes after opening it.
      final bytes = await handle.read(size + 1);
      if (bytes.length != size || await handle.length() != size) {
        throw const PreviewStrategyReadFailure(
            PreviewStrategyIntake.invalidFile);
      }
      final raw = jsonDecode(utf8.decode(bytes));
      final verdict = inspectPreviewStrategyFixture(raw, choice);
      if (verdict != PreviewStrategyIntake.admittedForPreview) {
        throw PreviewStrategyReadFailure(verdict);
      }
      // Parse once; run precisely this admitted object at the normal worker
      // limits. No files, hidden metadata or chart rows are normalized here.
      return PreviewFixture.fromJson(raw);
    } finally {
      await handle.close();
    }
  } on PreviewStrategyReadFailure {
    rethrow;
  } on FormatException {
    throw const PreviewStrategyReadFailure(PreviewStrategyIntake.invalidFile);
  } on TypeError {
    throw const PreviewStrategyReadFailure(PreviewStrategyIntake.invalidFile);
  } on ArgumentError {
    throw const PreviewStrategyReadFailure(PreviewStrategyIntake.invalidFile);
  } on FileSystemException {
    throw const PreviewStrategyReadFailure(PreviewStrategyIntake.invalidFile);
  } finally {
    // Fail closed if an app-owned copy cannot be removed; never publish a
    // partially prepared fixture after a file-lifecycle error.
    try {
      await copy.delete();
    } on FileSystemException {
      throw const PreviewStrategyReadFailure(PreviewStrategyIntake.invalidFile);
    }
  }
}
