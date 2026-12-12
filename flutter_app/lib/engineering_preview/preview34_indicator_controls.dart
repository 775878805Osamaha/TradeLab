import 'dart:math' as math;

import '../pine_runtime/pine_workspace.dart';

enum Preview34StudyHeight {
  compact(106),
  balanced(140),
  expanded(174);

  const Preview34StudyHeight(this.logicalPixels);
  final double logicalPixels;
}

/// Values are space constraints, not TradingView reference measurements.
/// Leave room for the price chart in short/split-screen viewports; Replay's
/// compact confirmed value panel is never expanded to imply series history.
double? preview34StudyHeightFor(
  double available, {
  required bool replay,
  required Preview34StudyHeight setting,
}) {
  if (!available.isFinite || available < 220) return null;
  return replay ? 57 : math.min(setting.logicalPixels, available - 128);
}

enum Preview34IndicatorAction { show, hide, delete, earlier, later }

List<PineWorkspaceScript> preview34IndicatorsIn(PineWorkspaceSnapshot value) =>
    value.scripts
        .where((item) => item.kind == PineLaneKind.indicator)
        .toList(growable: false);

PineWorkspaceSnapshot changePreview34Indicator(
  PineWorkspaceSnapshot value,
  String id,
  Preview34IndicatorAction action,
) {
  final flagged = preview34IndicatorsIn(value);
  final index = flagged.indexWhere((item) => item.id == id);
  if (index == -1) return value; // No changes to strategies or stale IDs.
  final script = flagged[index];
  switch (action) {
    case Preview34IndicatorAction.show:
    case Preview34IndicatorAction.hide:
      final enabled = action == Preview34IndicatorAction.show;
      if (script.enabled == enabled) return value;
      return value.upsert(
        PineWorkspaceScript(
          id: script.id,
          title: script.title,
          kind: script.kind,
          source: script.source,
          inputs: script.inputs,
          enabled: enabled,
        ),
      );
    case Preview34IndicatorAction.delete:
      return value.remove(script.id);
    case Preview34IndicatorAction.earlier:
    case Preview34IndicatorAction.later:
      final destination =
          index + (action == Preview34IndicatorAction.earlier ? -1 : 1);
      if (destination < 0 || destination >= flagged.length) return value;
      flagged[index] = flagged[destination];
      flagged[destination] = script;
      var cursor = 0;
      return PineWorkspaceSnapshot([
        for (final item in value.scripts)
          if (item.kind == PineLaneKind.indicator) flagged[cursor++] else item,
      ]);
  }
}
