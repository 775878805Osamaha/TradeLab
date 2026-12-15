import 'package:flutter/material.dart';

import 'preview34_ui.dart';

/// Step through events with actual source witnesses, independently of plot
/// pan or the number of synthetic cells an event contributes.
class Preview34EventWitnessNavigation extends StatelessWidget {
  const Preview34EventWitnessNavigation({
    super.key,
    required this.prefix,
    required this.previous,
    required this.next,
    this.latest,
    this.compact = false,
  });

  final String prefix;
  final bool compact;
  final VoidCallback? previous, next, latest;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Wrap(
      children: [
        PreviewAction(
          key: Key('$prefix-witness-previous'),
          label: l('الإغلاق المساهم السابق', 'Previous contributing close'),
          visibleLabel: l('إغلاق سابق', 'Earlier close'),
          icon: compact ? Icons.skip_previous : null,
          showLabel: !compact,
          horizontalPadding: 6,
          onPressed: previous,
        ),
        PreviewAction(
          key: Key('$prefix-witness-next'),
          label: l('الإغلاق المساهم التالي', 'Next contributing close'),
          visibleLabel: l('إغلاق تالٍ', 'Later close'),
          icon: compact ? Icons.skip_next : null,
          showLabel: !compact,
          horizontalPadding: 6,
          onPressed: next,
        ),
        if (latest != null)
          PreviewAction(
            key: Key('$prefix-witness-latest'),
            label: l('آخر إغلاق مساهم', 'Latest contributing close'),
            visibleLabel: l('آخر إغلاق', 'Latest close'),
            showLabel: true,
            horizontalPadding: 6,
            onPressed: latest,
          ),
      ],
    );
  }
}
