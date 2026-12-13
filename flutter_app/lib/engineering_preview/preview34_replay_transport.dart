import 'package:flutter/material.dart';

import 'preview34_glyph.dart';
import 'preview34_ui.dart';

const previewReplaySpeeds = [1, 2, 4];

/// The Preview offers only its supported speeds. Cancelling this selector
/// returns null: opening it never seeks and never changes playback.
Future<int?> showPreviewReplaySpeed(BuildContext context, int current) =>
    showPreviewPanel<int>(
      context,
      previewLabel(context, 'سرعة Replay', 'Replay speed'),
      Builder(builder: (panel) {
        final palette = PreviewPalette.of(panel);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final speed in previewReplaySpeeds)
              Semantics(
                selected: speed == current,
                child: PreviewRow(
                  key: Key('preview-replay-speed-choice-$speed'),
                  title: '$speed×',
                  titleDirection: TextDirection.ltr,
                  trailing: speed != current
                      ? null
                      : Padding(
                          padding: const EdgeInsetsDirectional.only(end: 16),
                          child:
                              PreviewGlyph(Icons.check, color: palette.accent),
                        ),
                  onTap: () => Navigator.pop(panel, speed),
                ),
              ),
          ],
        );
      }),
      compact: true,
      fitContent: true,
    );

/// Hidden ticks with a non-zero density threshold. Material's zero-sized
/// noTickMark shape still walks all divisions; a large verified Replay index
/// must not perform O(candle count) no-op calls during each scrub frame.
final class _PreviewReplayTicks extends SliderTickMarkShape {
  const _PreviewReplayTicks();

  @override
  Size getPreferredSize({
    required SliderThemeData sliderTheme,
    required bool isEnabled,
  }) =>
      const Size(4, 0);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    required bool isEnabled,
    required TextDirection textDirection,
  }) {}
}

/// App-owned visual treatment on Flutter's accessible slider input.
final class PreviewReplayTimeline extends StatelessWidget {
  const PreviewReplayTimeline({
    required this.sliderKey,
    required this.length,
    required this.value,
    required this.onChanged,
    this.minimumCursor = 0,
    this.onChangeStart,
    this.onChangeEnd,
    super.key,
  });

  final Key sliderKey;
  final int length;
  final int minimumCursor;
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final palette = PreviewPalette.of(context);
    final end = length < 0 ? 0 : length;
    final start = minimumCursor.clamp(0, end).toInt();
    final span = end - start;
    final enabled = span > 0 && onChanged != null;
    final cursor = value.isFinite ? value.round().clamp(start, end) : start;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: palette.accent,
          inactiveTrackColor: palette.line,
          disabledActiveTrackColor: palette.muted,
          disabledInactiveTrackColor: palette.line,
          thumbColor: palette.accent,
          disabledThumbColor: palette.muted,
          trackHeight: 2,
          thumbShape: const RoundSliderThumbShape(
            enabledThumbRadius: 6,
            disabledThumbRadius: 5,
          ),
          tickMarkShape: const _PreviewReplayTicks(),
          overlayShape: SliderComponentShape.noOverlay,
          showValueIndicator: ShowValueIndicator.never,
        ),
        child: Slider(
          key: sliderKey,
          min: start.toDouble(),
          max: end.toDouble(),
          value: cursor.toDouble(),
          // Discrete semantics and keyboard navigation advance one candle,
          // rather than the continuous Slider default of a range percentage.
          divisions: span == 0 ? null : span,
          semanticFormatterCallback: (position) => previewLabel(
            context,
            'الموضع ${position.round()} من $end',
            'Position ${position.round()} of $end',
          ),
          onChangeStart: enabled ? onChangeStart : null,
          onChanged: enabled ? onChanged : null,
          onChangeEnd: enabled ? onChangeEnd : null,
        ),
      ),
    );
  }
}
