import 'package:flutter/material.dart';

import 'preview34_ui.dart';

/// App-owned visual treatment on Flutter's accessible slider input.
final class PreviewReplayTimeline extends StatelessWidget {
  const PreviewReplayTimeline({
    required this.sliderKey,
    required this.length,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    super.key,
  });

  final Key sliderKey;
  final int length;
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final palette = PreviewPalette.of(context);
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
          tickMarkShape: SliderTickMarkShape.noTickMark,
          overlayShape: SliderComponentShape.noOverlay,
          showValueIndicator: ShowValueIndicator.never,
        ),
        child: Slider(
          key: sliderKey,
          min: 0,
          max: length.toDouble(),
          value: value.clamp(0.0, length.toDouble()).toDouble(),
          semanticFormatterCallback: (position) => previewLabel(
            context,
            'الموضع ${position.round()} من $length',
            'Position ${position.round()} of $length',
          ),
          onChangeStart: onChangeStart,
          onChanged: length > 0 ? onChanged : null,
          onChangeEnd: onChangeEnd,
        ),
      ),
    );
  }
}
