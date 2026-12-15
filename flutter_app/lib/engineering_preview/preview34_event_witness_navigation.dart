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
    this.tradeSource = false,
  });

  final String prefix;
  final bool compact, tradeSource;
  final VoidCallback? previous, next, latest;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Wrap(
      children: [
        if (!(tradeSource && latest != null))
          PreviewAction(
            key: Key('$prefix-witness-previous'),
            label: tradeSource
                ? l('الصفقة المساهمة السابقة', 'Previous contributing trade')
                : l('الإغلاق المساهم السابق', 'Previous contributing close'),
            visibleLabel: tradeSource
                ? l('صفقة سابقة', 'Earlier trade')
                : l('إغلاق سابق', 'Earlier close'),
            icon: compact ? Icons.skip_previous : null,
            showLabel: !compact,
            horizontalPadding: 6,
            onPressed: previous,
          ),
        if (!(tradeSource && latest != null))
          PreviewAction(
            key: Key('$prefix-witness-next'),
            label: tradeSource
                ? l('الصفقة المساهمة التالية', 'Next contributing trade')
                : l('الإغلاق المساهم التالي', 'Next contributing close'),
            visibleLabel: tradeSource
                ? l('صفقة تالية', 'Later trade')
                : l('إغلاق تالٍ', 'Later close'),
            icon: compact ? Icons.skip_next : null,
            showLabel: !compact,
            horizontalPadding: 6,
            onPressed: next,
          ),
        if (latest != null)
          PreviewAction(
            key: Key('$prefix-witness-latest'),
            label: tradeSource
                ? l('آخر صفقة مساهمة', 'Latest contributing trade')
                : l('آخر إغلاق مساهم', 'Latest contributing close'),
            visibleLabel: tradeSource
                ? l('آخر صفقة', 'Latest trade')
                : l('آخر إغلاق', 'Latest close'),
            icon: compact ? Icons.last_page : null,
            showLabel: !compact,
            horizontalPadding: 6,
            onPressed: latest,
          ),
      ],
    );
  }
}
