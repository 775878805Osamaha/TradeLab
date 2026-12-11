import 'dart:convert';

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
    ahv10 => 'بيانات الذهب ذات الجلسات المختصرة تحتاج مسارًا تاريخيًا مؤهلًا.',
    fractal =>
      'المرجع التاريخي ليس Replay سببيًا؛ الوصول المستقبلي يبقى محظورًا.',
    forever => 'النسخة المرجعية الكاملة تتجاوز حدود المصدر والحالة الحالية.',
  };
}

enum PreviewStrategyIntake {
  /// The local input was structurally admitted, not authenticated against a
  /// private reference; normal engine validation still applies.
  admittedForPreview,
  invalidFile,
  wrongStrategy,
  sourceTooLarge,
  unsupportedSessionFeed;

  String get message => switch (this) {
    admittedForPreview =>
      'قُبل الملف للفحص محليًا. هذا ليس اعتمادًا لمطابقة المرجع.',
    invalidFile => 'ملف الاستراتيجية المحلي غير صالح.',
    wrongStrategy => 'معرّف الملف أو نوعه لا يطابق الخيار المحدد.',
    sourceTooLarge => 'مصدر الملف يتجاوز حد Pine الحالي. لم يُستورد.',
    unsupportedSessionFeed => 'الملف يتضمن شموع تغذية بفترات غير ثابتة. لا تُقصّ أو تُعدّل البيانات لتجاوز التحقق.',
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
  for (final feed in feeds) {
    if (feed is! Map<String, Object?> ||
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
    for (final row in rows) {
      if (row is! List<Object?> ||
          row.length != 7 ||
          row[0] is! int ||
          row[1] is! int) {
        return PreviewStrategyIntake.invalidFile;
      }
      final start = row[0] as int;
      final end = row[1] as int;
      if (start < 0 || end <= start || end >= (1 << 53)) {
        return PreviewStrategyIntake.invalidFile;
      }
      if (end - start != duration) {
        return PreviewStrategyIntake.unsupportedSessionFeed;
      }
    }
  }
  return PreviewStrategyIntake.admittedForPreview;
}
